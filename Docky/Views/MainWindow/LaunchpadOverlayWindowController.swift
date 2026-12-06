//
//  LaunchpadOverlayWindowController.swift
//  Docky
//

import AppKit
import Combine
import SwiftUI

final class LaunchpadOverlayWindowController: NSWindowController {
    private weak var mainWindow: MainWindow?
    private var cancellables: Set<AnyCancellable> = []
    private var isInterruptingMainWindow = false
    private let animationDuration: TimeInterval = 0.18
    private let preferences = DockyPreferences.shared
    /// The screen the launchpad is currently anchored to. Resolved at present
    /// time from the cursor location so the overlay always opens on the
    /// display the user is looking at.
    private weak var anchoredScreen: NSScreen?

    init(mainWindow: MainWindow) {
        self.mainWindow = mainWindow

        let overlayWindow = LaunchpadOverlayWindow()
        let hostingController = NSHostingController(rootView: LaunchpadOverlayView())
        overlayWindow.contentViewController = hostingController

        super.init(window: overlayWindow)

        prepareOverlayWindow()
        observeOverlayPresentation()
        observeSpaceBehavior()
        observeMainWindow()
        observeAppActivation()
        observeScreenConfiguration()
    }

    /// Cmd+Tab (and any other path that puts another app frontmost) takes
    /// focus away from Docky, so the launchpad — which presented itself by
    /// activating Docky — should dismiss to match the user's intent.
    private func observeAppActivation() {
        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            .receive(on: DispatchQueue.main)
            .sink { _ in
                guard LaunchpadOverlayService.shared.isPresented else { return }
                LaunchpadOverlayService.shared.dismiss()
            }
            .store(in: &cancellables)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    private func observeOverlayPresentation() {
        LaunchpadOverlayService.shared.$isPresented
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isPresented in
                guard let self else { return }
                if isPresented {
                    self.presentOverlay()
                } else {
                    self.dismissOverlay()
                }
            }
            .store(in: &cancellables)
    }

    private func observeMainWindow() {
        NotificationCenter.default.publisher(for: NSWindow.didMoveNotification, object: mainWindow)
            .merge(with: NotificationCenter.default.publisher(for: NSWindow.didResizeNotification, object: mainWindow))
            .merge(with: NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification, object: mainWindow))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateFrame()
            }
            .store(in: &cancellables)
    }

    private func presentOverlay() {
        guard let window else { return }

        anchoredScreen = screenForCursor()
        updateWallpaper(for: anchoredScreen)
        updateFrame()
        beginMainWindowInteraction()
        window.ignoresMouseEvents = false
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        animateWindowAlpha(to: 1)
    }

    private static func displayID(for screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private func observeScreenConfiguration() {
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                let anchoredID = self.anchoredScreen.flatMap(Self.displayID(for:))
                self.anchoredScreen = NSScreen.screens.first { Self.displayID(for: $0) == anchoredID }
                    ?? self.screenForCursor()
                self.updateFrame()
                self.updateWallpaper(for: self.anchoredScreen)
            }
            .store(in: &cancellables)
    }

    private func screenForCursor() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouseLocation) }
            ?? mainWindow?.screen
            ?? NSScreen.main
    }

    private func updateWallpaper(for screen: NSScreen?) {
        let url = screen.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
        if LaunchpadOverlayService.shared.wallpaperURL != url {
            LaunchpadOverlayService.shared.wallpaperURL = url
        }
    }

    private func dismissOverlay() {
        animateWindowAlpha(to: 0) { [weak self] in
            guard let self, let window = self.window else { return }

            window.ignoresMouseEvents = true
            window.orderOut(nil)
            self.mainWindow?.makeKey()
        }
        endMainWindowInteraction()
    }

    private func prepareOverlayWindow() {
        guard let window else { return }

        updateFrame()
        window.collectionBehavior = preferences.windowSpaceBehavior.collectionBehavior(includesFullScreenAuxiliary: true)
        configureHiddenWindowState()
    }

    private func observeSpaceBehavior() {
        observeChanges { [weak self] in
            let behavior = DockyPreferences.shared.windowSpaceBehavior
            self?.window?.collectionBehavior = behavior.collectionBehavior(includesFullScreenAuxiliary: true)
        }
        .store(in: &cancellables)
    }

    private func configureHiddenWindowState() {
        guard let window else { return }

        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderOut(nil)
    }

    private func animateWindowAlpha(to alphaValue: CGFloat, completion: (() -> Void)? = nil) {
        guard let window else {
            completion?()
            return
        }

        window.animator().alphaValue = window.alphaValue

        NSAnimationContext.runAnimationGroup { context in
            context.duration = animationDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().alphaValue = alphaValue
        } completionHandler: {
            completion?()
        }
    }

    private func updateFrame() {
        guard let window else { return }
        let screenFrame = anchoredScreen?.frame
            ?? mainWindow?.screen?.frame
            ?? NSScreen.main?.frame
            ?? .zero
        guard !screenFrame.isEmpty else { return }
        window.setFrame(screenFrame, display: window.isVisible)
    }

    private func beginMainWindowInteraction() {
        guard !isInterruptingMainWindow else { return }
        mainWindow?.beginInteraction()
        isInterruptingMainWindow = true
    }

    private func endMainWindowInteraction() {
        guard isInterruptingMainWindow else { return }
        mainWindow?.endInteraction()
        isInterruptingMainWindow = false
    }
}

private final class LaunchpadOverlayWindow: NSWindow {
    private let backgroundBlurRadius = 40

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        super.order(place, relativeTo: otherWin)
        applyBackgroundBlur()
    }

    /// Mirrors `MainWindow.applyBackgroundBlur` so the launchpad overlay rides
    /// the same private SkyLight backdrop blur as the dock chrome. Applied on
    /// every order — the window number is only valid once the window is on
    /// screen, and `orderOut` invalidates it.
    private func applyBackgroundBlur() {
        guard windowNumber > 0 else { return }
        _ = CGSSetWindowBackgroundBlurRadius(
            CGSMainConnectionID(),
            windowNumber,
            backgroundBlurRadius
        )
    }
}

/// Live state for an in-flight Launchpad drag. The display layer
/// reorders entries based on `targetIndex` so siblings shift to make
/// way as the cursor moves; the dragged tile renders both as a
/// translucent placeholder in its preview slot and as a floating
/// copy that follows the cursor.
private struct LaunchpadDragState: Equatable {
    let layoutItemID: String
    let originIndex: Int
    /// Insert position the dragged item would land at if dropped now.
    var targetIndex: Int
    /// Cursor location in the launchpad grid coordinate space.
    var location: CGPoint
    /// When non-nil the drag is hovering over a single cell long
    /// enough to convert from a reorder into a folder merge.
    var mergeTargetItemID: String?
    /// Resting cell geometry captured at drag-start. Hit-testing uses
    /// this frozen grid instead of the live frames, which reflow as the
    /// preview shifts tiles aside — resolving against moving geometry is
    /// what makes a near-stationary cursor flicker between two indices.
    let frameSnapshot: [String: CGRect]
}

/// Survives removal of the expanded folder view; membership changes only
/// after the mouse is released over the main Launchpad.
private struct FolderExtractionDragState {
    let app: AppTile
    let sourceFolderID: String
    var location: CGPoint
    var targetIndex: Int
    let frameSnapshot: [String: CGRect]
}

/// Preference key that aggregates per-cell frames keyed by layout id.
/// Used by the drag handler to map the cursor to an insertion index.
private struct LaunchpadCellFramePreference: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

private struct LaunchpadOverlayView: View {
    @ObservedObject private var overlay = LaunchpadOverlayService.shared
    @Bindable private var preferences = DockyPreferences.shared
    @State private var searchText = ""
    @State private var selectedEntryID: String?
    @State private var selectedFolderEntryID: String?
    @State private var visiblePageID: String?
    /// Source of truth for vertical-mode scroll position. Tracks the
    /// entry currently anchored at the top of the viewport so we can
    /// auto-scroll to follow keyboard selection.
    @State private var visibleEntryID: String?
    @State private var expandedFolderID: String?
    @State private var renamingFolderID: String?
    @State private var renamingFolderDraft: String = ""
    /// Drives in-place rename of the expanded folder's title. Lifted to
    /// the parent so `handleKeyDown` can route Enter to commit and Esc
    /// to cancel before the launchpad-level monitor consumes them.
    @State private var isRenamingExpandedFolder: Bool = false
    @State private var expandedFolderRenameDraft: String = ""
    @State private var dragState: LaunchpadDragState?
    @State private var folderExtractionDrag: FolderExtractionDragState?
    @State private var cellFrames: [String: CGRect] = [:]
    /// Tile the cursor is currently dwelling over for a potential
    /// folder-merge, plus the timer that promotes it. Reorder tracks
    /// the cursor live; merge only kicks in after the cursor rests on
    /// one tile for `mergeDwellDuration`.
    @State private var pendingMergeHoverID: String?
    @State private var mergeDwellTask: Task<Void, Never>?
    @State private var isSearchFocused = false
    @FocusState private var isRenameFocused: Bool

    private static let launchpadGridCoordinateSpace = "launchpadGrid"
    private let mergeDwellDuration: TimeInterval = 0.45
    /// Deadband around a cell's midpoint, as a fraction of cell width,
    /// before the reorder commits to the other side. Prevents the
    /// dragged tile from oscillating at a boundary: the live grid reflow
    /// keeps sliding a new midpoint under a near-stationary cursor, and
    /// without this margin sub-pixel jitter flips the index every frame.
    private static let reorderHysteresisFraction: CGFloat = 0.25

    private let searchBarWidth: CGFloat = 280
    private let searchBarTopInset: CGFloat = 56
    private let searchBarHeight: CGFloat = 64
    /// Minimum inter-row spacing. The actual spacing grows past this when
    /// the configured rows don't fill the available height, so the grid
    /// stretches vertically to fit the chrome. Kept hardcoded because
    /// exposing it as a preference produced no perceivable change in the
    /// common case (the stretch-to-fill almost always wins).
    private let minRowSpacing: CGFloat = 32
    private let horizontalInset: CGFloat = 80
    /// Padding between the grid edge and the surrounding chrome — applied
    /// both below the search bar and above the page indicator so the grid
    /// sits visually balanced between the two.
    private let gridChromePadding: CGFloat = 56
    private let pageIndicatorBottomInset: CGFloat = 24
    /// Visual height occupied by the page-indicator dot row: each dot is
    /// 7pt with 8pt of tap-target padding on every side (7 + 16 = 23).
    private let pageIndicatorVisualHeight: CGFloat = 23
    private let wallpaperBlurRadius: CGFloat = 50
    /// Reference logical screen height the launchpad metrics are tuned
    /// for (1440p): at this height, icons render at exactly `baseIconSize`
    /// and gaps at the configured `columnSpacing` / `rowSpacing` values.
    /// Taller or shorter screens scale linearly off this baseline.
    private let referenceScreenHeight: CGFloat = 1440
    /// Reference label height below the icon, scaled with the icon.
    private let baseLabelHeight: CGFloat = 22

