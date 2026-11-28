//
//  FolderPopoverView.swift
//  Docky
//

import AppKit
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

struct FolderPopoverView: View {
    let tile: FolderTile
    let initialSnapshot: FolderContentsSnapshot
    @Binding var isPresented: Bool
    /// Token for FolderQuickLookController, so only this grid's presenter
    /// closes the preview it opened.
    private weak var quickLookOwner: AnyObject?
    let onPopoverSizeChange: (CGSize) -> Void

    @ObservedObject private var permissions = PermissionsService.shared
    @ObservedObject private var folderAccess = FolderAccessService.shared
    @State private var currentEntry: FolderPopoverEntry
    @State private var backHistory: [FolderPopoverEntry]
    @State private var selectedItemID: String?
    /// The highlight shows once the pointer or keyboard has moved it, like
    /// the Dock (nothing is highlighted when the grid opens).
    @State private var showsSelection = false
    @State private var typeBuffer = ""
    @State private var typeBufferAt: TimeInterval = 0
    @State private var watchedEntryURL: URL?
    @State private var springLoadingItemID: String?
    @State private var springLoadTask: Task<Void, Never>?
    private let subfolderSpringLoadDwell: TimeInterval = 0.7

    private let maxGridColumnCount = 8
    private let gridItemWidth: CGFloat = 144
    private let gridItemHeight: CGFloat = 158
    private let gridItemSpacing: CGFloat = 4
    private let contentPadding: CGFloat = 20
    private let minGridWidth: CGFloat = 320
    private let minGridHeight: CGFloat = 240
    private let maxGridHeight: CGFloat = 840
    private let headerHeight: CGFloat = 38

    init(
        tile: FolderTile,
        initialSnapshot: FolderContentsSnapshot,
        isPresented: Binding<Bool>,
        quickLookOwner: AnyObject? = nil,
        onPopoverSizeChange: @escaping (CGSize) -> Void = { _ in }
    ) {
        self.tile = tile
        self.initialSnapshot = initialSnapshot
        _isPresented = isPresented
        self.quickLookOwner = quickLookOwner
        self.onPopoverSizeChange = onPopoverSizeChange
        let rootEntry = FolderPopoverEntry(
            url: tile.url,
            displayName: tile.displayName,
            snapshot: initialSnapshot
        )
        _currentEntry = State(initialValue: rootEntry)
        _backHistory = State(initialValue: [])
        _selectedItemID = State(initialValue: nil)
    }

    var body: some View {
        #if DEBUG
        let _ = Self._printChanges()
        #endif

        bodyContent
            .task(id: reloadKey) {
                syncWatchedFolder()
                await refreshEntries()
                guard !Task.isCancelled else { return }
                selectDefaultItemIfNeeded()
                reportPopoverSize()
            }
            .background {
                FolderPopoverKeyMonitor { event in
                    handleKeyDown(event)
                }
            }
            .onAppear {
                syncWatchedFolder()
                selectDefaultItemIfNeeded()
                reportPopoverSize()
            }
            .onDisappear {
                stopWatchingCurrentFolder()
            }
            .onChange(of: popoverSize) { _ in
                reportPopoverSize()
            }
            .onChange(of: selectedItemID) { _ in
                guard let quickLookOwner, let selectedItemURL else { return }
                FolderQuickLookController.shared.retarget(selectedItemURL, owner: quickLookOwner)
            }
    }

    @ViewBuilder
    private var bodyContent: some View {
        VStack(spacing: 0) {
            navigationHeader

            if case .unreadable = currentEntry.snapshot {
                unreadableState
            } else if items.isEmpty {
                emptyState
            } else {
                gridContentsView
            }
        }
        .frame(width: popoverWidth, height: popoverHeight)
        .background(.ultraThickMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: nil) { providers in
            moveDroppedFiles(providers: providers, into: currentEntry.url)
            return true
        }
    }

    private var items: [URL] {
        FolderAccessService.shared.sortedItems(in: currentEntry.snapshot, sortMode: tile.sortMode)
    }

