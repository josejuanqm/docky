//
//  DockEditorOverlayWindowController.swift
//  Docky
//

import AppKit
import Combine
import SwiftUI

private enum DockEditorGalleryCategory: String, CaseIterable, Identifiable {
    case all
    case widgets
    case utility

    var id: String { rawValue }

    nonisolated var title: String {
        switch self {
        case .all:
            String(localized: "All")
        case .widgets:
            String(localized: "Widgets")
        case .utility:
            String(localized: "Utility")
        }
    }
}

private enum DockEditorPreviewScale: Equatable {
    case card
    case detail

    var tileSize: CGFloat {
        switch self {
        case .card:
            62
        case .detail:
            90
        }
    }

    var tileHeight: CGFloat {
        switch self {
        case .card:
            90
        case .detail:
            122
        }
    }

    var tileSpacing: CGFloat {
        switch self {
        case .card:
            10
        case .detail:
            12
        }
    }

    var utilityWidth: CGFloat {
        switch self {
        case .card:
            174
        case .detail:
            240
        }
    }

    var canvasHeight: CGFloat {
        switch self {
        case .card:
            126
        case .detail:
            236
        }
    }
}

private struct DockEditorGalleryItem: Equatable, Identifiable {
    let paletteItem: DockEditPaletteItem
    let title: String
    let subtitle: String
    let iconName: String
    let category: DockEditorGalleryCategory
    let supportedSpans: [TileSpan]
    let defaultSpan: TileSpan?
    let searchIndex: String

    var id: String {
        paletteItem.id
    }

    var allowsSpanSelection: Bool {
        supportedSpans.count > 1
    }

    var isFixedSpanItem: Bool {
        !supportedSpans.isEmpty && !allowsSpanSelection
    }

    func resolvedSpan(selectedSpan: TileSpan?) -> TileSpan? {
        guard !supportedSpans.isEmpty else {
            return nil
        }

        if let selectedSpan, supportedSpans.contains(selectedSpan) {
            return selectedSpan
        }

        if let defaultSpan, supportedSpans.contains(defaultSpan) {
            return defaultSpan
        }

        return supportedSpans.last ?? supportedSpans.first
    }

    func sizeBadgeText(selectedSpan: TileSpan?) -> String? {
        guard let resolvedSpan = resolvedSpan(selectedSpan: selectedSpan) else {
            return nil
        }

        if isFixedSpanItem {
            return "\(resolvedSpan.rawValue)x"
        }

        if let firstSpan = supportedSpans.first,
           let lastSpan = supportedSpans.last,
           firstSpan != lastSpan {
            return "\(firstSpan.rawValue)-\(lastSpan.rawValue)x"
        }

        return "\(resolvedSpan.rawValue)x"
    }

    func matches(searchText: String) -> Bool {
        let normalizedSearchText = searchText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .localizedLowercase
        guard !normalizedSearchText.isEmpty else {
            return true
        }

        return searchIndex.contains(normalizedSearchText)
    }

    nonisolated static let allItems: [DockEditorGalleryItem] = WidgetCatalog.paletteRegistrations.map(Self.makeWidgetItem)
        + [makeSmartStackItem()]
        + [makeUtilityItem(.launchpad), makeUtilityItem(.startMenu), makeUtilityItem(.spacer), makeUtilityItem(.flexibleSpacer), makeUtilityItem(.divider)]

    nonisolated private static func makeWidgetItem(registration: WidgetRegistration) -> Self {
        let paletteItem = DockEditPaletteItem.widget(
            ownerBundleIdentifier: registration.ownerBundleIdentifier,
            kind: registration.kind
        )
        return Self(
            paletteItem: paletteItem,
            title: registration.kind.title,
            subtitle: subtitle(for: registration.kind),
            iconName: iconName(for: paletteItem),
            category: .widgets,
            // `.four` is theme-only — filtered here so the user-facing
            // palette never offers it as a span choice. Themes that need
            // a 4-wide affordance inject it via `layout.insertions`.
            supportedSpans: registration.kind.supportedSpans.filter { $0 != .four },
            defaultSpan: registration.defaultSpan,
            searchIndex: makeSearchIndex(
                title: registration.kind.title,
                subtitle: subtitle(for: registration.kind),
                category: .widgets,
                extraTerms: [registration.kind.rawValue, "widget"]
            )
        )
    }