    var body: some View {
        #if DEBUG
        let _ = Self._printChanges()
        #endif

        GeometryReader { proxy in
            let topInset = searchBarTopInset + searchBarHeight + gridChromePadding
            // Mirror the top so the gap from the grid bottom to the page
            // indicator equals the gap from the search bar to the grid top.
            let bottomInset = pageIndicatorBottomInset + pageIndicatorVisualHeight + gridChromePadding
            // Linear scale off the 1440p reference (screen *height*).
            // Clamped at 1.0 so icons never exceed `baseIconSize`, and at
            // 0.5 so very small displays don't shrink the cell math
            // beyond legibility.
            let scale = max(0.5, min(1.0, proxy.size.height / referenceScreenHeight))
            let iconSize = preferences.launchpadBaseIconSize * scale
            let labelHeight = baseLabelHeight * scale
            let cellSpacing = iconSize * 0.04
            let scaledColumnSpacing = preferences.launchpadColumnSpacing * scale
            let scaledMinRowSpacing = minRowSpacing * scale
            let scaledHorizontalInset = horizontalInset * scale
            // Square cells: the cell side equals the natural card height
            // (icon + label + inter-spacing) so the grid item is aspect 1:1.
            // The icon stays at `iconSize`, centered horizontally inside
            // the square — the extra width becomes padding around the icon.
            let cellHeight = iconSize + labelHeight + cellSpacing
            let cellWidth = cellHeight
            let usableWidth = max(0, proxy.size.width - scaledHorizontalInset * 2)
            let usableHeight = max(0, proxy.size.height - topInset - bottomInset)
            // Columns from the user preference, but clamped so the row
            // doesn't overflow the screen on narrow displays.
            let configuredColumns = max(1, preferences.launchpadGridColumnCount)
            let configuredRows = max(1, preferences.launchpadGridRowCount)
            let maxColumnsThatFit = max(1, Int((usableWidth + scaledColumnSpacing) / (cellWidth + scaledColumnSpacing)))
            let maxRowsThatFit = max(1, Int((usableHeight + scaledMinRowSpacing) / (cellHeight + scaledMinRowSpacing)))
            let pageColumns = max(1, min(configuredColumns, maxColumnsThatFit))
            // Honor the configured row count, but never exceed what fits
            // on screen — otherwise rows would overflow the page.
            let pageRows = max(1, min(configuredRows, maxRowsThatFit))
            // Stretch the grid to fill `usableHeight`: distribute any
            // leftover vertical space across the inter-row gaps. The min
            // is the floor, so when the configured rows already fill the
            // height, spacing stays at the floor.
            let extraVertical = max(0, usableHeight - cellHeight * CGFloat(pageRows))
            let scaledRowSpacing = pageRows > 1
                ? max(scaledMinRowSpacing, extraVertical / CGFloat(pageRows - 1))
                : scaledMinRowSpacing
            let isVertical = preferences.launchpadLayoutAxis == .vertical
            let pageSize = pageColumns * pageRows
            let pages = isVertical ? [] : paginate(displayedEntries, pageSize: pageSize)
            // In vertical mode no page indicator / chevrons render, so
            // the bottom of the grid only needs the small ambient
            // padding the chrome reserves around all edges.
            let resolvedBottomInset = isVertical ? gridChromePadding : bottomInset

            ZStack {
                wallpaperBackground(in: proxy.size)

                Color.black
                    .opacity(1 - preferences.launchpadOverlayTransparency)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        overlay.dismiss()
                    }

                if isVertical {
                    verticalScrollView(
                        cellWidth: cellWidth,
                        cellHeight: cellHeight,
                        iconSide: iconSize,
                        columns: pageColumns,
                        columnSpacing: scaledColumnSpacing,
                        rowSpacing: scaledRowSpacing,
                        horizontalInset: scaledHorizontalInset,
                        topInset: topInset,
                        bottomInset: resolvedBottomInset
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Group {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 0) {
                                ForEach(pages.indices, id: \.self) { pageIndex in
                                    pageGrid(
                                        pageEntries: pages[pageIndex],
                                        cellWidth: cellWidth,
                                        cellHeight: cellHeight,
                                        iconSide: iconSize,
                                        pageWidth: proxy.size.width,
                                        columns: pageColumns,
                                        columnSpacing: scaledColumnSpacing,
                                        rowSpacing: scaledRowSpacing,
                                        horizontalInset: scaledHorizontalInset
                                    )
                                    .id("page-\(pageIndex)")
                                }
                            }
                            .scrollTargetLayout()
                        }
                        .scrollTargetBehavior(.paging)
                        .scrollPosition(id: $visiblePageID, anchor: .leading)
                        .scrollClipDisabled()
                        .padding(.top, topInset)
                        .padding(.bottom, resolvedBottomInset)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            LaunchpadPageScrollMonitor(
                                visiblePageID: $visiblePageID,
                                pagePrefix: "page-",
                                pageCount: pages.count,
                                isEnabled: overlay.isPresented && expandedFolder == nil
                                    && renamingFolderID == nil && dragState == nil && folderExtractionDrag == nil
                            )
                        }
                        .onChange(of: selectedEntryID) { selection in
                            guard let selection,
                                  let pageIndex = pageIndex(for: selection, in: pages) else { return }
                            scrollToPage(index: pageIndex, pageCount: pages.count)
                        }
                        .onChange(of: visiblePageID) { _ in
                            guard expandedFolder == nil else { return }
                            let page = pages[currentPageIndex(in: pages)]
                            if !page.contains(where: { $0.id == selectedEntryID }) {
                                selectedEntryID = page.first?.id
                            }
                        }
                        .onChange(of: filteredEntries.map(\.id)) { _ in
                            synchronizeSelection()
                            if let selection = selectedEntryID,
                               let index = pageIndex(for: selection, in: pages) {
                                scrollToPage(index: index, pageCount: pages.count)
                            }
                        }
                    }
                }

                VStack {
                    // ZStack so the surrounding band acts as a dismiss
                    // target. The full-width clear layer sits behind the
                    // capsule, so taps on the capsule (text field, clear,
                    // gear) still route to their owners and only clicks
                    // in the empty strip flow through to `overlay.dismiss`.
                    // The capsule is bottom-anchored so it lands at the
                    // same y-position the previous `.padding(.top:)` gave it.
                    ZStack(alignment: .bottom) {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { overlay.dismiss() }
                        searchField
                            .frame(width: searchBarWidth, height: searchBarHeight)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: searchBarHeight + searchBarTopInset)

                    Spacer()

                    if !isVertical {
                        pageIndicator(pageCount: pages.count, currentIndex: currentPageIndex(in: pages)) { index in
                            scrollToPage(index: index, pageCount: pages.count)
                        }
                        .padding(.bottom, pageIndicatorBottomInset)
                    }
                }

                if !isVertical {
                    pageNavigationChevrons(pageCount: pages.count, currentIndex: currentPageIndex(in: pages))
                }

                if let renamingFolderID {
                    folderRenameOverlay(folderID: renamingFolderID)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        .zIndex(2)
                }

                if let folder = expandedFolder {
                    ExpandedFolderOverlay(
                        folder: folder,
                        folderLayoutID: folderLayoutID(for: folder),
                        sourceCellSize: CGSize(width: cellWidth, height: cellHeight),
                        sourceIconSide: iconSize,
                        columnsPerPage: pageColumns,
                        rowsPerPage: pageRows,
                        isRenaming: $isRenamingExpandedFolder,
                        renameDraft: $expandedFolderRenameDraft,
                        selectedEntryID: $selectedFolderEntryID,
                        parentCoordinateSpace: Self.launchpadGridCoordinateSpace,
                        onExtract: { app, location in
                            beginFolderExtraction(app: app, folderID: folderLayoutID(for: folder), at: location)
                        },
                        onLaunch: { app in
                            launch(app)
                        },
                        onDismiss: {
                            dismissExpandedFolder()
                        },
                        onCommitRename: {
                            commitExpandedFolderRename()
                        }
                    )
                    // Scale 1.3 → 1.0 with a fade gives the "falling on top"
                    // feel the user asked for. Symmetric so dismiss reverses
                    // it: scale 1.0 → 1.3 with a fade out.
                    .transition(.scale(scale: 1.3).combined(with: .opacity))
                    .zIndex(1)
                }

