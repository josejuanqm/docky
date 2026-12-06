//
//  WindowReservationService.swift
//  Docky
//
//  Watches for app windows that get maximized to a screen's visibleFrame
//  and shrinks them via the Accessibility API to leave room for Docky.
//  The macOS 26 system Dock no longer reserves screen space, so apps think
//  visibleFrame is theirs to fill. This service makes Docky behave as if
//  it reserved space — only when the user opts into resizeWindow mode.
//
//  Activation gates: maximizedWindowBehavior == .resizeWindow AND
//  accessibility permission granted. The service piggybacks on
//  WindowRegistry's AX observers (which already track every app's window
//  resizes) rather than spinning up a parallel observer set.
//

import AppKit
import Combine
import Foundation

final class WindowReservationService {
    static let shared = WindowReservationService()

    private let preferences = DockyPreferences.shared
    private let permissions = PermissionsService.shared
    private let registry = WindowRegistry.shared

    private var cancellables: Set<AnyCancellable> = []
    private var registrySubscription: AnyCancellable?
    private var geometrySubscription: AnyCancellable?
    private var pendingScans: [WindowID: DispatchWorkItem] = [:]
    private var observedFrames: [WindowID: CGRect] = [:]
    // Native Fill can report its final frame while its spring animation is
    // still running and able to overwrite an AX resize.
    private let geometrySettleInterval: TimeInterval = 0.35
    private var windowCooldowns: [WindowID: Date] = [:]
    /// AX-space frame we last asked each window to take, checked on the
    /// next scan to see whether the resize landed.
    private var pendingTargets: [WindowID: CGRect] = [:]
    /// AX-space frame a window settled at after a resize that didn't land.
    /// The window is left alone while it stays there, so an app that refuses
    /// to move isn't shrunk again on every pass.
    private var stuckFrames: [WindowID: CGRect] = [:]
    private let cooldownInterval: TimeInterval = 0.25
    private let matchTolerance: CGFloat = 1
    private let edgeTolerance: CGFloat = 2

    private enum DockSide { case top, bottom, left, right }

    private init() {}