    nonisolated private static func makeSmartStackItem() -> Self {
        let paletteItem = DockEditPaletteItem.smartStack
        let localizedTitle = String(localized: "Smart Stack")
        let localizedSubtitle = String(localized: "Stacks available widgets into a single tile you can scroll through.")
        return Self(
            paletteItem: paletteItem,
            title: localizedTitle,
            subtitle: localizedSubtitle,
            iconName: iconName(for: paletteItem),
            category: .widgets,
            supportedSpans: [.three],
            defaultSpan: .three,
            searchIndex: makeSearchIndex(
                title: localizedTitle,
                subtitle: localizedSubtitle,
                category: .widgets,
                extraTerms: ["stack", "smart"]
            )
        )
    }

    nonisolated private static func makeUtilityItem(_ paletteItem: DockEditPaletteItem) -> Self {
        Self(
            paletteItem: paletteItem,
            title: title(for: paletteItem),
            subtitle: subtitle(for: paletteItem),
            iconName: iconName(for: paletteItem),
            category: .utility,
            supportedSpans: [],
            defaultSpan: nil,
            searchIndex: makeSearchIndex(
                title: title(for: paletteItem),
                subtitle: subtitle(for: paletteItem),
                category: .utility,
                extraTerms: ["utility"]
            )
        )
    }

    nonisolated private static func title(for item: DockEditPaletteItem) -> String {
        switch item {
        case .launchpad:
            String(localized: "Launchpad")
        case .startMenu:
            String(localized: "Start Menu")
        case .spacer:
            String(localized: "Spacer")
        case .flexibleSpacer:
            String(localized: "Flexible Spacer")
        case .divider:
            String(localized: "Divider")
        case .widget(_, let kind):
            kind.title
        case .smartStack:
            String(localized: "Smart Stack")
        }
    }

    nonisolated private static func subtitle(for item: DockEditPaletteItem) -> String {
        switch item {
        case .launchpad:
            String(localized: "Shows a fullscreen launcher with all installed apps on a blurred backdrop.")
        case .startMenu:
            String(localized: "Opens a compact menu with recent files, all apps, and power options pinned next to the dock.")
        case .spacer:
            String(localized: "Adds breathing room between pinned tiles or folders.")
        case .flexibleSpacer:
            String(localized: "Stretches to absorb leftover space when the dock spans the full screen axis.")
        case .divider:
            String(localized: "Adds a visual separator to break up sections in the dock.")
        case .widget(_, let kind):
            subtitle(for: kind)
        case .smartStack:
            String(localized: "Stacks available widgets into a single tile you can scroll through.")
        }
    }

    nonisolated private static func subtitle(for kind: WidgetKind) -> String {
        switch kind {
        case .calendar:
            String(localized: "Shows the current date and month at a glance.")
        case .calendarDate:
            String(localized: "Shows the weekday and date number at a glance.")
        case .reminders:
            String(localized: "Shows your open tasks and what needs attention next.")
        case .batteries:
            String(localized: "Shows Mac and accessory battery levels at a glance.")
        case .systemStatus:
            String(localized: "Shows CPU, memory, and network activity at a glance.")
        case .nowPlaying:
            String(localized: "Shows the currently playing media with quick playback control.")
        case .weather:
            String(localized: "Shows current weather for your location.")
        case .search:
            String(localized: "Search the web, click to open Google in your default browser.")
        case .photoFrame:
            String(localized: "Shows your own photos, cycling through them as a slideshow.")
        case .external:
            String(localized: "Community widget loaded from an external bundle.")
        }
    }

    nonisolated private static func iconName(for item: DockEditPaletteItem) -> String {
        switch item {
        case .launchpad:
            "square.grid.3x3.fill"
        case .startMenu:
            "square.grid.2x2"
        case .spacer:
            "rectangle.split.3x1"
        case .flexibleSpacer:
            "arrow.left.and.right"
        case .divider:
            "line.3.horizontal.decrease"
        case .widget(_, let kind):
            switch kind {
            case .calendar, .calendarDate:
                "calendar"
            case .reminders:
                "checklist"
            case .batteries:
                "battery.100percent"
            case .systemStatus:
                "gauge.with.needle"
            case .nowPlaying:
                "waveform"
            case .weather:
                "cloud.sun.fill"
            case .search:
                "magnifyingglass"
            case .photoFrame:
                "photo.on.rectangle.angled"
            case .external(let identifier):
                ExternalWidgetRegistry.shared.metadata(for: identifier)?.systemImageName ?? "puzzlepiece.extension"
            }
        case .smartStack:
            "square.stack.3d.up"
        }
    }