                // Floating copy of the dragged tile, anchored to the
                // cursor. The grid below keeps a translucent ghost in
                // the dragged item's preview slot, so siblings shift
                // around it while this duplicate follows the pointer.
                if let dragState,
                   let entry = filteredEntries.first(where: { layoutItemID(for: $0) == dragState.layoutItemID }) {
                    floatingDragPreview(for: entry, cellSize: CGSize(width: cellWidth, height: cellHeight), iconSide: iconSize)
                        .position(dragState.location)
                        .scaleEffect(1.08)
                        .shadow(color: .black.opacity(0.35), radius: 22, y: 12)
                        .opacity(0.95)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                        .zIndex(5)
                }
                if let extraction = folderExtractionDrag {
                    LaunchpadAppCard(
                        app: extraction.app,
                        cellSize: CGSize(width: cellWidth, height: cellHeight),
                        iconSide: iconSize
                    )
                    .position(extraction.location)
                    .scaleEffect(1.08)
                    .shadow(color: .black.opacity(0.35), radius: 22, y: 12)
                    .allowsHitTesting(false)
                    .zIndex(5)
                }
            }
            .coordinateSpace(name: Self.launchpadGridCoordinateSpace)
            .onPreferenceChange(LaunchpadCellFramePreference.self) { frames in
                cellFrames = frames
            }
            .ignoresSafeArea()
            .environment(\.colorScheme, preferredColorScheme)
            .onExitCommand {
                if folderExtractionDrag != nil {
                    folderExtractionDrag = nil
                } else if isRenamingExpandedFolder {
                    cancelExpandedFolderRename()
                } else if renamingFolderID != nil {
                    dismissRename(save: false)
                } else if expandedFolder != nil {
                    dismissExpandedFolder()
                } else {
                    overlay.dismiss()
                }
            }
            .background {
                LaunchpadOverlayInputMonitor(
                    keyDownHandler: { event in
                        handleKeyDown(event, columnCount: pageColumns, rowCount: pageRows)
                    },
                    folderDragHandler: { location, isEnded in
                        handleFolderExtraction(
                            at: location,
                            isEnded: isEnded,
                            bounds: CGRect(origin: .zero, size: proxy.size)
                        )
                    }
                )
            }
            .onChange(of: expandedFolderID) { _ in
                selectedFolderEntryID = expandedFolder?.apps.first.map { "app:\($0.bundleIdentifier)" }
            }
            .onAppear {
                isSearchFocused = overlay.isPresented
                synchronizeSelection()
            }
            // Reset before the controller presents its window, so a deferred
            // SwiftUI update cannot erase the user's first typed character.
            .onReceive(overlay.$isPresented) { isPresented in
                if isPresented {
                    expandedFolderID = nil
                    cancelExpandedFolderRename()
                    searchText = ""
                    isSearchFocused = true
                    synchronizeSelection()
                } else {
                    isSearchFocused = false
                    folderExtractionDrag = nil
                }
            }
        }
    }

    /// Loads the launchpad's full-screen backdrop image. Prefers the
    /// user-configured `launchpadBackgroundImagePath`; falls back to the
    /// cached desktop wallpaper for the active screen. The blur is done
    /// in-window (rather than via the SkyLight backdrop on the window)
    /// so we can guarantee that the visible base is an image — not
    /// whatever app windows happen to sit underneath. Blur is gated on
    /// `launchpadBackgroundBlursImage` so a curated image can render
    /// crisp when the user picks one.
    @ViewBuilder
    private func wallpaperBackground(in size: CGSize) -> some View {
        if let image = launchpadBackgroundImage {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .blur(radius: preferences.launchpadBackgroundBlursImage ? wallpaperBlurRadius : 0, opaque: true)
                .clipped()
                .allowsHitTesting(false)
        }
    }

    private var launchpadBackgroundImage: NSImage? {
        if let path = preferences.launchpadBackgroundImagePath,
           !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            if let image = IconCacheService.shared.image(forImageFileURL: url) {
                return image
            }
        }
        if let url = overlay.wallpaperURL,
           let image = IconCacheService.shared.image(forImageFileURL: url) {
            return image
        }
        return nil
    }

    private func pageGrid(
        pageEntries: [LaunchpadEntry],
        cellWidth: CGFloat,
        cellHeight: CGFloat,
        iconSide: CGFloat,
        pageWidth: CGFloat,
        columns: Int,
        columnSpacing: CGFloat,
        rowSpacing: CGFloat,
        horizontalInset: CGFloat
    ) -> some View {
        let gridColumns = Array(
            repeating: GridItem(.fixed(cellWidth), spacing: columnSpacing, alignment: .top),
            count: columns
        )

        // Center the grid horizontally on the page: spacers on either
        // side of a `.fixedSize`-clamped LazyVGrid eat the leftover width
        // equally. Vertical alignment stays at the top via the outer
        // `.frame(maxHeight: .infinity, alignment: .top)`.
        return HStack(alignment: .top, spacing: 0) {
            Spacer(minLength: horizontalInset)

            LazyVGrid(columns: gridColumns, alignment: .leading, spacing: rowSpacing) {
                ForEach(pageEntries) { entry in
                    entryCell(
                        for: entry,
                        cellSize: CGSize(width: cellWidth, height: cellHeight),
                        iconSide: iconSide
                    )
                    .frame(width: cellWidth, height: cellHeight)
                    .id(entry.id)
                }
            }
            .fixedSize(horizontal: true, vertical: false)

            Spacer(minLength: horizontalInset)
        }
        .frame(width: pageWidth, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
        // Sits behind the grid so button taps on icons consume their own
        // gesture first; only taps on truly empty page area fall through
        // and dismiss. Necessary because the ScrollView covers the page
        // region, so the outer tint's dismiss gesture can't reach here.
        .background(
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    overlay.dismiss()
                }
        )
    }

    /// Vertical "Apps view"-style rendering: a single continuous
    /// `LazyVGrid` of every `LaunchpadEntry`, scrolling freely.
    ///
    /// `topInset` / `bottomInset` are applied as `.contentMargins`
    /// rather than outer paddings so the scroll viewport occupies
    /// the full chrome area, content can scroll behind the search
    /// bar and dock chrome, and `.scrollClipDisabled()` lets cells
    /// render past the viewport edges without getting clipped (e.g.
    /// during drag previews).
    @ViewBuilder
    private func verticalScrollView(
        cellWidth: CGFloat,
        cellHeight: CGFloat,
        iconSide: CGFloat,
        columns: Int,
        columnSpacing: CGFloat,
        rowSpacing: CGFloat,
        horizontalInset: CGFloat,
        topInset: CGFloat,
        bottomInset: CGFloat
    ) -> some View {
        let gridColumns = Array(
            repeating: GridItem(.fixed(cellWidth), spacing: columnSpacing, alignment: .top),
            count: columns
        )

        ScrollViewReader { scrollProxy in
            ScrollView(.vertical, showsIndicators: false) {
                HStack(alignment: .top, spacing: 0) {
                    Spacer(minLength: horizontalInset)

                    LazyVGrid(columns: gridColumns, alignment: .leading, spacing: rowSpacing) {
                        ForEach(displayedEntries) { entry in
                            entryCell(
                                for: entry,
                                cellSize: CGSize(width: cellWidth, height: cellHeight),
                                iconSide: iconSide
                            )
                            .frame(width: cellWidth, height: cellHeight)
                            .id(entry.id)
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)

                    Spacer(minLength: horizontalInset)
                }
                .frame(maxWidth: .infinity, alignment: .top)
                .background(
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { overlay.dismiss() }
                )
            }
            .scrollPosition(id: $visibleEntryID, anchor: .top)
            .scrollClipDisabled()
            .contentMargins(.top, topInset, for: .scrollContent)
            .contentMargins(.bottom, bottomInset, for: .scrollContent)
            .onChange(of: selectedEntryID) { selection in
                guard let selection else { return }
                withAnimation(.easeInOut(duration: 0.18)) {
                    scrollProxy.scrollTo(selection, anchor: .center)
                }
            }
            .onChange(of: filteredEntries.map(\.id)) { _ in
                synchronizeSelection()
            }
        }
    }

    /// Pick a color scheme based on what the user actually sees behind the
    /// labels — the wallpaper luminance attenuated by the dark tint that
    /// transparency controls. Threshold at 0.55 to bias toward dark mode
    /// (white labels) since that's the usual launchpad look. The hard flip
    /// is fine: transparency is dragged manually, not animated, so we don't
    /// care about hysteresis.
    private var preferredColorScheme: ColorScheme {
        let tintFactor = Double(preferences.launchpadOverlayTransparency)
        let effective = overlay.wallpaperLuminance * tintFactor
        return effective > 0.55 ? .light : .dark
    }

    private func paginate(_ entries: [LaunchpadEntry], pageSize: Int) -> [[LaunchpadEntry]] {
        guard !entries.isEmpty, pageSize > 0 else { return [[]] }
        return stride(from: 0, to: entries.count, by: pageSize).map { offset in
            Array(entries[offset..<min(offset + pageSize, entries.count)])
        }
    }

    private func pageIndex(for entryID: String, in pages: [[LaunchpadEntry]]) -> Int? {
        pages.firstIndex { page in page.contains { $0.id == entryID } }
    }

    /// Resolve the currently visible page from the scroll-position binding.
    /// `visiblePageID` is the `"page-N"` id assigned to each page above; nil
    /// before the user has scrolled (treated as page 0).
    private func currentPageIndex(in pages: [[LaunchpadEntry]]) -> Int {
        guard let visiblePageID,
              let parsed = Int(visiblePageID.dropFirst("page-".count)) else { return 0 }
        return min(max(parsed, 0), max(pages.count - 1, 0))
    }

    @ViewBuilder
    private func pageIndicator(
        pageCount: Int,
        currentIndex: Int,
        onSelect: @escaping (Int) -> Void
    ) -> some View {
        if pageCount > 1 {
            HStack(spacing: 10) {
                ForEach(0..<pageCount, id: \.self) { index in
                    // Visual dot stays 7pt but the click target is 22pt
                    // (via contentShape) so it's reachable with a mouse.
                    Circle()
                        .fill(.primary.opacity(index == currentIndex ? 0.85 : 0.3))
                        .frame(width: 7, height: 7)
                        .padding(8)
                        .contentShape(Circle())
                        .onTapGesture { onSelect(index) }
                        .animation(.easeInOut(duration: 0.18), value: currentIndex)
                }
            }
        }
    }

    @ViewBuilder
    private func pageNavigationChevrons(pageCount: Int, currentIndex: Int) -> some View {
        if pageCount > 1 {
            HStack {
                pageChevronButton(
                    direction: .previous,
                    isEnabled: currentIndex > 0
                ) {
                    scrollToPage(index: currentIndex - 1, pageCount: pageCount)
                }
                Spacer()
                pageChevronButton(
                    direction: .next,
                    isEnabled: currentIndex < pageCount - 1
                ) {
                    scrollToPage(index: currentIndex + 1, pageCount: pageCount)
                }
            }
            .padding(.horizontal, 24)
            .allowsHitTesting(true)
        }
    }

    /// Drives paging via the `scrollPosition` binding rather than via
    /// `ScrollViewReader.scrollTo` — the latter doesn't update the
    /// binding, so `currentPageIndex` would stay stale and the next
    /// chevron click would re-target the same page. Wrapped in
    /// `withAnimation` so the transition is smooth despite the
    /// `.scrollTargetBehavior(.paging)` snap.
    private func scrollToPage(index: Int, pageCount: Int) {
        let clamped = max(0, min(index, pageCount - 1))
        withAnimation(.easeInOut(duration: 0.22)) {
            visiblePageID = "page-\(clamped)"
        }
    }

    private enum LaunchpadPageChevronDirection {
        case previous, next

        var systemImage: String {
            switch self {
            case .previous: "chevron.left"
            case .next: "chevron.right"
            }
        }
    }

    @ViewBuilder
    private func pageChevronButton(
        direction: LaunchpadPageChevronDirection,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: direction.systemImage)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.primary.opacity(isEnabled ? 0.85 : 0.2))
                .frame(width: 44, height: 44)
                .background(.thinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.5)
    }

    @ViewBuilder
    private func entryCell(for entry: LaunchpadEntry, cellSize: CGSize, iconSide: CGFloat) -> some View {
        let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let layoutID = layoutItemID(for: entry)
        let isDragging = dragState?.layoutItemID == layoutID
        let isMergeTarget = dragState?.mergeTargetItemID == layoutID

        Group {
            switch entry {
            case .app(let app):
                Button {
                    launch(app)
                } label: {
                    LaunchpadAppCard(app: app, cellSize: cellSize, iconSide: iconSide)
                }
                .buttonStyle(.plain)
            case .folder(let folder):
                Button {
                    withAnimation(.spring(duration: 0.3, bounce: 0.15)) {
                        expandedFolderID = folderLayoutID(for: folder)
                    }
                } label: {
                    LaunchpadFolderCard(folder: folder, cellSize: cellSize, tileSide: iconSide)
                }
                .buttonStyle(.plain)
            }
        }
        .background {
            LaunchpadSelectionHighlight(isSelected: expandedFolder == nil && selectedEntry?.id == entry.id)
        }
        .accessibilityAddTraits(expandedFolder == nil && selectedEntry?.id == entry.id ? .isSelected : [])
        // Translucent placeholder in the dragged item's slot while
        // the floating copy follows the cursor.
        .opacity(isDragging ? 0.18 : 1)
        // Subtle scale-up on the merge target to signal "drop here to
        // create / join a folder".
        .scaleEffect(isMergeTarget ? 1.08 : 1)
        .animation(.spring(duration: 0.22, bounce: 0.18), value: isMergeTarget)
        // Record the cell's frame so the drag handler can convert
        // cursor coords into an insertion index and detect which
        // cell the cursor is over.
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: LaunchpadCellFramePreference.self,
                    value: [layoutID: proxy.frame(in: .named(Self.launchpadGridCoordinateSpace))]
                )
            }
        )
        // `highPriorityGesture` instead of `simultaneousGesture`: when
        // the drag fires (finger moved more than `minimumDistance`),
        // it consumes the event and the Button's tap action does
        // *not* run, so dropping doesn't double as launching the app
        // or opening the folder. A pure tap with no movement leaves
        // the gesture inactive, so the Button still handles the
        // click → launch/open path.
        .highPriorityGesture(
            DragGesture(
                minimumDistance: 6,
                coordinateSpace: .named(Self.launchpadGridCoordinateSpace)
            )
            .onChanged { value in
                guard !isSearching else { return }
                handleDragChange(layoutID: layoutID, value: value)
            }
            .onEnded { value in
                guard !isSearching else { return }
                handleDragEnd(layoutID: layoutID, value: value)
            }
        )
        .contextMenu {
            switch entry {
            case .app(let app):
                appContextMenu(for: app)
            case .folder(let folder):
                folderContextMenu(for: folder)
            }
        }
    }

    /// Right-click actions also work for folder members found by search.
    @ViewBuilder
    private func appContextMenu(for app: AppTile) -> some View {
        let isPinned = TileStore.shared.isPinned(bundleIdentifier: app.bundleIdentifier)
        Button(isPinned ? "Remove from Docky" : "Add to Docky") {
            _ = TileStore.shared.setPinnedApp(
                bundleIdentifier: app.bundleIdentifier,
                pinned: !isPinned
            )
        }
        if LaunchpadLayoutService.shared.layout.items.contains(where: {
            if case .folder(let folder) = $0 { return folder.bundleIDs.contains(app.bundleIdentifier) }
            return false
        }) {
            Button("Move to Launchpad") {
                LaunchpadLayoutService.shared.removeFromFolder(bundleID: app.bundleIdentifier)
            }
        }
    }

    private func layoutItemID(for entry: LaunchpadEntry) -> String {
        switch entry {
        case .app(let app): return "app:\(app.bundleIdentifier)"
        case .folder(let folder): return "folder:\(folderLayoutID(for: folder))"
        }
    }

    /// Strips the `virtual:` prefix injected by `resolveEntries` so we
    /// get back the raw folder UUID stored in the layout.
    private func folderLayoutID(for folder: AppFolderTile) -> String {
        if folder.identifier.hasPrefix("virtual:") {
            return String(folder.identifier.dropFirst("virtual:".count))
        }
        return folder.identifier
    }

    @ViewBuilder
    private func floatingDragPreview(for entry: LaunchpadEntry, cellSize: CGSize, iconSide: CGFloat) -> some View {
        switch entry {
        case .app(let app):
            LaunchpadAppCard(app: app, cellSize: cellSize, iconSide: iconSide)
        case .folder(let folder):
            LaunchpadFolderCard(folder: folder, cellSize: cellSize, tileSide: iconSide)
        }
    }

    // MARK: - Live drag handling

    /// Entries to render in the grid right now, with the dragged
    /// item moved into its preview target slot so siblings shift to
    /// make way during the drag.
    private var displayedEntries: [LaunchpadEntry] {
        guard let dragState else { return filteredEntries }
        var entries = filteredEntries
        guard let currentIndex = entries.firstIndex(where: { layoutItemID(for: $0) == dragState.layoutItemID }) else {
            return entries
        }
        let item = entries.remove(at: currentIndex)
        // After removing the dragged item, adjust the insertion index
        // so a "move past myself to the right" doesn't double-skip.
        let target = max(0, min(dragState.targetIndex, entries.count))
        let adjusted = currentIndex < target ? target - 1 : target
        let clamped = max(0, min(adjusted, entries.count))
        entries.insert(item, at: clamped)
        return entries
    }

    private func beginFolderExtraction(app: AppTile, folderID: String, at location: CGPoint) {
        guard folderExtractionDrag == nil else { return }
        folderExtractionDrag = FolderExtractionDragState(
            app: app,
            sourceFolderID: folderID,
            location: location,
            targetIndex: 0,
            frameSnapshot: cellFrames
        )
        dismissExpandedFolder()
    }

    private func handleFolderExtraction(at location: CGPoint, isEnded: Bool, bounds: CGRect) -> Bool {
        guard var extraction = folderExtractionDrag else { return false }
        extraction.location = location
        extraction.targetIndex = resolveDropTarget(
            at: location,
            draggedLayoutID: "app:\(extraction.app.bundleIdentifier)",
            currentInsertion: extraction.targetIndex,
            frames: extraction.frameSnapshot
        ).insertionIndex
        guard isEnded else {
            folderExtractionDrag = extraction
            return true
        }
        folderExtractionDrag = nil
        let layout = LaunchpadLayoutService.shared
        guard bounds.contains(location),
              layout.folder(withID: extraction.sourceFolderID)?.bundleIDs.contains(extraction.app.bundleIdentifier) == true else {
            return true
        }
        let entries = filteredEntries
        if !entries.isEmpty {
            let anchor = entries[min(max(0, extraction.targetIndex), entries.count - 1)]
            layout.moveItem(
                id: "app:\(extraction.app.bundleIdentifier)",
                relativeTo: layoutItemID(for: anchor),
                position: extraction.targetIndex < entries.count ? .before : .after
            )
        } else {
            layout.removeFromFolder(bundleID: extraction.app.bundleIdentifier)
        }
        selectedEntryID = "app:\(extraction.app.bundleIdentifier)"
        isSearchFocused = true
        return true
    }

    private func handleDragChange(layoutID: String, value: DragGesture.Value) {
        // First call of the drag — capture the origin.
        if dragState == nil {
            guard let originIndex = filteredEntries.firstIndex(where: { layoutItemID(for: $0) == layoutID }) else { return }
            dragState = LaunchpadDragState(
                layoutItemID: layoutID,
                originIndex: originIndex,
                targetIndex: originIndex,
                location: value.location,
                mergeTargetItemID: nil,
                frameSnapshot: cellFrames
            )
        }

        guard var state = dragState else { return }
        state.location = value.location
        let resolution = resolveDropTarget(at: value.location, draggedLayoutID: layoutID, currentInsertion: state.targetIndex, frames: state.frameSnapshot)
        let hoveredID = resolution.directHitID

        if let merge = state.mergeTargetItemID, merge == hoveredID {
            // Dwell already promoted this tile to a merge target and the
            // cursor is still on it — keep the grid frozen and the
            // target highlighted, no reflow.
        } else {
            // Reorder tracks the cursor live: the dragged item slides to
            // the midpoint-derived index every move. Folder-merge is no
            // longer position-gated; it arms a dwell timer on whatever
            // tile the cursor is directly over and fires only if the
            // cursor rests there.
            state.mergeTargetItemID = nil
            state.targetIndex = resolution.insertionIndex
            armMergeDwell(forHovered: hoveredID, layoutID: layoutID)
        }

        withAnimation(.spring(duration: 0.32, bounce: 0.18)) {
            dragState = state
        }
    }

    /// (Re)arms the folder-merge dwell timer. Passing the same hovered
    /// tile preserves the running timer; a different tile (or a gap)
    /// cancels it and starts fresh. The timer promotes the tile to a
    /// merge target only if the cursor is still resting on it when it
    /// fires.
    private func armMergeDwell(forHovered hoveredID: String?, layoutID: String) {
        guard let hoveredID, hoveredID != layoutID else {
            cancelMergeDwell()
            return
        }
        guard hoveredID != pendingMergeHoverID else { return }
        pendingMergeHoverID = hoveredID
        mergeDwellTask?.cancel()
        mergeDwellTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(mergeDwellDuration))
            guard !Task.isCancelled,
                  pendingMergeHoverID == hoveredID,
                  var state = dragState,
                  state.layoutItemID == layoutID else { return }
            state.mergeTargetItemID = hoveredID
            withAnimation(.spring(duration: 0.22, bounce: 0.18)) {
                dragState = state
            }
        }
    }

    private func cancelMergeDwell() {
        pendingMergeHoverID = nil
        mergeDwellTask?.cancel()
        mergeDwellTask = nil
    }

    private func handleDragEnd(layoutID: String, value: DragGesture.Value) {
        cancelMergeDwell()
        defer {
            withAnimation(.spring(duration: 0.28, bounce: 0.2)) {
                dragState = nil
            }
        }
        guard let state = dragState, state.layoutItemID == layoutID else { return }

        let layoutService = LaunchpadLayoutService.shared

        // Merge path wins when active.
        if let mergeID = state.mergeTargetItemID {
            performMerge(draggedLayoutID: layoutID, targetLayoutID: mergeID)
            return
        }

        // Reorder path: place dragged at the previewed target index.
        if state.targetIndex != state.originIndex {
            layoutService.moveItem(id: layoutID, toIndex: state.targetIndex)
        }
    }

    private struct DropResolution {
        let insertionIndex: Int
        /// Tile the cursor is *directly inside* (excluding the dragged
        /// one), or nil when the cursor is in a gap / only near a tile.
        /// Feeds the merge-dwell timer; reordering uses `insertionIndex`
        /// regardless.
        let directHitID: String?
    }

    /// Maps a cursor location to an insertion index plus the tile the
    /// cursor is directly over (if any). Reorder consumes the index on
    /// every move; the directly-hit tile only matters as the dwell
    /// candidate for a folder merge.
    private func resolveDropTarget(at location: CGPoint, draggedLayoutID: String, currentInsertion: Int, frames: [String: CGRect]) -> DropResolution {
        let entries = filteredEntries
        guard !entries.isEmpty else { return DropResolution(insertionIndex: 0, directHitID: nil) }

        // Find which cell the cursor is over (excluding the dragged
        // cell so it doesn't keep flagging itself as a merge candidate).
        // `frames` is the drag-start snapshot, not the live reflowing grid.
        var directHit: (entryIndex: Int, frame: CGRect, id: String)?
        var nearestHit: (entryIndex: Int, frame: CGRect, id: String, distance: CGFloat)?

        for (entryIndex, entry) in entries.enumerated() {
            let id = layoutItemID(for: entry)
            guard id != draggedLayoutID, let frame = frames[id] else { continue }

            if frame.contains(location) {
                directHit = (entryIndex, frame, id)
                break
            }

            let dx = location.x - frame.midX
            let dy = location.y - frame.midY
            let distance = sqrt(dx * dx + dy * dy)
            if nearestHit == nil || distance < nearestHit!.distance {
                nearestHit = (entryIndex, frame, id, distance)
            }
        }

        let hit = directHit ?? nearestHit.map { (entryIndex: $0.entryIndex, frame: $0.frame, id: $0.id) }
        guard let hit else { return DropResolution(insertionIndex: entries.count, directHitID: nil) }

        // Insertion index: before this cell if cursor left of midX,
        // after otherwise, with a hysteresis deadband around the midpoint
        // so a near-stationary cursor doesn't flip sides every frame.
        // `directHitID` is only populated on a real containment hit so the
        // dwell timer never arms on a tile the cursor is merely near.
        let margin = hit.frame.width * Self.reorderHysteresisFraction
        let insertion: Int
        if location.x < hit.frame.midX - margin {
            insertion = hit.entryIndex
        } else if location.x > hit.frame.midX + margin {
            insertion = hit.entryIndex + 1
        } else if currentInsertion == hit.entryIndex || currentInsertion == hit.entryIndex + 1 {
            // Inside the deadband: hold whichever side is already committed.
            insertion = currentInsertion
        } else {
            insertion = location.x < hit.frame.midX ? hit.entryIndex : hit.entryIndex + 1
        }
        return DropResolution(insertionIndex: insertion, directHitID: directHit?.id)
    }

    private func performMerge(draggedLayoutID: String, targetLayoutID: String) {
        let layoutService = LaunchpadLayoutService.shared
        guard let draggedEntry = filteredEntries.first(where: { layoutItemID(for: $0) == draggedLayoutID }),
              case .app(let draggedApp) = draggedEntry else {
            return // Folders aren't merge sources.
        }
        guard let targetEntry = filteredEntries.first(where: { layoutItemID(for: $0) == targetLayoutID }) else { return }

        switch targetEntry {
        case .app(let targetApp):
            guard draggedApp.bundleIdentifier != targetApp.bundleIdentifier else { return }
            createFolder(merging: draggedApp.bundleIdentifier, withTarget: targetApp)
        case .folder(let targetFolder):
            layoutService.addApp(
                bundleID: draggedApp.bundleIdentifier,
                toFolderWithID: folderLayoutID(for: targetFolder)
            )
        }
    }

    private func createFolder(merging draggedBundleID: String, withTarget targetApp: AppTile) {
        let layoutService = LaunchpadLayoutService.shared
        let seedName = appFolderSeedName(for: appsForBundleIDs([targetApp.bundleIdentifier, draggedBundleID]))
        guard let folderID = layoutService.createFolder(
            merging: draggedBundleID,
            intoSlotOf: targetApp.bundleIdentifier,
            name: seedName
        ) else { return }
        // Hand off to AI naming on macOS 26+; fall back to seed name
        // (which the layout already holds).
        suggestFolderName(folderID: folderID, bundleIDs: [targetApp.bundleIdentifier, draggedBundleID])
    }

    private func appsForBundleIDs(_ bundleIDs: [String]) -> [AppTile] {
        var byID: [String: AppTile] = [:]
        for entry in overlay.entries {
            switch entry {
            case .app(let app): byID[app.bundleIdentifier] = app
            case .folder(let folder):
                for app in folder.apps { byID[app.bundleIdentifier] = app }
            }
        }
        return bundleIDs.compactMap { byID[$0] }
    }

    private func suggestFolderName(folderID: String, bundleIDs: [String]) {
        let apps = appsForBundleIDs(bundleIDs)
        guard apps.count >= 2 else { return }

        if #available(macOS 26.0, *) {
            Task { @MainActor in
                guard let suggestion = await AppFolderNamingService.shared.suggestInitialName(for: apps),
                      !suggestion.isEmpty else { return }
                LaunchpadLayoutService.shared.renameFolder(id: folderID, to: suggestion)
            }
        }
    }

    @ViewBuilder
    private func folderContextMenu(for folder: AppFolderTile) -> some View {
        let folderID = folderLayoutID(for: folder)
        Button("Rename…") {
            renamingFolderID = folderID
            renamingFolderDraft = folder.displayName
            isRenameFocused = true
        }
        Menu("Move App to Launchpad") {
            ForEach(folder.apps, id: \.bundleIdentifier) { app in
                Button(app.displayName) {
                    LaunchpadLayoutService.shared.removeFromFolder(bundleID: app.bundleIdentifier)
                }
            }
        }
        Button("Ungroup", role: .destructive) {
            LaunchpadLayoutService.shared.ungroupFolder(id: folderID)
        }
    }

    @ViewBuilder
    private func folderRenameOverlay(folderID: String) -> some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { dismissRename(save: false) }

            VStack(alignment: .leading, spacing: 12) {
                Text("Rename Folder")
                    .font(.title3.weight(.semibold))
                TextField("Name", text: $renamingFolderDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 17))
                    .focused($isRenameFocused)
                    .onSubmit { dismissRename(save: true) }
                HStack {
                    Spacer()
                    Button("Cancel") { dismissRename(save: false) }
                        .keyboardShortcut(.cancelAction)
                    Button("Save") { dismissRename(save: true) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(renamingFolderDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 340)
            .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.primary.opacity(0.08))
            }
        }
    }

    private func dismissRename(save: Bool) {
        if save, let renamingFolderID {
            LaunchpadLayoutService.shared.renameFolder(id: renamingFolderID, to: renamingFolderDraft)
        }
        renamingFolderID = nil
        renamingFolderDraft = ""
        isRenameFocused = false
        isSearchFocused = true
    }

    private func dismissExpandedFolder() {
        // Drop rename state alongside the folder so the next expand
        // starts in display mode with no stale draft.
        isRenamingExpandedFolder = false
        expandedFolderRenameDraft = ""
        withAnimation(.easeInOut(duration: 0.22)) {
            expandedFolderID = nil
        }
    }

    private func commitExpandedFolderRename() {
        guard isRenamingExpandedFolder, let expandedFolderID else {
            isRenamingExpandedFolder = false
            return
        }
        let trimmed = expandedFolderRenameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            LaunchpadLayoutService.shared.renameFolder(id: expandedFolderID, to: trimmed)
        }
        isRenamingExpandedFolder = false
        expandedFolderRenameDraft = ""
    }

    private func cancelExpandedFolderRename() {
        isRenamingExpandedFolder = false
        expandedFolderRenameDraft = ""
    }

    /// Derives the currently-expanded folder from the live entries so
    /// drag/drop mutations (pop out, add) reflect in the expanded view
    /// without a stale snapshot. The folder auto-dismisses when its
    /// member count drops below two (the layout collapses singletons
    /// back to plain apps).
    private var expandedFolder: AppFolderTile? {
        guard let expandedFolderID else { return nil }
        for entry in overlay.entries {
            if case .folder(let folder) = entry,
               folderLayoutID(for: folder) == expandedFolderID {
                return folder
            }
        }
        return nil
    }

    private var filteredEntries: [LaunchpadEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        // No query: honor the user's chosen sort. While searching we
        // keep relevance ordering instead, since that's what the user
        // is reaching for.
        guard !query.isEmpty else { return sortedEntries(overlay.entries) }

        return overlay.entries
            .flatMap { entry -> [LaunchpadEntry] in
                switch entry {
                case .app:
                    return [entry]
                case .folder(let folder):
                    return [entry] + folder.apps.map { .app($0) }
                }
            }
            .compactMap { entry -> (entry: LaunchpadEntry, score: Int)? in
                let score = matchScore(for: entry, query: query)
                guard score != Int.max else { return nil }
                return (entry, score)
            }
            .sorted { lhs, rhs in
                if lhs.score != rhs.score {
                    return lhs.score < rhs.score
                }

                return lhs.entry.displayName.localizedCaseInsensitiveCompare(rhs.entry.displayName) == .orderedAscending
            }
            .map(\.entry)
    }

    /// Applies the user's `launchpadSortMode` to the resolved entries.
    /// `.manual` is a passthrough (preserves the drag-arranged layout);
    /// date sorts order newest-first and fall back to name as a stable
    /// tiebreaker.
    private func sortedEntries(_ entries: [LaunchpadEntry]) -> [LaunchpadEntry] {
        switch preferences.launchpadSortMode {
        case .manual:
            return entries
        case .name:
            return entries.sorted {
                $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
            }
        case .dateCreated:
            return entries.sorted { compareByDate($0, $1, \.created) }
        case .dateModified:
            return entries.sorted { compareByDate($0, $1, \.modified) }
        }
    }

    private func compareByDate(
        _ lhs: LaunchpadEntry,
        _ rhs: LaunchpadEntry,
        _ keyPath: KeyPath<LaunchpadAppDates, Date>
    ) -> Bool {
        let lhsDate = representativeDate(for: lhs, keyPath)
        let rhsDate = representativeDate(for: rhs, keyPath)
        if lhsDate != rhsDate {
            return lhsDate > rhsDate
        }
        return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
    }

    /// Date used to sort an entry. Apps read their own bundle date;
    /// folders use their most-recent member so a folder containing a
    /// freshly-installed app sorts up alongside it.
    private func representativeDate(
        for entry: LaunchpadEntry,
        _ keyPath: KeyPath<LaunchpadAppDates, Date>
    ) -> Date {
        switch entry {
        case .app(let app):
            return overlay.appDatesByBundleID[app.bundleIdentifier]?[keyPath: keyPath] ?? .distantPast
        case .folder(let folder):
            return folder.apps
                .compactMap { overlay.appDatesByBundleID[$0.bundleIdentifier]?[keyPath: keyPath] }
                .max() ?? .distantPast
        }
    }

    private func matchScore(for entry: LaunchpadEntry, query: String) -> Int {
        let loweredQuery = query.lowercased()
        let displayName = entry.displayName.lowercased()
        let bundleIdentifier = entry.matchableBundleIdentifier.lowercased()

        if displayName == loweredQuery {
            return 0
        }

        if displayName.hasPrefix(loweredQuery) {
            return 1
        }

        if let range = displayName.range(of: loweredQuery) {
            return 10 + displayName.distance(from: displayName.startIndex, to: range.lowerBound)
        }

        if !bundleIdentifier.isEmpty {
            if bundleIdentifier == loweredQuery {
                return 100
            }

            if bundleIdentifier.hasPrefix(loweredQuery) {
                return 101
            }

            if let range = bundleIdentifier.range(of: loweredQuery) {
                return 110 + bundleIdentifier.distance(from: bundleIdentifier.startIndex, to: range.lowerBound)
            }
        }

        return Int.max
    }

    private var searchField: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.primary.opacity(0.7))

            LaunchpadSearchField(text: $searchText, isFocused: $isSearchFocused)
                .frame(maxWidth: .infinity)

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                    isSearchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.primary.opacity(0.45), .primary.opacity(0.2))
                }
                .buttonStyle(.plain)
            }

            Menu {
                Picker("Sort", selection: $preferences.launchpadSortMode) {
                    ForEach(LaunchpadSortMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.inline)

                Picker("Navigation", selection: $preferences.launchpadLayoutAxis) {
                    ForEach(LaunchpadLayoutAxis.allCases) { axis in
                        Text(axis.title).tag(axis)
                    }
                }
                .pickerStyle(.inline)

                Section {
                    Button("Launchpad Settings…") {
                        LaunchpadInspectorService.shared.toggle()
                    }
                }
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.7))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Launchpad Options")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .dockyGlass(in: Capsule())
    }

    private func handleKeyDown(_ event: NSEvent, columnCount: Int, rowCount: Int) -> Bool {
        // The overlay's hosting view stays alive for the app's lifetime, so this
        // local monitor keeps firing while the overlay is hidden. Without the
        // guard, Enter while Docky is frontmost for any other reason (NSAlert,
        // settings, permissions, Cmd-Tab back) launches the first launchpad app.
        guard overlay.isPresented, event.type == .keyDown else { return false }
        if folderExtractionDrag != nil {
            if event.keyCode == 53 { folderExtractionDrag = nil }
            return true
        }

        // Renaming the expanded folder's title intercepts a small set of
        // keys (commit / cancel) and lets everything else fall through to
        // the TextField's field editor.
        if isRenamingExpandedFolder {
            switch event.keyCode {
            case 53:
                cancelExpandedFolderRename()
                return true
            case 36, 76:
                commitExpandedFolderRename()
                return true
            default:
                return false
            }
        }

        // Same deal for the right-click "Rename…" modal: while it's up,
        // only Enter / Esc are ours (commit / cancel); arrows and
        // editing keys belong to the field editor.
        if renamingFolderID != nil {
            switch event.keyCode {
            case 53:
                dismissRename(save: false)
                return true
            case 36, 76:
                let trimmed = renamingFolderDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    dismissRename(save: true)
                }
                return true
            default:
                return false
            }
        }

        // Composition keys belong to the search field's input method.
        if let editor = event.window?.firstResponder as? NSTextView, editor.hasMarkedText() {
            return false
        }

        switch event.keyCode {
        case 53:
            // Esc closes the expanded folder first; only when nothing is
            // expanded does it dismiss the launchpad as a whole.
            if expandedFolder != nil {
                dismissExpandedFolder()
            } else {
                overlay.dismiss()
            }
            return true
        case 36, 76:
            switch selectedEntry {
            case .app(let app):
                launch(app)
            case .folder(let folder):
                withAnimation(.spring(duration: 0.3, bounce: 0.15)) {
                    expandedFolderID = folderLayoutID(for: folder)
                }
            case nil:
                return false
            }
            return true
        case 123:
            moveSelection(delta: -1)
            return true
        case 124:
            moveSelection(delta: 1)
            return true
        case 125:
            moveSelection(delta: columnCount)
            return true
        case 126:
            moveSelection(delta: -columnCount)
            return true
        case 116:
            // Page Up — jump by one screenful of rows. `rowCount` is
            // the on-screen page rows for both modes; in vertical it
            // approximates a "screenful" jump.
            moveSelection(delta: -columnCount * max(1, rowCount))
            return true
        case 121:
            // Page Down — symmetric with Page Up.
            moveSelection(delta: columnCount * max(1, rowCount))
            return true
        case 115:
            // Home — first entry.
            moveSelection(toAbsoluteIndex: 0)
            return true
        case 119:
            // End — last entry.
            moveSelection(toAbsoluteIndex: Int.max)
            return true
        default:
            guard expandedFolder == nil else { return false }
            return LaunchpadSearchField.recoverFocus(for: event)
        }
    }

    private var navigationEntries: [LaunchpadEntry] {
        expandedFolder.map { $0.apps.map { .app($0) } } ?? filteredEntries
    }

    private var selectedEntry: LaunchpadEntry? {
        let selection = expandedFolder == nil ? selectedEntryID : selectedFolderEntryID
        return navigationEntries.first { $0.id == selection } ?? navigationEntries.first
    }

    private func selectEntry(_ entry: LaunchpadEntry?) {
        if expandedFolder != nil {
            selectedFolderEntryID = entry?.id
        } else {
            selectedEntryID = entry?.id
            if overlay.isPresented { isSearchFocused = true }
        }
    }

    private func synchronizeSelection() {
        selectEntry(selectedEntry)
    }

    private func moveSelection(delta: Int) {
        let entries = navigationEntries
        guard !entries.isEmpty else { return }
        let currentIndex = entries.firstIndex { $0.id == selectedEntry?.id } ?? 0
        let newIndex = min(max(currentIndex + delta, 0), entries.count - 1)
        selectEntry(entries[newIndex])
    }

    /// Like `moveSelection(delta:)` but jumps to an absolute index in
    /// the visible list. Clamped to the valid range; pass `0` for
    /// Home and `Int.max` for End.
    private func moveSelection(toAbsoluteIndex index: Int) {
        let entries = navigationEntries
        guard !entries.isEmpty else { return }
        let clamped = min(max(index, 0), entries.count - 1)
        selectEntry(entries[clamped])
    }

    private func launch(_ app: AppTile) {
        overlay.dismiss()
        WorkspaceService.shared.activateOrOpen(bundleIdentifier: app.bundleIdentifier)
    }
}