    private var popoverItems: [FolderPopoverItem] {
        items.map(FolderPopoverItem.url) + [.action(openInFinderItem)]
    }

    private var openInFinderItem: FolderPopoverAction {
        FolderPopoverAction(
            id: "open-in-finder",
            title: "Open in Finder",
            systemImageName: "arrowshape.turn.up.right.circle"
        ) {
            openCurrentFolderInFinder()
        }
    }

    private var gridContentsView: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: gridColumns, spacing: gridItemSpacing) {
                    ForEach(popoverItems) { item in
                        cardButton(for: item) {
                            switch item {
                            case .url(let itemURL):
                                FolderPopoverItemView(url: itemURL)
                            case .action(let action):
                                FolderPopoverActionItemView(action: action)
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.primary.opacity(0.12))
                                .opacity(showsSelection && selectedItemID == item.id ? 1 : 0)
                        )
                        .id(item.id)
                    }
                }
                .padding(contentPadding)
            }
            .onChange(of: selectedItemID) { id in
                guard let id else { return }
                proxy.scrollTo(id)
            }
        }
    }

    @ViewBuilder
    private func cardButton<Label: View>(for item: FolderPopoverItem, @ViewBuilder label: () -> Label) -> some View {
        switch item {
        case .url(let itemURL):
            let isFolder = isNavigableFolder(itemURL)
            Button {
                selectedItemID = item.id
                handleSelection(of: itemURL)
            } label: {
                label()
            }
            .buttonStyle(.plain)
            .onDrag {
                dragItemProvider(for: itemURL)
            }
            .onHover { isHovering in
                guard isHovering else { return }
                selectedItemID = item.id
                showsSelection = true
            }
            .background {
                ContextActionMenuPresenter { _ in
                    contextActions(for: itemURL)
                }
            }
            // Folder-only drop target: hover-dwell navigates into the folder
            // (classic spring-loaded folders), and releasing files there moves
            // them into that folder rather than the popover's current folder.
            // Non-folder items pass through to the body-level drop.
            .onDrop(
                of: isFolder ? [UTType.fileURL.identifier] : [],
                isTargeted: isFolder ? subfolderSpringLoadBinding(for: itemURL) : nil,
                perform: { providers in
                    guard isFolder else { return false }
                    cancelSubfolderSpringLoad()
                    moveDroppedFiles(providers: providers, into: itemURL)
                    return true
                }
            )
        case .action(let action):
            Button(action: action.handler) {
                label()
            }
            .buttonStyle(.plain)
            .onHover { isHovering in
                guard isHovering else { return }
                selectedItemID = item.id
                showsSelection = true
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(nsImage: IconCacheService.shared.icon(forFileURL: currentEntry.url))
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 112, height: 112)

            Text("No visible items")
                .font(.headline)
                .foregroundStyle(.primary)

            Text(currentEntry.displayName)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
    }

    private var unreadableState: some View {
        VStack(spacing: 12) {
            Image(nsImage: IconCacheService.shared.icon(forFileURL: currentEntry.url))
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 112, height: 112)

            Text("Can't read folder contents")
                .font(.headline)
                .foregroundStyle(.primary)

            Text(currentEntry.displayName)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(20)
    }

    private var navigationHeader: some View {
        HStack(spacing: 12) {
            if !backHistory.isEmpty {
                Button(action: navigateBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 28, height: 28)
                    .background(
                        Circle()
                            .fill(.regularMaterial)
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(.white.opacity(0.14))
                    )
                }
                .buttonStyle(.plain)
            }

            Text(currentEntry.displayName)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, contentPadding)
        .padding(.top, 16)
        .frame(height: headerHeight, alignment: .center)
    }

    private var gridColumns: [GridItem] {
        Array(
            repeating: GridItem(.fixed(gridItemWidth), spacing: gridItemSpacing, alignment: .top),
            count: gridColumnCount
        )
    }

    private var gridColumnCount: Int {
        min(max(popoverItems.count, 1), maxGridColumnCount)
    }

    private var gridRowCount: Int {
        max(Int(ceil(Double(popoverItems.count) / Double(gridColumnCount))), 1)
    }

    private var popoverWidth: CGFloat {
        if case .unreadable = currentEntry.snapshot {
            return 360
        }

        if items.isEmpty {
            return 320
        }

        let gridWidth = CGFloat(gridColumnCount) * gridItemWidth + CGFloat(max(gridColumnCount - 1, 0)) * gridItemSpacing
        return max(minGridWidth, gridWidth + contentPadding * 2)
    }

    private var popoverHeight: CGFloat {
        if case .unreadable = currentEntry.snapshot {
            return 258
        }

        if items.isEmpty {
            return 218
        }

        let gridHeight = CGFloat(gridRowCount) * gridItemHeight + CGFloat(max(gridRowCount - 1, 0)) * gridItemSpacing
        let totalHeight = gridHeight + contentPadding * 2 + headerHeight + 16
        return min(max(totalHeight, minGridHeight), maxGridHeight)
    }

    private var popoverSize: CGSize {
        CGSize(width: popoverWidth, height: popoverHeight)
    }

    private var reloadKey: String {
        "\(currentEntry.url.path)|\(permissions.userFolders)|\(folderAccess.changeToken)|\(isPresented)"
    }

    private var watcherOwnerID: String {
        "folder-popover:\(tile.url.standardizedFileURL.path)"
    }

    private func handleSelection(of itemURL: URL) {
        if isNavigableFolder(itemURL) {
            backHistory.append(currentEntry)
            currentEntry = FolderPopoverEntry(
                url: itemURL,
                displayName: displayName(for: itemURL),
                snapshot: FolderAccessService.shared.snapshot(of: itemURL)
            )
            selectDefaultItemIfNeeded()
            return
        }

        open(itemURL)
    }

    private func navigateBack() {
        guard let previousEntry = backHistory.popLast() else { return }
        currentEntry = previousEntry
        selectDefaultItemIfNeeded()
    }

    private func open(_ itemURL: URL) {
        let opened = NSWorkspace.shared.open(itemURL)
        if opened {
            isPresented = false
        }
    }

    private func contextActions(for itemURL: URL) -> [ContextAction] {
        var actions: [ContextAction] = []
        if isNavigableFolder(itemURL) {
            actions.append(.action(String(localized: "Reveal in Finder"), image: contextMenuSymbol("rectangle.stack.badge.plus")) {
                revealInFinder(itemURL)
            })
            actions.append(.action(String(localized: "Open in Finder"), image: contextMenuSymbol("folder")) {
                openInFinder(itemURL)
            })
            return actions
        }

        actions = fileContextActions(for: itemURL)
        actions.append(.divider)
        actions.append(.action(String(localized: "Reveal in Finder"), image: contextMenuSymbol("rectangle.stack.badge.plus")) {
            revealInFinder(itemURL)
        })
        return actions
    }

    private func revealInFinder(_ itemURL: URL) {
        Task {
            if await AppleScriptService.shared.revealInFinder(itemURL) {
                isPresented = false
            }
        }
    }

    private func openInFinder(_ itemURL: URL) {
        Task {
            if await AppleScriptService.shared.openFinderWindow(for: itemURL) {
                isPresented = false
            }
        }
    }

    private func isNavigableFolder(_ itemURL: URL) -> Bool {
        FolderItemInfo.isNavigableFolder(itemURL)
    }

    private func displayName(for itemURL: URL) -> String {
        FolderItemInfo.displayName(for: itemURL)
    }

    private func openCurrentFolderInFinder() {
        openInFinder(currentEntry.url)
    }

    /// Closes the popover when a drag starts so the user gets the screen
    /// real estate back while dragging. The AppKit drag session survives the
    /// popover dismissal because the drag image is owned at the screen level
    /// (same pattern as AppFolderTileView.beginDragOutOfFolder).
    private func dragItemProvider(for itemURL: URL) -> NSItemProvider {
        isPresented = false
        return FolderItemInfo.dragItemProvider(for: itemURL)
    }

    /// Spring-loaded drop landing: moves the dragged URLs into `destination`.
    /// Cross-volume drops fall back to a copy. Skips items that already live
    /// in the destination folder.
    private func moveDroppedFiles(providers: [NSItemProvider], into destination: URL) {
        FolderItemInfo.moveDroppedFiles(providers: providers, into: destination) { failures in
            isPresented = false
            DockDragService.shared.clear()
            presentDropFailureAlert(failures)
        }
    }

    /// Drives subfolder spring-loading: when a drag enters a folder card,
    /// schedule a navigation; when it leaves, cancel. The navigation pushes
    /// the current entry onto backHistory and replaces it with the subfolder
    /// — the same code path the user gets when they click into a folder.
    private func subfolderSpringLoadBinding(for itemURL: URL) -> Binding<Bool> {
        let itemID = itemURL.absoluteString
        return Binding(
            get: { springLoadingItemID == itemID },
            set: { isTargeted in
                if isTargeted {
                    scheduleSubfolderSpringLoad(into: itemURL)
                } else if springLoadingItemID == itemID {
                    cancelSubfolderSpringLoad()
                }
            }
        )
    }

    private func scheduleSubfolderSpringLoad(into itemURL: URL) {
        let itemID = itemURL.absoluteString
        guard springLoadingItemID != itemID else { return }
        springLoadTask?.cancel()
        springLoadingItemID = itemID
        let dwell = subfolderSpringLoadDwell
        springLoadTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(dwell * 1_000_000_000))
            guard !Task.isCancelled, springLoadingItemID == itemID else { return }
            springLoadingItemID = nil
            handleSelection(of: itemURL)
        }
    }

    private func cancelSubfolderSpringLoad() {
        springLoadTask?.cancel()
        springLoadTask = nil
        springLoadingItemID = nil
    }

    private func selectDefaultItemIfNeeded() {
        if let selectedItemID, popoverItems.contains(where: { $0.id == selectedItemID }) {
            return
        }

        selectedItemID = popoverItems.first(where: { item in
            if case .url = item {
                return true
            }
            return false
        })?.id ?? popoverItems.first?.id
    }

    /// Dock-style grid keys: arrows move, Space toggles Quick Look, Return
    /// opens, Esc goes back a folder or closes.
    private func handleKeyDown(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        // Arrow keys carry .function/.numericPad, so only reject real modifiers.
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }

        switch event.keyCode {
        case 123: moveSelection(dx: -1, dy: 0)   // ←
        case 124: moveSelection(dx: 1, dy: 0)    // →
        case 125: moveSelection(dx: 0, dy: 1)    // ↓
        case 126: moveSelection(dx: 0, dy: -1)   // ↑
        case 36, 76:                             // Return, Enter
            activateSelection()
        case 53:                                 // Esc
            if backHistory.isEmpty {
                isPresented = false
            } else {
                navigateBack()
            }
        case 49:                                 // Space
            if !event.isARepeat { toggleQuickLook() }
        default:
            return typeSelect(event)
        }
        return true
    }

    /// Type the start of a name to jump to it, like Finder and the List stack.
    private func typeSelect(_ event: NSEvent) -> Bool {
        guard let characters = event.charactersIgnoringModifiers, !characters.isEmpty,
              characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if now - typeBufferAt > 1 { typeBuffer = "" }
        typeBufferAt = now
        typeBuffer += characters

        let items = popoverItems
        let titles = items.map { item -> String in
            switch item {
            case .url(let url): displayName(for: url)
            case .action(let action): action.title
            }
        }
        if let index = FolderListLayout.typeSelectIndex(titles: titles, query: typeBuffer) {
            selectedItemID = items[index].id
            showsSelection = true
        }
        return true
    }

    private func moveSelection(dx: Int, dy: Int) {
        let ids = popoverItems.map(\.id)
        guard !ids.isEmpty else { return }
        guard showsSelection, let current = ids.firstIndex(where: { $0 == selectedItemID }) else {
            showsSelection = true
            selectDefaultItemIfNeeded()
            return
        }
        let next = FolderListLayout.gridIndex(
            from: current, count: ids.count, columns: gridColumnCount, dx: dx, dy: dy
        )
        selectedItemID = ids[next]
    }

    private func activateSelection() {
        guard let selectedItemID,
              let item = popoverItems.first(where: { $0.id == selectedItemID }) else { return }
        switch item {
        case .url(let url): handleSelection(of: url)
        case .action(let action): action.handler()
        }
    }

    private func toggleQuickLook() {
        guard let quickLookOwner else { return }
        let quickLook = FolderQuickLookController.shared
        if quickLook.isShowing(for: quickLookOwner) {
            quickLook.close(owner: quickLookOwner)
        } else if let selectedItemURL {
            quickLook.show(selectedItemURL, owner: quickLookOwner)
        }
    }

    private var selectedItemURL: URL? {
        guard let selectedItemID else { return nil }

        for item in popoverItems {
            guard item.id == selectedItemID else { continue }
            if case .url(let url) = item {
                return url
            }
        }

        return nil
    }

    /// Re-reads the current folder and the back stack off the main thread.
    /// Navigation can happen while a read is in flight, so each result is
    /// applied only to the entry it was read for.
    private func refreshEntries() async {
        let refreshedCurrent = await refreshedEntry(for: currentEntry)
        guard !Task.isCancelled else { return }
        if currentEntry.url == refreshedCurrent.url {
            currentEntry = refreshedCurrent
        }

        for entry in backHistory {
            let refreshed = await refreshedEntry(for: entry)
            guard !Task.isCancelled else { return }
            if let index = backHistory.firstIndex(where: { $0.url == refreshed.url }) {
                backHistory[index] = refreshed
            }
        }
    }

    private func refreshedEntry(for entry: FolderPopoverEntry) async -> FolderPopoverEntry {
        FolderPopoverEntry(
            url: entry.url,
            displayName: entry.displayName,
            snapshot: await FolderAccessService.shared.refreshedSnapshot(of: entry.url)
        )
    }

    private func syncWatchedFolder() {
        let normalizedCurrentURL = currentEntry.url.standardizedFileURL
        if let watchedEntryURL, watchedEntryURL != normalizedCurrentURL {
            folderAccess.endWatching(watchedEntryURL, ownerID: watcherOwnerID)
        }

        watchedEntryURL = normalizedCurrentURL
        folderAccess.beginWatching(normalizedCurrentURL, ownerID: watcherOwnerID)
    }

    private func stopWatchingCurrentFolder() {
        guard let watchedEntryURL else {
            return
        }

        folderAccess.endWatching(watchedEntryURL, ownerID: watcherOwnerID)
        self.watchedEntryURL = nil
    }

    private func reportPopoverSize() {
        onPopoverSizeChange(popoverSize)
    }

}

