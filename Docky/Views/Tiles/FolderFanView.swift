// Native folder and application-group fan presentation.
import AppKit
import Combine
import SwiftUI

final class FanAnimationModel: ObservableObject {
    @Published var isExpanded = false
    @Published var selectedIndex = 0
}

enum FolderFanEntry {
    case file(URL)
    case application(AppTile)

    var previewURL: URL? {
        switch self { case .file(let url): return url; case .application(let app): return NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier) }
    }

    var title: String {
        switch self {
        case .file(let url): return (try? url.resourceValues(forKeys: [.localizedNameKey]).localizedName) ?? url.lastPathComponent
        case .application(let app): return app.displayName
        }
    }
}

enum FolderFanContents: Equatable {
    case folder(FolderTile, [URL])
    case applications(AppFolderTile, tileID: String)

    var entries: [FolderFanEntry] {
        switch self {
        case .folder(_, let urls): return urls.map(FolderFanEntry.file)
        case .applications(let folder, _): return folder.apps.map(FolderFanEntry.application)
        }
    }
}

struct FolderFanView: View {
    static let maximumItemCount = FolderFanLayout.maximumSlots
    let entries: [FolderFanEntry]
    let layout: FolderFanLayout
    @ObservedObject var model: FanAnimationModel
    let onSelect: (FolderFanEntry) -> Void
    let onShowAll: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle()).onTapGesture(perform: onDismiss).zIndex(layout.backgroundZIndex)
            ForEach(0..<layout.slotCount, id: \.self) { index in
                fanItem(at: index)
            }
        }
        .frame(width: layout.frame.width, height: layout.frame.height, alignment: .topLeading)
    }

    private func label(at index: Int) -> String {
        if entries.isEmpty { return String(localized: "Folder is empty") }
        if index == layout.visibleItemCount { return String(localized: "View All \(entries.count) Items…") }
        return entries[index].title
    }

    @ViewBuilder
    private func icon(at index: Int) -> some View {
        if entries.isEmpty {
            Image(systemName: "folder").resizable().scaledToFit().foregroundStyle(.secondary)
        } else if index == layout.visibleItemCount {
            Image(systemName: "ellipsis.circle.fill").resizable().scaledToFit().foregroundStyle(.secondary)
        } else {
            switch entries[index] {
            case .file(let url):
                FilePreviewImage(url: url, maxPixelSize: IconCacheService.tileThumbnailPixelExtent)
            case .application(let app):
                AppTileView(tile: app, clipShape: DockyPreferences.shared.effectiveTileClipShape, transparencyCompensationInset: 0)
            }
        }
    }

    private func fanItem(at index: Int) -> some View {
        let rect = layout.rowFrame(at: index)
        let center = layout.iconCenters[index]
        return Button {
            if index == layout.visibleItemCount { onShowAll() }
            else { onSelect(entries[index]) }
        } label: {
            HStack(spacing: 8) {
                if !layout.labelsOnLeft { fanIcon(at: index) }
                Text(label(at: index))
                    .font(.body)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.thickMaterial, in: Capsule())
                    .dockyGlassBorder(in: Capsule())
                    .overlay(Capsule().strokeBorder(model.selectedIndex == index ? Color.accentColor : .clear, lineWidth: 2))
                    .frame(width: layout.labelWidth, alignment: layout.labelsOnLeft ? .trailing : .leading)
                    .opacity(model.isExpanded ? 1 : 0)
                if layout.labelsOnLeft { fanIcon(at: index) }
            }
            .frame(width: rect.width, height: rect.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(entries.isEmpty)
        .accessibilityLabel(label(at: index))
        .accessibilityAddTraits(model.selectedIndex == index ? .isSelected : [])
        .onHover { if $0 { model.selectedIndex = index } }
        .contextMenu {
            if !entries.isEmpty, index < layout.visibleItemCount {
                let entry = entries[index]
                Button("Open") { onSelect(entry) }
                if let url = entry.previewURL {
                    Button("Quick Look") { FolderQuickLookController.shared.preview(url) }
                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
                if case .application(let app) = entry {
                    Button("Hide") { WorkspaceService.shared.hide(bundleIdentifier: app.bundleIdentifier) }
                    Button("Quit") { WorkspaceService.shared.quit(bundleIdentifier: app.bundleIdentifier) }
                }
            }
        }
        .position(x: rect.midX, y: rect.midY)
        .offset(x: model.isExpanded ? 0 : layout.collapsedCenter.x - center.x,
                y: model.isExpanded ? 0 : layout.collapsedCenter.y - center.y + CGFloat(1 - min(index, 2)) * 4)
        .opacity(model.isExpanded ? 1 : index < 3 ? 1 - Double(index) * 0.12 : 0)
        .animation(.spring(response: 0.25, dampingFraction: 0.82).delay(Double(index) * 0.02), value: model.isExpanded)
        .zIndex(layout.itemZIndex(at: index))
    }

    private func fanIcon(at index: Int) -> some View {
        icon(at: index)
            .frame(width: layout.iconSize, height: layout.iconSize)
            .rotationEffect(.degrees(model.isExpanded ? layout.rotations[index] : 0))
            .shadow(color: .black.opacity(model.isExpanded ? 0.3 : 0), radius: 4, y: 2)
    }
}

private final class FolderFanPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

struct FolderFanPresenter: NSViewRepresentable {
    let contents: FolderFanContents
    let position: ResolvedDockWindowPosition
    @Binding var isPresented: Bool
    @Binding var isShowingAllItems: Bool
    @Binding var isVisible: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(contents: contents, position: position, isPresented: $isPresented, isShowingAllItems: $isShowingAllItems, isVisible: $isVisible)
    }

    func makeNSView(context: Context) -> NSView {
        // Zero-size anchor: SwiftUI ignores layout impact, but the view
        // still has a window+frame we can convert to screen coords.
        let view = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.update(
            contents: contents,
            position: position,
            isPresented: $isPresented,
            isShowingAllItems: $isShowingAllItems,
            isVisible: $isVisible
        )

        if isPresented {
            context.coordinator.requestPresentation(relativeTo: nsView)
        } else {
            context.coordinator.dismiss()
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        // The SwiftUI tree is going away — skip the close animation
        // and rip the window down immediately so we never orphan it.
        coordinator.invalidate()
    }

    final class Coordinator: NSObject, NSPopoverDelegate {
        // Match the spring response + per-item stagger in
        // `FolderFanView.fanItem(...)` so the close animation
        // finishes right before the window is ordered out. Springs
        // overshoot/settle past `response`, so add a small safety
        // pad to make sure the last item is visually at rest before
        // we tear the window down.
        private static let animationDuration: TimeInterval = 0.25
        private static let perItemStagger: TimeInterval = 0.02
        private static let settleSafetyPad: TimeInterval = 0.05

        private var contents: FolderFanContents
        private var position: ResolvedDockWindowPosition
        var isPresented: Binding<Bool>
        var isShowingAllItems: Binding<Bool>
        var isVisible: Binding<Bool>
        private var presentationState = FolderFanPresentationState()
        private var window: NSWindow?
        private var allItemsPopover: NSPopover?
        private weak var anchorView: NSView?
        private var displayedCount = 0
        private var displayedEntries: [FolderFanEntry] = []
        private var displayedLayout: FolderFanLayout?
        // Weak reference to the dock window so we can pair
        // `beginInteraction()` (in `present`) with `endInteraction()`
        // (in `tearDown`) and keep auto-hide deferred while the fan
        // is on screen — same behavior as the grid popover and the
        // folder list menu.
        private weak var dockMainWindow: MainWindow?
        private var isHoldingDockVisible = false
        private var animationModel: FanAnimationModel?
        private var isClosing = false
        private var closeWorkItem: DispatchWorkItem?
        private var globalMonitor: Any?
        private var localMonitor: Any?
        private var keyMonitor: Any?

        init(contents: FolderFanContents, position: ResolvedDockWindowPosition, isPresented: Binding<Bool>, isShowingAllItems: Binding<Bool>, isVisible: Binding<Bool>) {
            self.contents = contents
            self.position = position
            self.isPresented = isPresented
            self.isShowingAllItems = isShowingAllItems
            self.isVisible = isVisible
        }

        func update(contents: FolderFanContents, position: ResolvedDockWindowPosition, isPresented: Binding<Bool>, isShowingAllItems: Binding<Bool>, isVisible: Binding<Bool>) {
            let changed = self.contents != contents
            self.contents = contents
            self.position = position
            self.isPresented = isPresented
            self.isShowingAllItems = isShowingAllItems
            self.isVisible = isVisible
            if changed, let popover = allItemsPopover,
               let controller = popover.contentViewController as? NSHostingController<AnyView> {
                controller.rootView = allItemsView(for: popover)
            }
        }

        func requestPresentation(relativeTo anchor: NSView) {
            let token = presentationState.request()
            DispatchQueue.main.async { [weak self, weak anchor] in
                guard let self, let anchor,
                      self.presentationState.accepts(token, isPresented: self.isPresented.wrappedValue) else { return }
                self.present(relativeTo: anchor)
            }
        }

        func invalidate() {
            presentationState.invalidate()
            tearDown()
        }

        func present(relativeTo anchor: NSView) {
            guard isPresented.wrappedValue, window == nil, allItemsPopover == nil, !isClosing, let anchorWindow = anchor.window else { return }
            let anchorFrame = anchorWindow.convertToScreen(anchor.convert(anchor.bounds, to: nil))
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: anchorFrame.midX, y: anchorFrame.midY)) }) ?? anchorWindow.screen else { return }
            if let dock = anchorWindow as? MainWindow, !isHoldingDockVisible {
                dock.beginInteraction(); dockMainWindow = dock; isHoldingDockVisible = true
            }
            anchorView = anchor
            let edge: FolderFanEdge = position == .left ? .left : position == .right ? .right : .bottom
            let entries = contents.entries
            let layout = FolderFanLayout(anchor: anchorFrame, screen: screen.visibleFrame,
                                         requestedIconSize: max(24, min(anchorFrame.width, anchorFrame.height) * 0.82),
                                         itemCount: entries.count, edge: edge)
            displayedCount = layout.slotCount
            displayedEntries = entries
            displayedLayout = layout
            let model = FanAnimationModel()
            animationModel = model
            let rootView = FolderFanView(entries: entries, layout: layout, model: model,
                onSelect: { [weak self] entry in
                    self?.select(entry)
                }, onShowAll: { [weak self] in self?.showAllItems() }, onDismiss: { [weak self] in self?.dismiss() })
            let hosting = NSHostingView(rootView: rootView)
            hosting.frame = NSRect(origin: .zero, size: layout.frame.size)
            hosting.wantsLayer = true
            hosting.layer?.masksToBounds = false
            let panel = FolderFanPanel(contentRect: layout.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.level = .mainMenu
            panel.hidesOnDeactivate = false
            panel.contentView = hosting
            panel.setFrame(layout.frame, display: false)
            window = panel
            panel.makeKeyAndOrderFront(nil)
            isVisible.wrappedValue = true
            installDismissMonitors()
            DispatchQueue.main.async { model.isExpanded = true }
        }

        private func select(_ entry: FolderFanEntry) {
            switch entry {
            case .file(let url):
                guard NSWorkspace.shared.open(url) else {
                    let alert = NSAlert()
                    alert.messageText = String(localized: "Unable to Open Item")
                    alert.informativeText = String(localized: "Check that the item still exists and that the current app has permission to access it.")
                    alert.addButton(withTitle: String(localized: "OK"))
                    alert.runModal()
                    return
                }
            case .application(let app): WorkspaceService.shared.activateOrOpen(bundleIdentifier: app.bundleIdentifier)
            }
            dismiss()
        }

        private func showAllItems() {
            guard isPresented.wrappedValue, window != nil, !isClosing,
                  let anchor = anchorView, anchor.window != nil, allItemsPopover == nil else { return }
            closeWorkItem?.cancel(); closeWorkItem = nil
            window?.orderOut(nil); window?.close(); window = nil
            animationModel = nil
            let popover = NSPopover()
            popover.behavior = .transient
            popover.animates = true
            popover.delegate = self
            allItemsPopover = popover
            isShowingAllItems.wrappedValue = true
            switch contents {
            case .folder: popover.contentSize = NSSize(width: 640, height: 480)
            case .applications(let folder, _): popover.contentSize = AppFolderPopoverView.popoverSize(forAppCount: folder.apps.count)
            }
            popover.contentViewController = NSHostingController(rootView: allItemsView(for: popover))
            let edge: NSRectEdge = position == .left ? .maxX : position == .right ? .minX : .maxY
            popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: edge)
            popover.contentViewController?.view.window?.makeKey()
        }

        private func allItemsView(for popover: NSPopover) -> AnyView {
            let resize: (CGSize) -> Void = { [weak popover] size in
                guard size.width > 0, size.height > 0 else { return }
                popover?.contentSize = size
            }
            switch contents {
            case .folder(let tile, let urls):
                let grid = FolderTile(url: tile.url, displayName: tile.displayName, displayMode: tile.displayMode, contentViewMode: .grid, sortMode: tile.sortMode)
                return AnyView(FolderPopoverView(tile: grid, initialSnapshot: .loaded(urls), isPresented: isPresented, onPopoverSizeChange: resize))
            case .applications(let folder, let tileID):
                let grid = AppFolderTile(identifier: folder.identifier, displayName: folder.displayName, apps: folder.apps, displayMode: folder.displayMode, contentViewMode: .grid)
                return AnyView(AppFolderPopoverView(tile: grid, tileID: tileID, isPresented: isPresented, onPopoverSizeChange: resize))
            }
        }

        func popoverDidClose(_ notification: Notification) { tearDown() }

        /// Start the reverse animation; the window is ordered out
        /// only after the per-item slide-back finishes. Idempotent
        /// — repeated calls while closing are no-ops.
        func dismiss() {
            presentationState.cancel()
            if allItemsPopover != nil { tearDown(); return }
            guard window != nil, !isClosing else { return }

            // If we never expanded (e.g. dismiss arrived before the
            // initial async hop) just close immediately — there's
            // nothing to animate back from.
            guard let model = animationModel, model.isExpanded else {
                tearDown()
                return
            }

            isClosing = true
            removeDismissMonitors()

            // Pass clicks through during the close animation so the
            // user isn't blocked from interacting with the dock or
            // other apps while items slide back onto the tile.
            window?.ignoresMouseEvents = true

            model.isExpanded = false

            let totalDuration = Self.animationDuration
                + Double(max(0, displayedCount - 1)) * Self.perItemStagger
                + Self.settleSafetyPad
            let workItem = DispatchWorkItem { [weak self] in
                self?.tearDown()
            }
            closeWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + totalDuration, execute: workItem)
        }

        /// Immediately tear the window down without animation. Used
        /// on `dismantleNSView` (SwiftUI tree going away) and as the
        /// final step of `dismiss()` after the reverse animation.
        func tearDown() {
            presentationState.cancel()
            guard window != nil || allItemsPopover != nil || isHoldingDockVisible else { return }
            let popover = allItemsPopover
            allItemsPopover = nil
            popover?.delegate = nil
            popover?.performClose(nil)
            closeWorkItem?.cancel()
            closeWorkItem = nil
            animationModel = nil
            displayedEntries = []
            displayedLayout = nil
            removeDismissMonitors()

            if let w = window {
                w.orderOut(nil)
                w.close()
                window = nil
            }

            // Release the dock auto-hide hold acquired in `present`.
            if isHoldingDockVisible {
                dockMainWindow?.endInteraction()
                dockMainWindow = nil
                isHoldingDockVisible = false
            }

            isClosing = false
            if isVisible.wrappedValue {
                DispatchQueue.main.async { [isVisible] in isVisible.wrappedValue = false }
            }
            if isShowingAllItems.wrappedValue {
                DispatchQueue.main.async { [isShowingAllItems] in isShowingAllItems.wrappedValue = false }
            }
            if isPresented.wrappedValue {
                DispatchQueue.main.async { [isPresented] in
                    isPresented.wrappedValue = false
                }
            }
        }

        private func installDismissMonitors() {
            // Global: clicks anywhere outside the app.
            globalMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { [weak self] _ in
                self?.dismiss()
            }
            // Local: clicks inside the app but not on the fan window.
            // Returning `event` lets the click reach its real target
            // (e.g. another tile) — same feel as NSPopover.transient.
            localMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { [weak self] event in
                guard let self else { return event }
                if event.window !== (self.allItemsPopover?.contentViewController?.view.window ?? self.window) {
                    let clickedOwnAnchor = self.allItemsPopover != nil
                        && event.window === self.anchorView?.window
                        && self.anchorView.map { $0.bounds.contains($0.convert(event.locationInWindow, from: nil)) } == true
                    self.dismiss()
                    if clickedOwnAnchor && event.type == .leftMouseDown { return nil }
                }
                return event
            }
            // Escape always dismisses.
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                guard let self else { return event }
                let currentWindow = self.allItemsPopover?.contentViewController?.view.window ?? self.window
                guard event.window === currentWindow else { return event }
                if event.keyCode == 53 { self.dismiss(); return nil }
                guard self.allItemsPopover == nil, let model = self.animationModel, let layout = self.displayedLayout else { return event }
                let upward: Int = (layout.iconCenters.last?.y ?? 0) < (layout.iconCenters.first?.y ?? 0) ? 1 : -1
                switch event.keyCode {
                case 126: model.selectedIndex = min(max(0, model.selectedIndex + upward), layout.slotCount - 1)
                case 125: model.selectedIndex = min(max(0, model.selectedIndex - upward), layout.slotCount - 1)
                case 48:
                    let direction = event.modifierFlags.contains(.shift) ? -1 : 1
                    model.selectedIndex = (model.selectedIndex + direction + layout.slotCount) % layout.slotCount
                case 36, 76:
                    guard !self.displayedEntries.isEmpty else { return nil }
                    if model.selectedIndex == layout.visibleItemCount { self.showAllItems() }
                    else if model.selectedIndex < self.displayedEntries.count { self.select(self.displayedEntries[model.selectedIndex]) }
                case 49:
                    if model.selectedIndex < layout.visibleItemCount, let url = self.displayedEntries[model.selectedIndex].previewURL {
                        FolderQuickLookController.shared.preview(url)
                    }
                default: return event
                }
                return nil
            }
        }

        private func removeDismissMonitors() {
            if let g = globalMonitor { NSEvent.removeMonitor(g); globalMonitor = nil }
            if let l = localMonitor { NSEvent.removeMonitor(l); localMonitor = nil }
            if let k = keyMonitor { NSEvent.removeMonitor(k); keyMonitor = nil }
        }
    }
}