/// Use the actual AppKit first responder instead of a SwiftUI focus flag
/// that can remain set while this persistent overlay window is hidden.
private struct LaunchpadSearchField: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> LaunchpadSearchTextField {
        let field = LaunchpadSearchTextField()
        field.placeholderString = String(localized: "Search Applications")
        field.isBezeled = false
        field.drawsBackground = false
        field.isEditable = true
        field.isSelectable = true
        field.focusRingType = .none
        field.font = .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .headline).pointSize, weight: .regular)
        field.textColor = .labelColor.withAlphaComponent(0.95)
        field.usesSingleLineMode = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: LaunchpadSearchTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        field.wantsSearchFocus = isFocused
        field.focusIfRequested()
    }

    /// Hand the original event to the field editor once, preserving keyboard
    /// layouts, dead keys, and input methods instead of appending characters.
    static func recoverFocus(for event: NSEvent) -> Bool {
        guard let window = event.window,
              event.modifierFlags.intersection([.command, .control]).isEmpty,
              !event.modifierFlags.contains(.function) || event.keyCode == 51 || event.keyCode == 117,
              let characters = event.characters,
              event.keyCode == 51 || event.keyCode == 117
                || (!characters.isEmpty && characters.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) })
                || (characters.isEmpty && event.modifierFlags.contains(.option)) else { return false }
        if let editor = window.firstResponder as? NSTextView, editor.isFieldEditor { return false }
        func findSearchField(in view: NSView) -> LaunchpadSearchTextField? {
            if let field = view as? LaunchpadSearchTextField { return field }
            return view.subviews.lazy.compactMap { findSearchField(in: $0) }.first
        }
        guard let contentView = window.contentView,
              let field = findSearchField(in: contentView),
              let editor = field.focusSearch() else { return false }
        editor.interpretKeyEvents([event])
        return true
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: LaunchpadSearchField
        init(parent: LaunchpadSearchField) { self.parent = parent }
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField, parent.text != field.stringValue else { return }
            parent.text = field.stringValue
        }
        func controlTextDidBeginEditing(_ notification: Notification) {
            if !parent.isFocused { parent.isFocused = true }
        }
        func controlTextDidEndEditing(_ notification: Notification) {
            if parent.isFocused { parent.isFocused = false }
        }
    }
}