private struct FolderPopoverEntry: Equatable {
    let url: URL
    let displayName: String
    let snapshot: FolderContentsSnapshot
}

private enum FolderPopoverItem: Identifiable {
    case url(URL)
    case action(FolderPopoverAction)

    var id: String {
        switch self {
        case .url(let url):
            url.absoluteString
        case .action(let action):
            action.id
        }
    }
}

private struct FolderPopoverAction: Identifiable {
    let id: String
    let title: String
    let systemImageName: String
    let handler: () -> Void
}

private struct FolderPopoverItemView: View {
    let url: URL

    var body: some View {
        VStack(spacing: 8) {
            FilePreviewImage(url: url, maxPixelSize: IconCacheService.gridThumbnailPixelExtent)
                .frame(width: 112, height: 112)

            Text(displayName)
                .font(.callout)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 158, alignment: .top)
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var displayName: String {
        (try? url.resourceValues(forKeys: [.localizedNameKey]).localizedName) ?? url.lastPathComponent
    }
}

private struct FolderPopoverActionItemView: View {
    let action: FolderPopoverAction

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: action.systemImageName)
                .font(.system(size: 64, weight: .ultraLight))
                .foregroundStyle(.primary)
                .frame(width: 112, height: 112)

            Text(action.title)
                .font(.callout)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 158, alignment: .top)
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct FolderPopoverKeyMonitor: NSViewRepresentable {
    let keyDownHandler: (NSEvent) -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(keyDownHandler: keyDownHandler)
    }

    func makeNSView(context: Context) -> KeyMonitorView {
        let view = KeyMonitorView()
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: KeyMonitorView, context: Context) {
        context.coordinator.keyDownHandler = keyDownHandler
        context.coordinator.attach(to: nsView)
    }

    static func dismantleNSView(_ nsView: KeyMonitorView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator {
        var keyDownHandler: (NSEvent) -> Bool
        private weak var view: NSView?
        private var eventMonitor: Any?

        init(keyDownHandler: @escaping (NSEvent) -> Bool) {
            self.keyDownHandler = keyDownHandler
        }

        func attach(to view: NSView) {
            self.view = view

            guard eventMonitor == nil else { return }
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let view = self.view, view.window?.isKeyWindow == true else {
                    return event
                }

                return self.keyDownHandler(event) ? nil : event
            }
        }

        func detach() {
            guard let eventMonitor else { return }
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }

        deinit {
            detach()
        }
    }
}