    func start() {
        // `permissions.$accessibility` is still ObservableObject-based,
        // so re-derive both inputs every time either side fires. The
        // Observation read of `preferences.maximizedWindowBehavior`
        // re-runs the closure on its own changes; the Combine .sink
        // handles the permission side.
        observeChanges { [weak self] in
            let mode = DockyPreferences.shared.maximizedWindowBehavior
            let status = PermissionsService.shared.accessibility
            self?.updateActivation(mode: mode, status: status)
        }
        .store(in: &cancellables)

        permissions.$accessibility
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                let mode = DockyPreferences.shared.maximizedWindowBehavior
                self?.updateActivation(mode: mode, status: status)
            }
            .store(in: &cancellables)
    }

    private func updateActivation(mode: MaximizedWindowBehavior, status: PermissionStatus) {
        let shouldBeActive = (mode == .resizeWindow) && (status == .granted)
        if shouldBeActive {
            attachIfNeeded()
        } else {
            detach()
        }
    }

    private func attachIfNeeded() {
        guard registrySubscription == nil else { return }
        registrySubscription = registry.$windows
            .receive(on: DispatchQueue.main)
            .sink { [weak self] windows in
                self?.scheduleScan(windows: windows)
            }
        geometrySubscription = registry.geometryChanges
            .receive(on: DispatchQueue.main)
            .sink { [weak self] id in
                guard let self else { return }
                self.scheduleScan(windows: self.registry.windows, geometryEvent: id)
            }
    }

    private func detach() {
        registrySubscription?.cancel()
        registrySubscription = nil
        geometrySubscription?.cancel()
        geometrySubscription = nil
        for scan in pendingScans.values { scan.cancel() }
        pendingScans.removeAll()
        observedFrames.removeAll()
        windowCooldowns.removeAll()
        pendingTargets.removeAll()
        stuckFrames.removeAll()
    }

    private func scheduleScan(windows: [AppWindow], geometryEvent: WindowID? = nil) {
        let liveIDs = Set(windows.map(\.id))
        for id in Array(pendingScans.keys) where !liveIDs.contains(id) {
            pendingScans.removeValue(forKey: id)?.cancel()
        }
        observedFrames = observedFrames.filter { liveIDs.contains($0.key) }
        pendingTargets = pendingTargets.filter { liveIDs.contains($0.key) }
        stuckFrames = stuckFrames.filter { liveIDs.contains($0.key) }

        for window in windows where window.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            let id = window.id
            guard let frame = window.frame else {
                observedFrames[id] = nil
                pendingScans.removeValue(forKey: id)?.cancel()
                continue
            }
            // Confirm immediately: a new gesture can replace the deferred
            // scan before it gets a chance to acknowledge our last resize.
            if let target = pendingTargets[id], rectsMatch(frame, target) {
                pendingTargets[id] = nil
            }
            guard observedFrames[id] != frame || geometryEvent == id else { continue }
            observedFrames[id] = frame
            pendingScans[id]?.cancel()
            // Native zoom animates through almost-maximized frames. Wait for
            // its last geometry notification, including an unchanged frame,
            // without delaying it for unrelated updates.
            let scan = DispatchWorkItem { [weak self] in
                guard let self, self.registrySubscription != nil else { return }
                self.pendingScans[id] = nil
                self.scan(windows: self.registry.windows, onlyWindow: id)
            }
            pendingScans[id] = scan
            DispatchQueue.main.asyncAfter(deadline: .now() + geometrySettleInterval, execute: scan)
        }
    }

    private func scan(windows: [AppWindow], onlyWindow: WindowID? = nil) {
        guard let primaryScreenHeight = NSScreen.screens.first?.frame.height else { return }
        let reservations = NSApp.windows.compactMap { window -> (NSScreen, CGRect, DockSide)? in
            guard let panel = window as? MainWindow, panel.isVisible,
                  let screen = panel.screen, let frame = panel.currentReservationFrame,
                  let edge = side(of: frame, on: screen.visibleFrame) else { return nil }
            return (screen, frame, edge)
        }
        guard !reservations.isEmpty else { return }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let now = Date()

        // Drop bookkeeping for windows that no longer exist.
        let liveIDs = Set(windows.map(\.id))
        pendingTargets = pendingTargets.filter { liveIDs.contains($0.key) }
        stuckFrames = stuckFrames.filter { liveIDs.contains($0.key) }

        for window in windows where window.processIdentifier != ownPID {
            if let onlyWindow, window.id != onlyWindow { continue }
            guard let axFrame = window.frame else { continue }
            if let until = windowCooldowns[window.id], now < until { continue }

            // A window that didn't take our last resize stays untouched until
            // its frame changes (e.g. the user maximizes it again). Without
            // this, pushAway would work from the partial result and shrink
            // the window by Docky's width on every pass.
            if let stuck = stuckFrames[window.id] {
                if rectsMatch(axFrame, stuck) { continue }
                stuckFrames[window.id] = nil
            }
            if let target = pendingTargets.removeValue(forKey: window.id),
               !rectsMatch(axFrame, target) {
                stuckFrames[window.id] = axFrame
                continue
            }
            // WindowRegistry returns AX-space frames (flipped Y, origin at the
            // top-left of the primary display). Convert to NSScreen space
            // before any geometry comparison.
            let nsFrame = flipY(axFrame, primaryHeight: primaryScreenHeight)

            // Reserve space only where a visible Docky panel is present.
            guard let windowScreen = screenContaining(nsFrame),
                  let (_, dockyFrame, dockySide) = reservations.first(where: { $0.0 == windowScreen }) else { continue }
            let visibleFrame = windowScreen.visibleFrame

            // Tile/maximize signature: window intersects Docky AND is anchored
            // to ≥2 edges of the visible frame. This catches full maximize (4
            // flush edges), half tiles (3), and quarter tiles (2) without
            // resizing free-floating windows that happen to overlap Docky.
            guard nsFrame.intersects(dockyFrame) else { continue }
            guard flushEdgeCount(of: nsFrame, against: visibleFrame) >= 2 else { continue }

            // Push the window off Docky's strip.
            let nsTarget = pushAway(nsFrame, from: dockyFrame, on: dockySide)
            // Don't issue redundant resizes.
            guard !rectsMatch(nsFrame, nsTarget) else { continue }
            // Don't shrink a window that has nothing left in the relevant axis.
            guard nsTarget.width > 0, nsTarget.height > 0 else { continue }

            // AX setters take flipped-Y coordinates; convert before applying.
            let axTarget = flipY(nsTarget, primaryHeight: primaryScreenHeight)
            let succeeded = registry.resize(window, to: axTarget)
            if succeeded {
                windowCooldowns[window.id] = now.addingTimeInterval(cooldownInterval)
                pendingTargets[window.id] = axTarget
            }
        }
    }

    /// Flips a rect between AX (top-left origin, Y grows down) and NSScreen
    /// (bottom-left origin, Y grows up) coordinate spaces. The transform is
    /// its own inverse.
    private func flipY(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.minX,
            y: primaryHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    private func screenContaining(_ frame: CGRect) -> NSScreen? {
        // Match by largest intersection so a window straddling a display
        // boundary picks the screen it mostly lives on.
        var best: (screen: NSScreen, area: CGFloat)?
        for screen in NSScreen.screens {
            let intersection = screen.frame.intersection(frame)
            let area = intersection.width * intersection.height
            if area > 0, area > (best?.area ?? 0) {
                best = (screen, area)
            }
        }
        return best?.screen
    }

    /// Identifies which edge of the visible frame Docky is flush against.
    /// Returns nil when Docky isn't anchored to any edge (corner-floating or
    /// inset by more than the edge tolerance), in which case there's no clean
    /// reservation strip to subtract.
    private func side(of dock: CGRect, on visible: CGRect) -> DockSide? {
        if abs(dock.minX - visible.minX) < edgeTolerance, dock.maxX < visible.maxX - edgeTolerance {
            return .left
        }
        if abs(dock.maxX - visible.maxX) < edgeTolerance, dock.minX > visible.minX + edgeTolerance {
            return .right
        }
        if abs(dock.minY - visible.minY) < edgeTolerance, dock.maxY < visible.maxY - edgeTolerance {
            return .bottom
        }
        if abs(dock.maxY - visible.maxY) < edgeTolerance, dock.minY > visible.minY + edgeTolerance {
            return .top
        }
        return nil
    }

    /// Counts how many of `frame`'s edges sit flush against `visible`. macOS
    /// tile and maximize states leave windows snapped to visible-frame edges,
    /// so this is a cheap classifier for "the user committed this window to a
    /// system-managed slot."
    private func flushEdgeCount(of frame: CGRect, against visible: CGRect) -> Int {
        var count = 0
        if abs(frame.minX - visible.minX) < edgeTolerance { count += 1 }
        if abs(frame.maxX - visible.maxX) < edgeTolerance { count += 1 }
        if abs(frame.minY - visible.minY) < edgeTolerance { count += 1 }
        if abs(frame.maxY - visible.maxY) < edgeTolerance { count += 1 }
        return count
    }

    /// Shrinks `frame` so it no longer overlaps Docky, by advancing the side
    /// of the frame that touches Docky's strip. Other edges are preserved so
    /// half/quarter tiles keep their cross-axis anchoring.
    private func pushAway(_ frame: CGRect, from dock: CGRect, on side: DockSide) -> CGRect {
        var result = frame
        switch side {
        case .left:
            let newMinX = max(frame.minX, dock.maxX)
            result.origin.x = newMinX
            result.size.width = max(0, frame.maxX - newMinX)
        case .right:
            let newMaxX = min(frame.maxX, dock.minX)
            result.size.width = max(0, newMaxX - frame.minX)
        case .bottom:
            let newMinY = max(frame.minY, dock.maxY)
            result.origin.y = newMinY
            result.size.height = max(0, frame.maxY - newMinY)
        case .top:
            let newMaxY = min(frame.maxY, dock.minY)
            result.size.height = max(0, newMaxY - frame.minY)
        }
        return result
    }

    private func rectsMatch(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < matchTolerance
            && abs(a.minY - b.minY) < matchTolerance
            && abs(a.width - b.width) < matchTolerance
            && abs(a.height - b.height) < matchTolerance
    }
}