private final class LaunchpadSearchTextField: NSTextField {
    var wantsSearchFocus = false
    private var keyWindowObserver: NSObjectProtocol?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let keyWindowObserver { NotificationCenter.default.removeObserver(keyWindowObserver) }
        keyWindowObserver = nil
        guard let window else { return }
        window.initialFirstResponder = self
        keyWindowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.focusIfRequested() }
        }
        focusIfRequested()
    }

    func focusIfRequested() {
        guard wantsSearchFocus, currentEditor() == nil else { return }
        _ = focusSearch()
    }

    func focusSearch() -> NSTextView? {
        guard let window, window.isVisible, window.isKeyWindow,
              window.makeFirstResponder(self), let editor = currentEditor() as? NSTextView else { return nil }
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        return editor
    }

    deinit {
        if let keyWindowObserver { NotificationCenter.default.removeObserver(keyWindowObserver) }
    }
}

private struct LaunchpadSelectionHighlight: View {
    let isSelected: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(Color.accentColor.opacity(isSelected ? 0.2 : 0))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.accentColor, lineWidth: isSelected ? 3 : 0)
            }
            // Extend the outline below the label without changing grid spacing.
            .padding(.bottom, -8)
            .allowsHitTesting(false)
    }
}

private struct LaunchpadAppCard: View {
    let app: AppTile
    let cellSize: CGSize
    /// Rendered icon edge. Decoupled from `cellSize.width` so square cells
    /// can be larger than the icon (extra width becomes horizontal padding
    /// around the icon).
    let iconSide: CGFloat
    @Bindable private var preferences = DockyPreferences.shared