    nonisolated private static func makeSearchIndex(
        title: String,
        subtitle: String,
        category: DockEditorGalleryCategory,
        extraTerms: [String]
    ) -> String {
        ([title, subtitle, category.title] + extraTerms)
            .joined(separator: " ")
            .localizedLowercase
    }
}

final class DockEditorOverlayWindowController: NSWindowController {
    private weak var mainWindow: MainWindow?
    private var cancellables: Set<AnyCancellable> = []
    private let overlayState = DockEditorOverlayState()
    private let preferences = DockyPreferences.shared

    init(mainWindow: MainWindow) {
        self.mainWindow = mainWindow

        let overlayWindow = DockEditorOverlayWindow()
        let hostingController = NSHostingController(rootView: DockEditorOverlayView(state: overlayState))
        overlayWindow.contentViewController = hostingController

        super.init(window: overlayWindow)

        observeEditMode()
        observeMainWindow()
        observeSpaceBehavior()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    private func observeEditMode() {
        DockEditModeService.shared.$isActive
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isActive in
                guard let self else { return }
                if isActive {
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

    private func observeSpaceBehavior() {
        observeChanges { [weak self] in
            let behavior = DockyPreferences.shared.windowSpaceBehavior
            self?.window?.collectionBehavior = behavior.collectionBehavior(includesFullScreenAuxiliary: false)
        }
        .store(in: &cancellables)
    }

    private func presentOverlay() {
        updateFrame()
        overlayState.ensureSelection(in: DockEditorGalleryItem.allItems)
        guard let window, let mainWindow else {
            return
        }

        window.level = NSWindow.Level.floating
        window.orderFront(nil)
        mainWindow.orderFrontRegardless()
    }

    private func dismissOverlay() {
        guard let window else {
            return
        }

        window.orderOut(nil)
    }

    private func updateFrame() {
        guard let window else {
            return
        }

        let screenFrame = mainWindow?.screen?.frame ?? NSScreen.main?.frame ?? .zero
        let position = preferences.windowPosition.resolved(systemOrientation: DockSettingsService.shared.orientation)
        let overlayFrame = insetOverlayFrame(screenFrame: screenFrame, position: position)

        if let mainWindow {
            let visibleDockFrame = mainWindow.frame.intersection(overlayFrame)
            if visibleDockFrame.isNull || visibleDockFrame.isEmpty {
                overlayState.dockFrame = .zero
            } else {
                overlayState.dockFrame = CGRect(
                    x: visibleDockFrame.minX - overlayFrame.minX,
                    y: overlayFrame.maxY - visibleDockFrame.maxY,
                    width: visibleDockFrame.width,
                    height: visibleDockFrame.height
                ).integral
            }
        } else {
            overlayState.dockFrame = .zero
        }

        window.setFrame(overlayFrame.integral, display: true)
    }

    private func insetOverlayFrame(screenFrame: CGRect, position: ResolvedDockWindowPosition) -> CGRect {
        guard let mainWindow else {
            return screenFrame
        }

        var frame = screenFrame
        let insetAmount = max(0, dockExtent(for: mainWindow.frame, position: position))

        switch position {
        case .bottom:
            frame.origin.y += insetAmount
            frame.size.height -= insetAmount
        case .top:
            frame.size.height -= insetAmount
        case .left:
            frame.origin.x += insetAmount
            frame.size.width -= insetAmount
        case .right:
            frame.size.width -= insetAmount
        }

        return frame
    }

    private func dockExtent(for frame: CGRect, position: ResolvedDockWindowPosition) -> CGFloat {
        switch position {
        case .bottom, .top:
            frame.height
        case .left, .right:
            frame.width
        }
    }
}

private final class DockEditorOverlayState: ObservableObject {
    @Published var dockFrame: CGRect = .zero
    @Published var searchText = ""
    @Published var selectedCategory: DockEditorGalleryCategory = .all
    @Published var selectedItemID: String?
    @Published private var selectedSpansByItemID: [String: TileSpan] = [:]

    func ensureSelection(in items: [DockEditorGalleryItem]) {
        guard !items.isEmpty else {
            selectedItemID = nil
            return
        }

        if let selectedItemID, items.contains(where: { $0.id == selectedItemID }) {
            return
        }

        selectedItemID = items[0].id
    }

    func selectedSpan(for item: DockEditorGalleryItem) -> TileSpan? {
        item.resolvedSpan(selectedSpan: selectedSpansByItemID[item.id])
    }

    func setSelectedSpan(_ span: TileSpan, for item: DockEditorGalleryItem) {
        guard item.supportedSpans.contains(span) else {
            return
        }

        selectedSpansByItemID[item.id] = span
    }
}

private final class DockEditorOverlayWindow: NSWindow {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue - 1)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private struct DockEditorOverlayView: View {
    @ObservedObject var state: DockEditorOverlayState
    @ObservedObject private var editMode = DockEditModeService.shared
    private let dockSettings = DockSettingsService.shared
    @Bindable private var preferences = DockyPreferences.shared

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.clear
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        editMode.exit()
                    }

                layout(in: proxy.size)
                    .offset(y: position == .bottom ? -28 : 0)
            }
            .ignoresSafeArea()
        }
    }

    @ViewBuilder
    private func layout(in availableSize: CGSize) -> some View {
        switch position {
        case .bottom:
            VStack {
                Spacer()
                editorBrowser(in: availableSize)
                    .padding(.bottom, paletteInset)
            }
        case .top:
            VStack {
                editorBrowser(in: availableSize)
                    .padding(.top, paletteInset)
                Spacer()
            }
        case .left:
            HStack {
                editorBrowser(in: availableSize)
                    .padding(.leading, paletteInset)
                Spacer()
            }
        case .right:
            HStack {
                Spacer()
                editorBrowser(in: availableSize)
                    .padding(.trailing, paletteInset)
            }
        }
    }

    private func editorBrowser(in availableSize: CGSize) -> some View {
        DockEditorBrowserView(
            state: state,
            panelSize: browserSize(in: availableSize),
            position: position
        )
    }

    private var position: ResolvedDockWindowPosition {
        preferences.windowPosition.resolved(systemOrientation: dockSettings.orientation)
    }

    private var paletteInset: CGFloat {
        switch position {
        case .bottom, .top:
            max(0, state.dockFrame.height)
        case .left, .right:
            max(0, state.dockFrame.width)
        }
    }

    private func browserSize(in availableSize: CGSize) -> CGSize {
        let crossAxisPadding: CGFloat = 56
        let panelMargin: CGFloat = 48

        let availableWidth = max(
            680,
            availableSize.width - crossAxisPadding - (position.isVertical ? paletteInset : 0)
        )
        let availableHeight = max(
            480,
            availableSize.height - crossAxisPadding - (position.isVertical ? 0 : paletteInset)
        )

        return CGSize(
            width: min(position.isVertical ? 960 : 1120, availableWidth),
            height: min(720, availableHeight - panelMargin)
        )
    }
}

