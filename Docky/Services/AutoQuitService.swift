import AppKit
import ApplicationServices
import Combine
import os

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
    private let logger = Logger(subsystem: "gt.quintero.Docky", category: "AutoQuit")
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
            logger.info("Window state changed for pid \(pid, privacy: .public); cancelling pending quit")
            cancel(pid: pid)
        case .closed(let pid):
            logger.info("Window closed for pid \(pid, privacy: .public)")
            schedule(pid: pid)
        }
    }

    private func schedule(pid: pid_t) {
        cancel(pid: pid)
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        guard let bundleID = app.bundleIdentifier, isEligible(app) else {
            logger.info("Skipping pid \(pid, privacy: .public): enabled=\(self.preferences.autoQuitsApps, privacy: .public), accessibility=\(self.permissions.accessibility == .granted, privacy: .public), hidden=\(app.isHidden, privacy: .public), launched=\(app.isFinishedLaunching, privacy: .public), policy=\(app.activationPolicy.rawValue, privacy: .public)")
            return
        }
        let id = UUID()
        let bundleIdentifiers = preferences.autoQuitBundleIdentifiers
        let delay = preferences.autoQuitDelay
        logger.info("Scheduling quit check for pid \(pid, privacy: .public) after \(delay, privacy: .public) seconds; otherObservedWindows=\(WindowRegistry.shared.hasObservedWindows(for: pid), privacy: .public)")
        let task = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
                guard let self else { return }
                defer {
                    if self.pending[pid]?.id == id { self.pending.removeValue(forKey: pid) }
                }
                guard self.isCurrent(id, app: app) else { return }
                let first = await self.probe.presence(pid: pid, bundleID: bundleID)
                self.logger.info("First window check for pid \(pid, privacy: .public): \(String(describing: first), privacy: .public)")
                guard self.isCurrent(id, app: app), first == .empty else { return }
                try await Task.sleep(for: .milliseconds(250))
                guard self.isCurrent(id, app: app) else { return }
                let second = await self.probe.presence(pid: pid, bundleID: bundleID)
                self.logger.info("Second window check for pid \(pid, privacy: .public): \(String(describing: second), privacy: .public)")
                // Revalidate AFTER returning from the worker. A new window,
                // permission/rule change, or PID replacement invalidates this
                // request even if a previous AX query had already seen zero.
                guard self.isCurrent(id, app: app), second == .empty else { return }
                let accepted = app.terminate()
                self.logger.info("Normal quit request for pid \(pid, privacy: .public): accepted=\(accepted, privacy: .public)")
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
              !WindowRegistry.shared.hasObservedWindows(for: app.processIdentifier),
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
        guard let request = pending.removeValue(forKey: pid) else { return }
        logger.info("Cancelling pending quit for pid \(pid, privacy: .public)")
        request.task.cancel()
    }

    private func cancelAll() {
        if !pending.isEmpty { logger.info("Cancelling all \(self.pending.count, privacy: .public) pending quit requests") }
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
    private let logger = Logger(subsystem: "gt.quintero.Docky", category: "AutoQuit")

    func presence(pid: pid_t, bundleID: String) -> AutoQuitWindowPresence {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.5)
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &value)
        guard status == .success, let windows = value as? [AXUIElement] else {
            logger.info("AX window query unavailable for pid \(pid, privacy: .public): status=\(status.rawValue, privacy: .public)")
            return .unknown
        }
        logger.info("AX window count for pid \(pid, privacy: .public): \(windows.count, privacy: .public)")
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

        // AX lists real windows across Spaces, including minimized windows.
        // Window Server surfaces cannot disprove a successful empty result:
        // apps such as Ghostty retain helper surfaces after their last window
        // closes. The caller also vetoes while any observed AX window lives.
        return .empty
    }
}