    var body: some View {
        VStack(spacing: cellSpacing) {
            AsyncAppIcon(
                bundleIdentifier: app.bundleIdentifier,
                overrideURL: preferences.effectiveAppIconOverrideURL(forBundleIdentifier: app.bundleIdentifier),
                side: iconSide,
                padding: overridePadding
            )

            Text(app.displayName)
                .font(.body)
                .foregroundStyle(.primary.opacity(0.95))
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity)
        }
        .frame(width: cellSize.width, height: cellSize.height, alignment: .top)
        .contentShape(Rectangle())
    }

    private var cellSpacing: CGFloat {
        cellSize.height * 0.04
    }

    /// Optional per-icon padding applied around override icons (only when
    /// the user has set a custom icon for this app).
    private var overridePadding: CGFloat {
        guard preferences.effectiveAppIconOverrideURL(forBundleIdentifier: app.bundleIdentifier) != nil else {
            return 0
        }
        return preferences.appIconOverridePadding(forBundleIdentifier: app.bundleIdentifier) * iconSide
    }
}

/// Renders an app icon without blocking the main thread on the first
/// LaunchServices hit. Cached icons render synchronously (a normal
/// `Image(nsImage:)`); cold icons show a neutral placeholder while a
/// detached task warms the cache, then swap in with a short fade.
private struct AsyncAppIcon: View {
    let bundleIdentifier: String
    let overrideURL: URL?
    let side: CGFloat
    let padding: CGFloat

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: side, height: side)
                    .padding(padding)
            } else {
                RoundedRectangle(cornerRadius: side * 0.22, style: .continuous)
                    .fill(.primary.opacity(0.06))
                    .frame(width: side, height: side)
                    .padding(padding)
            }
        }
        .task(id: cacheKey) {
            await loadIcon()
        }
        .animation(.easeOut(duration: 0.12), value: image)
    }

    private var cacheKey: String {
        "\(bundleIdentifier)|\(overrideURL?.path ?? "")"
    }

    private func loadIcon() async {
        if let overrideURL,
           let overrideImage = IconCacheService.shared.image(forImageFileURL: overrideURL) {
            image = overrideImage
            return
        }
        if let cached = IconCacheService.shared.cachedIcon(forBundleIdentifier: bundleIdentifier) {
            image = cached
            return
        }
        let loaded = await IconCacheService.shared.loadIconAsync(forBundleIdentifier: bundleIdentifier)
        image = loaded
    }
}

/// Launchpad folder preview. Visually matches the dock folder tile (glass
/// container, white-10% rounded-rect border, dock-tile corner radius), but
/// shows up to a 3×3 grid of member icons rather than the dock's 2×2 — the
/// launchpad has more room and we want the preview to read more like the
/// folder's full contents.
private struct LaunchpadFolderCard: View {
    let folder: AppFolderTile
    let cellSize: CGSize
    /// Matches `LaunchpadAppCard.iconSide` so folder tiles render the same
    /// drawn size as app tiles in the launchpad grid, regardless of how
    /// much horizontal padding the square cell adds.
    let tileSide: CGFloat
    @Bindable private var preferences = DockyPreferences.shared

    private static let gridDimension = 3

    var body: some View {
        VStack(spacing: cellSpacing) {
            folderGrid
                .frame(width: tileSide, height: tileSide)

            Text(folder.displayName)
                .font(.body)
                .foregroundStyle(.primary.opacity(0.95))
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity)
        }
        .frame(width: cellSize.width, height: cellSize.height, alignment: .top)
        .contentShape(Rectangle())
    }

    private var cellSpacing: CGFloat {
        cellSize.height * 0.04
    }

    private var folderGrid: some View {
        // Reuse the dock's tile chrome math so a launchpad folder reads in
        // the same proportions as a dock folder: outer chrome inset is
        // `floor(tileSide * 3 / 32)`, corner radius is `tileSide * 0.225`,
        // and the icons inside the glass container sit at the dock's 12%
        // inner padding with a 6% gap (relative to the inner container).
        let chromeInset = floor(tileSide * 3 / 32)
        let cornerRadius = tileSide * 0.225
        let containerSide = max(0, tileSide - chromeInset * 2)
        let innerPadding = containerSide * 0.12
        let gap = containerSide * 0.06
        let displayedApps = Array(folder.apps.prefix(Self.gridDimension * Self.gridDimension))
        let cellSide = max(
            0,
            (containerSide - innerPadding * 2 - gap * CGFloat(Self.gridDimension - 1)) / CGFloat(Self.gridDimension)
        )
        let columns = Array(
            repeating: GridItem(.fixed(cellSide), spacing: gap, alignment: .top),
            count: Self.gridDimension
        )

        return ZStack {
            Color.clear
                .dockyGlass(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .dockyGlassBorder(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))

            // LazyVGrid fills row-major from top-leading and stops at the
            // last app, so partially filled grids leave the trailing rows
            // empty rather than rendering placeholder dots — matches the
            // macOS Launchpad folder preview look.
            LazyVGrid(columns: columns, alignment: .leading, spacing: gap) {
                ForEach(displayedApps, id: \.bundleIdentifier) { app in
                    AsyncAppIcon(
                        bundleIdentifier: app.bundleIdentifier,
                        overrideURL: preferences.effectiveAppIconOverrideURL(forBundleIdentifier: app.bundleIdentifier),
                        side: cellSide,
                        padding: overrideIconPadding(for: app.bundleIdentifier, side: cellSide)
                    )
                }
            }
            .padding(innerPadding)
            .frame(width: containerSide, height: containerSide, alignment: .topLeading)
        }
        .padding(chromeInset)
        .frame(width: tileSide, height: tileSide)
    }

    private func overrideIconPadding(for bundleIdentifier: String, side: CGFloat) -> CGFloat {
        guard preferences.effectiveAppIconOverrideURL(forBundleIdentifier: bundleIdentifier) != nil else {
            return 0
        }
        return preferences.appIconOverridePadding(forBundleIdentifier: bundleIdentifier) * side
    }

    private func icon(forBundleIdentifier bundleIdentifier: String) -> NSImage {
        if let overrideURL = preferences.effectiveAppIconOverrideURL(forBundleIdentifier: bundleIdentifier),
           let overrideImage = IconCacheService.shared.image(forImageFileURL: overrideURL) {
            return overrideImage
        }
        return IconCacheService.shared.icon(forBundleIdentifier: bundleIdentifier)
    }
}

