import AppKit
import ApplicationServices
import Combine

/// Requests a normal quit only after an observed window closes and two
/// fresh queries confirm that this process has no remaining windows.
@MainActor
final class AutoQuitService {
    static let shared = AutoQuitService()

    private struct PendingQuit {
        let id: UUID
        let bundleIdentifiers: [String]
        let delay: TimeInterval
        let task: Task<Void, Never>
    }

    private let preferences = DockyPreferences.shared
    private let permissions = PermissionsService.shared
    private let probe = AutoQuitWindowProbe()
    private var pending: [pid_t: PendingQuit] = [:]
    private var cancellables: Set<AnyCancellable> = []

    private init() {}

    func start() {
        guard cancellables.isEmpty else { return }
        observeChanges { [weak self] in
            _ = DockyPreferences.shared.autoQuitsApps
            _ = DockyPreferences.shared.autoQuitBundleIdentifiers
            _ = DockyPreferences.shared.autoQuitDelay
            self?.cancelAll()
        }
        .store(in: &cancellables)

        permissions.$accessibility
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.cancelAll() }
            .store(in: &cancellables)

        WindowRegistry.shared.windowLifecycleEvents
            .sink { [weak self] event in self?.handle(event) }
            .store(in: &cancellables)

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            workspace.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] notification in
                    guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                    self?.cancel(pid: app.processIdentifier)
                }
                .store(in: &cancellables)
        }
        for name in [NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.willSleepNotification,
                     NSWorkspace.didWakeNotification] {
            workspace.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.cancelAll() }
                .store(in: &cancellables)
        }
    }

    private func handle(_ event: WindowLifecycleEvent) {
        switch event {
        case .created(let pid), .miniaturized(let pid):
            cancel(pid: pid)
        case .closed(let pid):
            schedule(pid: pid)
        }
    }

    private func schedule(pid: pid_t) {
        cancel(pid: pid)
        guard let app = NSRunningApplication(processIdentifier: pid),
              let bundleID = app.bundleIdentifier, isEligible(app) else { return }
        let id = UUID()
        let bundleIdentifiers = preferences.autoQuitBundleIdentifiers
        let delay = preferences.autoQuitDelay
        let task = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
                guard let self else { return }
                defer {
                    if self.pending[pid]?.id == id { self.pending.removeValue(forKey: pid) }
                }
                guard self.isCurrent(id, app: app) else { return }
                let first = await self.probe.presence(pid: pid, bundleID: bundleID)
                guard self.isCurrent(id, app: app), first == .empty else { return }
                try await Task.sleep(for: .milliseconds(250))
                guard self.isCurrent(id, app: app) else { return }
                let second = await self.probe.presence(pid: pid, bundleID: bundleID)
                // Revalidate AFTER returning from the worker. A new window,
                // permission/rule change, or PID replacement invalidates this
                // request even if a previous AX query had already seen zero.
                guard self.isCurrent(id, app: app), second == .empty else { return }
                _ = app.terminate()
            } catch {
                // Cancellation never escalates into a quit or a retry.
            }
        }
        pending[pid] = PendingQuit(id: id, bundleIdentifiers: bundleIdentifiers, delay: delay, task: task)
    }

    private func isCurrent(_ id: UUID, app: NSRunningApplication) -> Bool {
        guard !Task.isCancelled, let request = pending[app.processIdentifier], request.id == id,
              request.bundleIdentifiers == preferences.autoQuitBundleIdentifiers,
              request.delay == preferences.autoQuitDelay,
              isEligible(app),
              let current = NSRunningApplication(processIdentifier: app.processIdentifier) else { return false }
        return current.bundleIdentifier == app.bundleIdentifier && current.launchDate == app.launchDate
    }

    private func isEligible(_ app: NSRunningApplication) -> Bool {
        guard preferences.autoQuitsApps, permissions.accessibility == .granted,
              !app.isTerminated, app.isFinishedLaunching, !app.isHidden,
              app.activationPolicy == .regular,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let bundleID = app.bundleIdentifier, let url = app.bundleURL,
              !preferences.autoQuitBundleIdentifiers.contains(bundleID) else { return false }
        return Self.canManage(bundleID: bundleID, url: url)
    }

    static func canManage(bundleID: String, url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return bundleID != Bundle.main.bundleIdentifier
            && !["com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.SecurityAgent"].contains(bundleID)
            && url.pathExtension.lowercased() == "app"
            && !url.deletingLastPathComponent().path.lowercased().contains(".app/")
            && url.deletingLastPathComponent().pathExtension.lowercased() != "app"
            && !path.hasPrefix("/System/Library/")
            && !path.hasPrefix("/Library/Apple/System/")
    }

    private func cancel(pid: pid_t) {
        pending.removeValue(forKey: pid)?.task.cancel()
    }

    private func cancelAll() {
        let tasks = pending.values.map(\.task)
        pending.removeAll()
        for task in tasks { task.cancel() }
    }
}

private nonisolated enum AutoQuitWindowPresence: Sendable {
    case present
    case empty
    case unknown
}

/// Synchronous AX calls run on this actor, never on the UI actor. Only
/// primitive process identity and a typed result cross the actor boundary.
private actor AutoQuitWindowProbe {
    func presence(pid: pid_t, bundleID: String) -> AutoQuitWindowPresence {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.5)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return .unknown }
        // Count minimized, small, unnamed and off-Space windows, as well as
        // dialogs/sheets. Presentation filters used by Dock tiles are unsafe
        // here. Only this known non-window helper is excluded.
        for window in windows {
            if bundleID == "com.operasoftware.Opera" {
                var title: CFTypeRef?
                if AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title) == .success,
                   (title as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) == "Browser sidebar widget" {
                    continue
                }
            }
            return .present
        }

        // AX can briefly lose windows during Space/fullscreen transitions.
        // The all-Spaces Window Server list is a veto, never a replacement
        // for a failed AX query. Avoid size-based "ghost window" guesses.
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return .unknown }
        for window in list {
            guard (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid else { continue }
            guard let layer = (window[kCGWindowLayer as String] as? NSNumber)?.intValue else { return .unknown }
            guard layer >= 0 else { continue }
            if bundleID == "com.operasoftware.Opera",
               (window[kCGWindowName as String] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) == "Browser sidebar widget" { continue }
            guard let alpha = window[kCGWindowAlpha as String] as? Double,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let width = bounds["Width"] as? Double,
                  let height = bounds["Height"] as? Double,
                  alpha.isFinite, width.isFinite, height.isFinite else { return .unknown }
            if alpha > 0, width > 0, height > 0 { return .present }
        }
        return .empty
    }
}