private struct DockEditorGalleryVariant: Identifiable {
    let item: DockEditorGalleryItem
    let span: TileSpan?

    var id: String {
        if let span {
            return "\(item.id):\(span.rawValue)x"
        }

        return item.id
    }

    var title: String {
        guard let span, item.supportedSpans.count > 1 else {
            return item.title
        }

        return "\(item.title) \(span.rawValue)x"
    }

    var subtitle: String {
        item.subtitle
    }

    var sizeBadgeText: String? {
        span.map { "\($0.rawValue)x" }
    }
}

private struct DockEditorGallerySection: Identifiable {
    let item: DockEditorGalleryItem
    let variants: [DockEditorGalleryVariant]

    var id: String {
        item.id
    }

    nonisolated init(item: DockEditorGalleryItem) {
        self.item = item

        if item.supportedSpans.isEmpty {
            variants = [DockEditorGalleryVariant(item: item, span: nil)]
        } else {
            variants = item.supportedSpans.map { span in
                DockEditorGalleryVariant(item: item, span: span)
            }
        }
    }
}

private struct DockEditorBrowserView: View {
    @ObservedObject var state: DockEditorOverlayState
    let panelSize: CGSize
    let position: ResolvedDockWindowPosition

    @ObservedObject private var editMode = DockEditModeService.shared

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: 3)

    private var visibleSections: [DockEditorGallerySection] {
        DockEditorGalleryItem.allItems
            .filter { $0.matches(searchText: state.searchText) }
            .map(DockEditorGallerySection.init(item:))
    }

    private var totalVisibleVariants: Int {
        visibleSections.reduce(0) { $0 + $1.variants.count }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            horizontalSeparator

            if visibleSections.isEmpty {
                emptyResultsView
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(visibleSections.enumerated()), id: \.element.id) { index, section in
                            if index > 0 {
                                horizontalSeparator
                                    .padding(.vertical, 24)
                            }

                            sectionView(section)
                        }
                    }
                    .padding(24)
                }
            }
        }
        .frame(width: panelSize.width, height: panelSize.height)
        .background(
            Color(nsColor: .windowBackgroundColor),
            in: panelChromeShape
        )
        .overlay {
            panelChromeShape
                .stroke(.primary.opacity(0.14), lineWidth: 1)
        }
    }

    private var panelChromeShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: position == .top || position == .left ? 0 : 30,
            bottomLeadingRadius: position == .bottom || position == .left ? 0 : 30,
            bottomTrailingRadius: position == .bottom || position == .right ? 0 : 30,
            topTrailingRadius: position == .top || position == .right ? 0 : 30,
            style: .continuous
        )
    }

    private var header: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Edit Dock")
                    .font(.title3.weight(.semibold))
                Text("Browse each dock item type below, then drag any variant directly into the dock.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)

                TextField("Search widgets and utility items", text: $state.searchText)
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(width: 300)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.white.opacity(0.08), lineWidth: 1)
            }


            Button("Done") {
                editMode.exit()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
    }

    private func sectionView(_ section: DockEditorGallerySection) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(section.item.title)
                    .font(.title3.weight(.semibold))

                Text(section.variants.count == 1 ? String(localized: "1 variant") : String(localized: "\(section.variants.count) variants"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 16) {
                ForEach(section.variants) { variant in
                    DockEditorGalleryVariantCard(
                        variant: variant,
                        onDrag: {
                            startDrag(for: variant)
                        }
                    )
                }
            }
        }
    }

    private var emptyResultsView: some View {
        VStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(.secondary)

            Text("No matching items")
                .font(.headline)

            Text("Try a different search term to bring sections back into view.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var horizontalSeparator: some View {
        Rectangle()
            .fill(.primary.opacity(0.08))
            .frame(height: 1)
    }

    private func startDrag(for variant: DockEditorGalleryVariant) -> NSItemProvider {
        editMode.beginPaletteDrag(item: variant.item.paletteItem, widgetSpan: variant.span)
        return NSItemProvider(object: variant.id as NSString)
    }
}