/// Expanded folder card shown when the user opens a folder on the launchpad.
/// Reuses the launchpad's grid+pagination idea inside a glass card. The
/// outer ZStack catches taps for outside-of-card dismiss, so clicking the
/// blurred backdrop closes the folder without dismissing the launchpad.
/// In-flight reorder state for dragging an app inside the expanded
/// folder. `targetIndex` is the post-removal insertion index, matching
/// the top-level launchpad reorder convention.
private struct FolderReorderDragState: Equatable {
    let bundleIdentifier: String
    let originIndex: Int
    var targetIndex: Int
    var location: CGPoint
    /// Resting cell geometry captured at drag-start, see
    /// `LaunchpadDragState.frameSnapshot`.
    let frameSnapshot: [String: CGRect]
}

private struct ExpandedFolderOverlay: View {
    let folder: AppFolderTile
    /// Layout-level folder ID (the raw UUID without the `virtual:`
    /// prefix). Used to tag drag payloads originating from inside
    /// this folder so the launchpad backdrop can pop them out.
    let folderLayoutID: String
    /// Cell size of the launchpad grid the user expanded from. Used to
    /// derive the same `tileSide * 0.225` corner radius the folder icon
    /// uses, so the rounding is visually continuous through the expand
    /// animation.
    let sourceCellSize: CGSize
    /// Drawn icon edge in the source launchpad grid. The expanded folder
    /// renders its app cards at the same icon size for visual continuity.
    let sourceIconSide: CGFloat
    /// Same column/row count as the underlying launchpad page so the
    /// expanded folder reads as a 1:1 mini-launchpad. Cell size scales
    /// down to fit because the card is only `(1 - 2 * edgePaddingFraction)`
    /// of the screen.
    let columnsPerPage: Int
    let rowsPerPage: Int
    /// Inline title rename state, lifted to the parent so Enter / Esc
    /// can be routed via the launchpad-wide key monitor before SwiftUI
    /// sees them.
    @Binding var isRenaming: Bool
    @Binding var renameDraft: String
    @Binding var selectedEntryID: String?
    let parentCoordinateSpace: String
    let onExtract: (AppTile, CGPoint) -> Void
    let onLaunch: (AppTile) -> Void
    let onDismiss: () -> Void
    /// Invoked when the user commits the rename (Enter or focus loss).
    /// Parent applies the change to `LaunchpadLayoutService` and clears
    /// `isRenaming`.
    let onCommitRename: () -> Void

    @State private var visiblePageID: String?
    @State private var reorderDragState: FolderReorderDragState?
    @State private var cardFrame: CGRect = .zero
    @State private var isExtractingApp = false
    @State private var cellFrames: [String: CGRect] = [:]
    @FocusState private var isRenameFieldFocused: Bool
    /// See `LaunchpadOverlayView.reorderHysteresisFraction`: deadband around
    /// a cell midpoint that stops the dragged app oscillating at a boundary.
    private static let reorderHysteresisFraction: CGFloat = 0.25

    private static let gridCoordinateSpace = "launchpadFolderGrid"
    private let titleSpacing: CGFloat = 20
    private let indicatorAreaHeight: CGFloat = 32
    /// Tight gaps inside the card so icons can grow into the freed space.
    /// Inset/spacing values are roughly a third of the launchpad's outer
    /// grid; cells end up ~25% larger than the launchpad cells at the same
    /// 10% horizontal padding.
    private let cardHorizontalInset: CGFloat = 8
    private let cardVerticalInset: CGFloat = 32
    private let cardColumnSpacing: CGFloat = 8
    private let cardRowSpacing: CGFloat = 8
    /// 10% of the screen on each side so the card has breathing room
    /// without crowding the icons.
    private let horizontalPaddingFraction: CGFloat = 0.10

    private var pageSize: Int { columnsPerPage * rowsPerPage }