private final class KeyMonitorView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

/// Finder-style report for files a drop couldn't move or copy (name
/// clash, permissions, full disk). Does nothing when all succeeded.
@MainActor
func presentDropFailureAlert(_ failures: [String]) {
    guard !failures.isEmpty else { return }
    let alert = NSAlert()
    alert.messageText = failures.count == 1
        ? String(localized: "Couldn't move 1 item")
        : String(localized: "Couldn't move \(failures.count) items")
    alert.informativeText = failures.prefix(10).joined(separator: "\n")
        + (failures.count > 10 ? "\n…" : "")
    alert.alertStyle = .warning
    alert.addButton(withTitle: "OK")
    alert.runModal()
}

final class FolderQuickLookController: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = FolderQuickLookController()

    private var previewURL: URL?
    private weak var owner: AnyObject?

    var frame: CGRect? {
        QLPreviewPanel.sharedPreviewPanelExists() ? QLPreviewPanel.shared()?.frame : nil
    }

    var isKeyWindow: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared()?.isKeyWindow == true
    }

    func isShowing(for owner: AnyObject) -> Bool {
        self.owner === owner
            && QLPreviewPanel.sharedPreviewPanelExists()
            && QLPreviewPanel.shared()?.isVisible == true
    }

    /// Shows the preview in front of Docky's panels without taking key, so
    /// the caller keeps the keyboard (Space closes it again). Plain
    /// `orderFront` doesn't show the panel from a non-active app; a raised
    /// level plus `orderFrontRegardless` does.
    func show(_ url: URL, owner: AnyObject) {
        self.owner = owner
        previewURL = url
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        panel.orderFrontRegardless()
    }

    /// Follows the owner's highlight while its preview is open.
    func retarget(_ url: URL, owner: AnyObject) {
        guard isShowing(for: owner), url != previewURL else { return }
        previewURL = url
        QLPreviewPanel.shared()?.reloadData()
    }

    /// Closes the preview only if `owner` opened it, so a stale presenter
    /// can't close a newer one's preview.
    func close(owner: AnyObject) {
        guard self.owner === owner else { return }
        self.owner = nil
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared()?.isVisible == true {
            QLPreviewPanel.shared()?.orderOut(nil)
        }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewURL == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        previewURL as NSURL?
    }
}