private struct DockEditorGalleryVariantCard: View {
    let variant: DockEditorGalleryVariant
    let onDrag: () -> NSItemProvider

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ZStack {
                DockEditorItemPreview(item: variant.item, selectedSpan: variant.span, scale: .card)
                    .onDrag(onDrag)
            }
            .frame(maxWidth: .infinity, minHeight: DockEditorPreviewScale.card.canvasHeight)

            VStack(alignment: .center, spacing: 4) {
                Text(variant.title)
                    .font(.headline)

                Text(variant.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct DockEditorItemPreview: View {
    let item: DockEditorGalleryItem
    let selectedSpan: TileSpan?
    let scale: DockEditorPreviewScale

    @Bindable private var preferences = DockyPreferences.shared

    var body: some View {
        let previewSize = size
        let cornerRadius = preferences.effectiveTileClipShape.resolvedCornerRadius(
            base: previewSize.height * 0.22,
            maximum: previewSize.height / 2
        )

        ZStack {
            switch item.paletteItem {
            case .launchpad:
                AppTileView(
                    tile: AppTile(
                        bundleIdentifier: LaunchpadTile.spotlightBundleIdentifier,
                        displayName: item.title
                    ),
                    clipShape: preferences.effectiveTileClipShape,
                    transparencyCompensationInset: 0
                )
                .frame(width: previewSize.width, height: previewSize.height)
            case .startMenu:
                AppTileView(
                    tile: AppTile(
                        bundleIdentifier: StartMenuTile.iconBundleIdentifier,
                        displayName: item.title
                    ),
                    clipShape: preferences.effectiveTileClipShape,
                    transparencyCompensationInset: 0,
                    iconOverrideURL: preferences.effectiveStartMenuIconOverrideURL,
                    iconOverridePaddingFraction: preferences.effectiveStartMenuIconOverridePadding
                )
                .frame(width: previewSize.width, height: previewSize.height)
            case .widget(let ownerBundleIdentifier, let kind):
                WidgetTileView(
                    tile: WidgetTile(
                        identifier: "editor-preview:\(item.id)",
                        title: item.title,
                        kind: kind,
                        ownerBundleIdentifier: ownerBundleIdentifier,
                        span: item.resolvedSpan(selectedSpan: selectedSpan) ?? .one
                    ),
                    cornerRadius: cornerRadius,
                    renderedSpan: item.resolvedSpan(selectedSpan: selectedSpan) ?? .one,
                    isWithinStack: false
                )
                .frame(width: previewSize.width, height: previewSize.height)
            case .smartStack:
                SmartStackTileView(
                    tile: SmartStackTile(
                        identifier: "editor-preview:smart-stack",
                        title: item.title,
                        widgets: WidgetCatalog.smartStackRegistrations.map { $0.makeTile() },
                        span: .three
                    ),
                    cornerRadius: cornerRadius,
                    renderedSpan: .three
                )
                .frame(width: previewSize.width, height: previewSize.height)
            case .spacer:
                DockEditorUtilityPreview(kind: .spacer, scale: scale)
                    .frame(width: previewSize.width, height: previewSize.height)
            case .flexibleSpacer:
                DockEditorUtilityPreview(kind: .flexibleSpacer, scale: scale)
                    .frame(width: previewSize.width, height: previewSize.height)
            case .divider:
                DockEditorUtilityPreview(kind: .divider, scale: scale)
                    .frame(width: previewSize.width, height: previewSize.height)
            }
        }
        .frame(maxWidth: .infinity, minHeight: scale.canvasHeight)
        .shadow(color: .black.opacity(0.18), radius: 20)
    }

    private var size: CGSize {
        switch item.paletteItem {
        case .launchpad, .startMenu:
            return CGSize(width: scale.tileHeight, height: scale.tileHeight)
        case .widget:
            let span = CGFloat((item.resolvedSpan(selectedSpan: selectedSpan) ?? .one).rawValue)
            return CGSize(
                width: max(scale.tileSize + scale.tileSpacing, scale.tileHeight) * span,
                height: scale.tileHeight
            )
        case .smartStack:
            let span: CGFloat = 3
            return CGSize(
                width: max(scale.tileSize + scale.tileSpacing, scale.tileHeight) * span,
                height: scale.tileHeight
            )
        case .spacer, .flexibleSpacer, .divider:
            return CGSize(width: scale.utilityWidth, height: scale.tileHeight)
        }
    }
}

private struct DockEditorUtilityPreview: View {
    enum Kind {
        case spacer
        case flexibleSpacer
        case divider
    }

    let kind: Kind
    let scale: DockEditorPreviewScale

    var body: some View {
        HStack(spacing: scale.tileSpacing + 6) {
            tileBlock

            switch kind {
            case .spacer:
                RoundedRectangle(cornerRadius: scale.tileHeight * 0.24, style: .continuous)
                    .stroke(.primary.opacity(0.32), style: StrokeStyle(lineWidth: 2, dash: [5, 6]))
                    .frame(width: scale.tileHeight * 0.78, height: scale.tileHeight * 0.78)
            case .flexibleSpacer:
                // Arrows pointing outward signal "stretches to fill leftover
                // space", distinguishes it from the fixed dashed-box spacer.
                HStack(spacing: 4) {
                    Image(systemName: "arrow.left")
                    Rectangle()
                        .fill(.primary.opacity(0.28))
                        .frame(height: 1)
                    Image(systemName: "arrow.right")
                }
                .font(.system(size: scale.tileHeight * 0.32, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.45))
                .frame(width: scale.tileHeight * 1.4, height: scale.tileHeight * 0.78)
            case .divider:
                Rectangle()
                    .fill(.primary.opacity(0.28))
                    .frame(width: 1, height: scale.tileHeight * 0.72)
            }

            tileBlock
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var tileBlock: some View {
        RoundedRectangle(cornerRadius: scale.tileHeight * 0.24, style: .continuous)
            .fill(.primary.opacity(0.14))
            .frame(width: scale.tileHeight * 0.78, height: scale.tileHeight * 0.78)
            .overlay {
                RoundedRectangle(cornerRadius: scale.tileHeight * 0.24, style: .continuous)
                    .strokeBorder(.primary.opacity(0.08), lineWidth: 1)
            }
    }
}