    var body: some View {
        GeometryReader { proxy in
            // Cells in the expanded folder are exactly the same size as
            // the launchpad cells behind it, so icons render at the same
            // resolution. The card grows to fit `columnsPerPage` cells
            // horizontally; vertically it hugs the rows actually used.
            let cellSize = sourceCellSize
            let pages = paginate(displayedApps, pageSize: pageSize)
            let maxAppsOnAnyPage = pages.map(\.count).max() ?? 0
            let usedRows = max(1, Int(ceil(Double(maxAppsOnAnyPage) / Double(max(columnsPerPage, 1)))))
            let needsIndicator = pages.count > 1
            let gridContentWidth = CGFloat(columnsPerPage) * cellSize.width
                + CGFloat(max(0, columnsPerPage - 1)) * cardColumnSpacing
            let gridContentHeight = CGFloat(usedRows) * cellSize.height
                + CGFloat(max(0, usedRows - 1)) * cardRowSpacing
            let indicatorReservedHeight: CGFloat = needsIndicator ? indicatorAreaHeight : 0
            let cardWidth = min(
                proxy.size.width,
                gridContentWidth + cardHorizontalInset * 2
            )
            let cardHeight = min(
                proxy.size.height,
                gridContentHeight + indicatorReservedHeight + cardVerticalInset * 2
            )
            let gridHeight = max(0, cardHeight - indicatorReservedHeight - cardVerticalInset * 2)
            // Same formula as `LaunchpadFolderCard.tileSide` → cornerRadius
            // is `tileSide * 0.225`, identical to the folder icon's.
            let folderTileSide = min(min(sourceCellSize.width, sourceCellSize.height) * 0.7, 160)
            let cornerRadius = folderTileSide * 0.225

            ZStack {
                // Full-size ultra-thin material backdrop blurs the
                // launchpad behind the expanded folder so the card has
                // visual breathing room. Doubles as the tap-to-dismiss
                // target — buttons inside the card consume their own
                // taps so launches still go through.
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .contentShape(Rectangle())
                    .onTapGesture { onDismiss() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                VStack(spacing: titleSpacing) {
                    titleView(width: cardWidth)

                    folderCard(
                        width: cardWidth,
                        height: cardHeight,
                        cornerRadius: cornerRadius,
                        cellSize: cellSize,
                        gridHeight: gridHeight,
                        pages: pages
                    )
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .center)
            }
        }
    }

    /// Folder title that flips to an inline `TextField` on double-click.
    /// Enter commits via `onCommitRename`; Esc cancels via the parent
    /// view's key monitor (which flips `isRenaming` back off).
    @ViewBuilder
    private func titleView(width: CGFloat) -> some View {
        if isRenaming {
            TextField("Folder name", text: $renameDraft)
                .font(.largeTitle.weight(.semibold))
                .multilineTextAlignment(.center)
                .textFieldStyle(.plain)
                .focused($isRenameFieldFocused)
                .frame(width: width)
                .onSubmit { onCommitRename() }
                .onAppear {
                    isRenameFieldFocused = true
                }
                .onChange(of: isRenaming) { _, nowRenaming in
                    isRenameFieldFocused = nowRenaming
                }
        } else {
            Text(folder.displayName)
                .font(.largeTitle.weight(.semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .frame(width: width)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    renameDraft = folder.displayName
                    isRenaming = true
                }
        }
    }

    private func folderCard(
        width: CGFloat,
        height: CGFloat,
        cornerRadius: CGFloat,
        cellSize: CGSize,
        gridHeight: CGFloat,
        pages: [[AppTile]]
    ) -> some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(pages.indices, id: \.self) { index in
                        pageGrid(apps: pages[index], cellSize: cellSize, pageWidth: width)
                            .id("folder-page-\(index)")
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $visiblePageID, anchor: .leading)
            .scrollClipDisabled()
            .frame(height: gridHeight)
            .onChange(of: selectedEntryID) { selection in
                guard let index = folder.apps.firstIndex(where: { "app:\($0.bundleIdentifier)" == selection }) else { return }
                withAnimation(.easeInOut(duration: 0.22)) {
                    visiblePageID = "folder-page-\(index / pageSize)"
                }
            }
            .onChange(of: visiblePageID) { _ in
                let index = min(currentPageIndex, pages.count - 1)
                if !pages[index].contains(where: { "app:\($0.bundleIdentifier)" == selectedEntryID }) {
                    selectedEntryID = pages[index].first.map { "app:\($0.bundleIdentifier)" }
                }
            }
            .onChange(of: folder.apps.map(\.bundleIdentifier)) { _, ids in
                if !ids.contains(where: { "app:\($0)" == selectedEntryID }) {
                    selectedEntryID = ids.first.map { "app:\($0)" }
                }
            }
            .background {
                LaunchpadPageScrollMonitor(
                    visiblePageID: $visiblePageID,
                    pagePrefix: "folder-page-",
                    pageCount: pages.count,
                    isEnabled: !isRenaming && reorderDragState == nil
                )
            }

            // Only reserve indicator height when the folder actually
            // paginates; otherwise it eats vertical space and pads the
            // card past its content.
            if pages.count > 1 {
                pageIndicator(pageCount: pages.count)
                    .frame(height: indicatorAreaHeight)
            }
        }
        .padding(.vertical, cardVerticalInset)
        .frame(width: width, height: height)
        .background(Color.primary.opacity(0.2))
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.1), lineWidth: 1)
        }
        .coordinateSpace(name: Self.gridCoordinateSpace)
        .background {
            GeometryReader { proxy in
                Color.clear.onChange(of: proxy.frame(in: .named(parentCoordinateSpace)), initial: true) { _, frame in
                    cardFrame = frame
                }
            }
        }
        .onPreferenceChange(LaunchpadCellFramePreference.self) { frames in
            cellFrames = frames
        }
        // The dragged icon rides above the grid at the cursor while the
        // remaining icons reflow underneath. No placeholder ghost in the
        // origin slot — same as the top-level launchpad reorder.
        .overlay {
            if let state = reorderDragState,
               let app = folder.apps.first(where: { $0.bundleIdentifier == state.bundleIdentifier }) {
                LaunchpadAppCard(app: app, cellSize: cellSize, iconSide: sourceIconSide)
                    .frame(width: cellSize.width, height: cellSize.height)
                    .position(state.location)
                    .allowsHitTesting(false)
            }
        }
    }

    private func pageGrid(apps: [AppTile], cellSize: CGSize, pageWidth: CGFloat) -> some View {
        let gridColumns = Array(
            repeating: GridItem(.fixed(cellSize.width), spacing: cardColumnSpacing, alignment: .top),
            count: columnsPerPage
        )

        // Mirror the launchpad's pageGrid centering: spacers on either side
        // eat leftover width equally so the grid sits centered in the
        // card rather than pinned to the leading edge.
        return HStack(alignment: .top, spacing: 0) {
            Spacer(minLength: cardHorizontalInset)

            LazyVGrid(columns: gridColumns, alignment: .leading, spacing: cardRowSpacing) {
                ForEach(apps, id: \.bundleIdentifier) { app in
                    Button {
                        onLaunch(app)
                    } label: {
                        LaunchpadAppCard(app: app, cellSize: cellSize, iconSide: sourceIconSide)
                            .opacity(reorderDragState?.bundleIdentifier == app.bundleIdentifier ? 0 : 1)
                    }
                    .buttonStyle(.plain)
                    .background {
                        LaunchpadSelectionHighlight(isSelected: selectedEntryID == "app:\(app.bundleIdentifier)")
                    }
                    .accessibilityAddTraits(selectedEntryID == "app:\(app.bundleIdentifier)" ? .isSelected : [])
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: LaunchpadCellFramePreference.self,
                                value: [app.bundleIdentifier: proxy.frame(in: .named(Self.gridCoordinateSpace))]
                            )
                        }
                    )
                    .highPriorityGesture(
                        DragGesture(
                            minimumDistance: 6,
                            coordinateSpace: .named(parentCoordinateSpace)
                        )
                        .onChanged { value in
                            handleFolderReorderChange(bundleIdentifier: app.bundleIdentifier, value: value)
                        }
                        .onEnded { value in
                            handleFolderReorderEnd(bundleIdentifier: app.bundleIdentifier, value: value)
                        }
                    )
                    .contextMenu {
                        let isPinned = TileStore.shared.isPinned(bundleIdentifier: app.bundleIdentifier)
                        Button(isPinned ? "Remove from Docky" : "Add to Docky") {
                            _ = TileStore.shared.setPinnedApp(
                                bundleIdentifier: app.bundleIdentifier,
                                pinned: !isPinned
                            )
                        }
                        Button("Move to Launchpad") {
                            LaunchpadLayoutService.shared.removeFromFolder(bundleID: app.bundleIdentifier)
                        }
                    }
                }
            }
            .fixedSize(horizontal: true, vertical: false)

            Spacer(minLength: cardHorizontalInset)
        }
        .frame(width: pageWidth, alignment: .top)
    }

    private func paginate(_ apps: [AppTile], pageSize: Int) -> [[AppTile]] {
        guard !apps.isEmpty, pageSize > 0 else { return [[]] }
        return stride(from: 0, to: apps.count, by: pageSize).map { offset in
            Array(apps[offset..<min(offset + pageSize, apps.count)])
        }
    }

    /// Folder apps in render order. Passthrough at rest; mid-drag the
    /// dragged app is lifted out and re-inserted at `targetIndex` so the
    /// rest reflow to make room. Mirrors the top-level launchpad reorder.
    private var displayedApps: [AppTile] {
        guard let state = reorderDragState else { return folder.apps }
        var apps = folder.apps
        guard let currentIndex = apps.firstIndex(where: { $0.bundleIdentifier == state.bundleIdentifier }) else {
            return apps
        }
        let item = apps.remove(at: currentIndex)
        let clamped = max(0, min(state.targetIndex, apps.count))
        apps.insert(item, at: clamped)
        return apps
    }

    private func handleFolderReorderChange(bundleIdentifier: String, value: DragGesture.Value) {
        guard !isExtractingApp, !cardFrame.isEmpty else { return }
        if !cardFrame.contains(value.location),
           let app = folder.apps.first(where: { $0.bundleIdentifier == bundleIdentifier }) {
            isExtractingApp = true
            reorderDragState = nil
            onExtract(app, value.location)
            return
        }
        let location = CGPoint(x: value.location.x - cardFrame.minX, y: value.location.y - cardFrame.minY)
        if reorderDragState == nil {
            guard let originIndex = folder.apps.firstIndex(where: { $0.bundleIdentifier == bundleIdentifier }) else { return }
            reorderDragState = FolderReorderDragState(
                bundleIdentifier: bundleIdentifier,
                originIndex: originIndex,
                targetIndex: originIndex,
                location: location,
                frameSnapshot: cellFrames
            )
        }
        guard var state = reorderDragState else { return }
        state.location = location
        state.targetIndex = folderInsertionIndex(at: location, draggedBundleID: bundleIdentifier, currentInsertion: state.targetIndex, frames: state.frameSnapshot)
        withAnimation(.spring(duration: 0.32, bounce: 0.18)) {
            reorderDragState = state
        }
    }

    private func handleFolderReorderEnd(bundleIdentifier: String, value: DragGesture.Value) {
        defer {
            withAnimation(.spring(duration: 0.28, bounce: 0.2)) {
                reorderDragState = nil
            }
        }
        guard let state = reorderDragState, state.bundleIdentifier == bundleIdentifier else { return }
        guard state.targetIndex != state.originIndex else { return }
        LaunchpadLayoutService.shared.moveAppInFolder(
            folderID: folderLayoutID,
            bundleID: bundleIdentifier,
            toIndex: state.targetIndex
        )
    }

    /// Post-removal insertion index for the cursor location, resolved
    /// against the captured cell frames. No merge band — folders can't
    /// nest, so this is pure reorder.
    private func folderInsertionIndex(at location: CGPoint, draggedBundleID: String, currentInsertion: Int, frames: [String: CGRect]) -> Int {
        let apps = folder.apps
        guard !apps.isEmpty else { return 0 }

        var directHit: (index: Int, frame: CGRect)?
        var nearestHit: (index: Int, frame: CGRect, distance: CGFloat)?
        for (index, app) in apps.enumerated() {
            guard app.bundleIdentifier != draggedBundleID,
                  let frame = frames[app.bundleIdentifier] else { continue }
            if frame.contains(location) {
                directHit = (index, frame)
                break
            }
            let dx = location.x - frame.midX
            let dy = location.y - frame.midY
            let distance = (dx * dx + dy * dy).squareRoot()
            if nearestHit == nil || distance < nearestHit!.distance {
                nearestHit = (index, frame, distance)
            }
        }

        let hit = directHit ?? nearestHit.map { (index: $0.index, frame: $0.frame) }
        guard let hit else { return apps.count - 1 }
        // Hysteresis deadband around the midpoint, matching the top-level
        // reorder, so a near-stationary cursor doesn't flip sides as the
        // grid reflows under it.
        let margin = hit.frame.width * Self.reorderHysteresisFraction
        let insertion: Int
        if location.x < hit.frame.midX - margin {
            insertion = hit.index
        } else if location.x > hit.frame.midX + margin {
            insertion = hit.index + 1
        } else if currentInsertion == hit.index || currentInsertion == hit.index + 1 {
            insertion = currentInsertion
        } else {
            insertion = location.x < hit.frame.midX ? hit.index : hit.index + 1
        }
        return max(0, min(insertion, apps.count - 1))
    }

    @ViewBuilder
    private func pageIndicator(pageCount: Int) -> some View {
        if pageCount > 1 {
            HStack(spacing: 8) {
                ForEach(0..<pageCount, id: \.self) { index in
                    Circle()
                        .fill(.primary.opacity(index == currentPageIndex ? 0.85 : 0.3))
                        .frame(width: 6, height: 6)
                        .animation(.easeInOut(duration: 0.18), value: currentPageIndex)
                }
            }
        }
    }

    private var currentPageIndex: Int {
        guard let visiblePageID,
              let parsed = Int(visiblePageID.dropFirst("folder-page-".count)) else { return 0 }
        return max(parsed, 0)
    }
}

/// Discrete mouse wheels only report vertical deltas. Keep precise trackpad
/// gestures on the native horizontal scroll path.
private struct LaunchpadPageScrollMonitor: NSViewRepresentable {
    @Binding var visiblePageID: String?
    let pagePrefix: String
    let pageCount: Int
    let isEnabled: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.start(in: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class Coordinator {
        var parent: LaunchpadPageScrollMonitor
        private var eventMonitor: Any?
        private var lastScrollTimestamp: TimeInterval?

        init(parent: LaunchpadPageScrollMonitor) {
            self.parent = parent
        }

        func start(in view: NSView) {
            guard eventMonitor == nil else { return }
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self, weak view] event in
                guard let self, let view,
                      self.parent.isEnabled, self.parent.pageCount > 1,
                      let window = view.window, window.isVisible, event.window === window,
                      view.bounds.contains(view.convert(event.locationInWindow, from: nil)),
                      !event.hasPreciseScrollingDeltas,
                      abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) else { return event }

                // Consume repeated ticks during the page animation so a single
                // wheel movement doesn't skip several pages.
                if let last = self.lastScrollTimestamp, event.timestamp - last < 0.22 {
                    return nil
                }
                self.lastScrollTimestamp = event.timestamp
                let current = self.parent.visiblePageID
                    .flatMap { Int($0.dropFirst(self.parent.pagePrefix.count)) } ?? 0
                let direction = event.scrollingDeltaY < 0 ? 1 : -1
                let index = max(0, min(current + direction, self.parent.pageCount - 1))
                withAnimation(.easeInOut(duration: 0.22)) {
                    self.parent.visiblePageID = "\(self.parent.pagePrefix)\(index)"
                }
                return nil
            }
        }

        func stop() {
            guard let eventMonitor else { return }
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }
}

private struct LaunchpadOverlayInputMonitor: NSViewRepresentable {
    let keyDownHandler: (NSEvent) -> Bool
    let folderDragHandler: (CGPoint, Bool) -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(keyDownHandler: keyDownHandler, folderDragHandler: folderDragHandler)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.start(in: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.keyDownHandler = keyDownHandler
        context.coordinator.folderDragHandler = folderDragHandler
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class Coordinator {
        var keyDownHandler: (NSEvent) -> Bool
        var folderDragHandler: (CGPoint, Bool) -> Bool
        private var eventMonitor: Any?

        init(keyDownHandler: @escaping (NSEvent) -> Bool, folderDragHandler: @escaping (CGPoint, Bool) -> Bool) {
            self.keyDownHandler = keyDownHandler
            self.folderDragHandler = folderDragHandler
        }

        func start(in view: NSView) {
            guard eventMonitor == nil else { return }
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDragged, .leftMouseUp]) { [weak self, weak view] event in
                guard let self, let view, let window = view.window, window.isVisible, event.window === window else { return event }
                if event.type == .keyDown {
                    return self.keyDownHandler(event) ? nil : event
                }
                let point = view.convert(event.locationInWindow, from: nil)
                let location = CGPoint(x: point.x, y: view.isFlipped ? point.y : view.bounds.height - point.y)
                return self.folderDragHandler(location, event.type == .leftMouseUp) ? nil : event
            }
        }

        func stop() {
            guard let eventMonitor else { return }
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }
}

