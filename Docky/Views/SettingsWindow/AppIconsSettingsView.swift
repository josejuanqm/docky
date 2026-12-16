//
//  AppIconsSettingsView.swift
//  Docky
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AppIconsSettingsView: View {
    @Bindable private var preferences = DockyPreferences.shared
    @ObservedObject private var workspace = WorkspaceService.shared
    @State private var otherApps: [AppIconSettingsEntry] = []
    @State private var otherAppsLoaded = false

    var body: some View {
        Form {
            Section("Trash") {
                Text("Pick custom images for the Trash tile's empty and full states. Both default to the system Trash icons.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(TrashIconState.allCases) { state in
                    TrashIconOverrideRow(state: state)
                        .padding(.vertical, 4)
                }
            }

            Section("Folders") {
                Text("Pick custom images for any folder tile currently in the dock. Each folder defaults to its system icon.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if folderEntries.isEmpty {
                    Text("No folder tiles are currently in the dock.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(folderEntries) { entry in
                        FolderIconOverrideRow(entry: entry)
                            .padding(.vertical, 4)
                    }
                }
            }

            Section("Launchpad") {
                Text("Pick a custom image for the Launchpad tile. Defaults to the system Launchpad icon.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                LaunchpadIconOverrideRow()
                    .padding(.vertical, 4)
            }

            Section("Start Menu") {
                Text("Pick a custom image for the Start Menu tile. Defaults to Docky's own app icon.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                StartMenuIconOverrideRow()
                    .padding(.vertical, 4)
            }

            Section("Overrides") {
                Text("Choose a custom image for any app Docky currently knows about. Custom app icons follow Docky's circle tile clipping when circle tiles are enabled.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if appEntries.isEmpty {
                    Text("No apps are currently available for icon overrides.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(appEntries) { entry in
                        AppIconOverrideRow(entry: entry)
                            .padding(.vertical, 4)
                    }
                }
            }

            Section("Other Apps") {
                Text("Apps installed on this Mac that aren't currently in your dock. Set their icon ahead of time and it'll be ready when you add them.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !otherAppsLoaded {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Scanning…")
                            .foregroundStyle(.secondary)
                    }
                } else if otherApps.isEmpty {
                    Text("No other apps found in /Applications, /System/Applications, or ~/Applications.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(otherApps) { entry in
                        AppIconOverrideRow(entry: entry)
                            .padding(.vertical, 4)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task(id: dockBundleIDsSignature) {
            await refreshOtherApps()
        }
    }

    /// Stable string fingerprint of every bundle id already shown in
    /// the Overrides section. When the dock's app set changes (pin,
    /// launch, drag) this re-fires `refreshOtherApps()` so a freshly
    /// pinned app moves out of "Other Apps" without a restart.
    private var dockBundleIDsSignature: String {
        appEntries.map(\.bundleIdentifier).sorted().joined(separator: ",")
    }

    /// Walks `/Applications`, `/System/Applications`, `~/Applications`
    /// (top level + one subfolder deep) off the main actor, then
    /// rebuilds `otherApps` with everything that isn't already in
    /// `appEntries`. Bundle ids are deduped; the first occurrence
    /// across roots wins (matching `LaunchpadOverlayService`).
    private func refreshOtherApps() async {
        let excluded = Set(appEntries.map(\.bundleIdentifier))
        let scanned: [AppIconSettingsEntry] = await Task.detached(priority: .userInitiated) {
            AppIconsInstalledAppScanner.scan()
        }.value

        let filtered = scanned
            .filter { !excluded.contains($0.bundleIdentifier) }
            .sorted { lhs, rhs in
                let comparison = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
                if comparison == .orderedSame {
                    return lhs.bundleIdentifier.localizedCaseInsensitiveCompare(rhs.bundleIdentifier) == .orderedAscending
                }
                return comparison == .orderedAscending
            }

        otherApps = filtered
        otherAppsLoaded = true
    }

    private var appEntries: [AppIconSettingsEntry] {
        var bundleIdentifiers: Set<String> = ["com.apple.finder"]
        bundleIdentifiers.formUnion(workspace.runningApps.map(\.bundleIdentifier))
        bundleIdentifiers.formUnion(preferences.appIconOverrides.map(\.bundleIdentifier))
        bundleIdentifiers.formUnion(preferences.widgetPlacements.map(\.ownerBundleIdentifier))

        for item in preferences.pinnedItems {
            if let bundleIdentifier = item.bundleIdentifier {
                bundleIdentifiers.insert(bundleIdentifier)
            }

            bundleIdentifiers.formUnion(item.folderBundleIdentifiers)
        }

        return bundleIdentifiers.compactMap { bundleIdentifier in
            let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
            let displayName = appURL.map { FileManager.default.displayName(atPath: $0.path) } ?? bundleIdentifier
            let subtitle = appURL == nil
                ? String(localized: "\(bundleIdentifier) • App not currently found on disk")
                : bundleIdentifier

            return AppIconSettingsEntry(
                bundleIdentifier: bundleIdentifier,
                displayName: displayName,
                subtitle: subtitle
            )
        }
        .sorted { lhs, rhs in
            let comparison = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            if comparison == .orderedSame {
                return lhs.bundleIdentifier.localizedCaseInsensitiveCompare(rhs.bundleIdentifier) == .orderedAscending
            }
            return comparison == .orderedAscending
        }
    }

    private var folderEntries: [FolderIconSettingsEntry] {
        var seenPaths: Set<String> = []
        var entries: [FolderIconSettingsEntry] = []

        for item in preferences.trailingItems {
            guard item.kind == .folder, let url = item.folderURL else { continue }
            let path = url.path
            guard seenPaths.insert(path).inserted else { continue }
            let displayName = item.folderDisplayName?.isEmpty == false
                ? item.folderDisplayName!
                : FileManager.default.displayName(atPath: path)
            entries.append(FolderIconSettingsEntry(
                folderPath: path,
                displayName: displayName,
                systemIcon: IconCacheService.shared.previewIcon(forFileURL: url)
            ))
        }

        return entries.sorted { lhs, rhs in
            let comparison = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            if comparison == .orderedSame {
                return lhs.folderPath.localizedCaseInsensitiveCompare(rhs.folderPath) == .orderedAscending
            }
            return comparison == .orderedAscending
        }
    }
}

private struct AppIconOverrideRow: View {
    let entry: AppIconSettingsEntry

    @Bindable private var preferences = DockyPreferences.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(nsImage: previewImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.displayName)
                        .font(.headline)

                    Text(entry.subtitle)
                        .foregroundStyle(.secondary)
                        .font(.caption)
                        .textSelection(.enabled)

                    if let overrideName {
                        Text("Override: \(overrideName)")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    Button("Choose Image...") {
                        chooseOverrideImage()
                    }

                    if let themeIconURL {
                        Button("Use Theme Icon") {
                            preferences.setAppIconOverride(
                                bundleIdentifier: entry.bundleIdentifier,
                                iconPath: themeIconURL.path
                            )
                        }
                        .help("Pin the active theme's icon for this app as your override. Without this, the theme icon already applies; pinning it preserves the choice if you switch themes.")
                    }

                    if overrideEntry != nil {
                        Button("Clear") {
                            preferences.removeAppIconOverride(bundleIdentifier: entry.bundleIdentifier)
                        }
                    }
                }
            }

            if overrideEntry != nil {
                paddingSlider
            }
        }
    }

    /// Theme-supplied icon for this app, if the active theme ships
    /// one. `nil` when no theme is active or the theme doesn't have
    /// an `assets/<bundle-id>.<png|jpg|jpeg>` file.
    private var themeIconURL: URL? {
        ThemeManager.shared.activeAppIconURL(forBundleIdentifier: entry.bundleIdentifier)
    }

    /// Per-icon padding slider, shown only when an override is set. The
    /// fraction is stored as 0...0.5 of the smaller cell dimension and
    /// rendered as 0–50 % in the UI.
    private var paddingSlider: some View {
        HStack(spacing: 8) {
            Text("Padding")
                .font(.caption)
                .foregroundStyle(.secondary)

            Slider(value: paddingFractionBinding, in: 0...0.5, step: 0.01)
                .controlSize(.small)

            Text("\(Int((overrideEntry?.paddingFraction ?? 0) * 100))%")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 36, alignment: .trailing)
        }
    }

    private var paddingFractionBinding: Binding<CGFloat> {
        Binding(
            get: { overrideEntry?.paddingFraction ?? 0 },
            set: { newValue in
                let clamped = min(max(newValue, 0), 0.5)
                preferences.setAppIconPaddingFraction(
                    bundleIdentifier: entry.bundleIdentifier,
                    paddingFraction: clamped == 0 ? nil : clamped
                )
            }
        )
    }

    private var overrideEntry: AppIconOverride? {
        preferences.appIconOverride(forBundleIdentifier: entry.bundleIdentifier)
    }

    private var overrideName: String? {
        guard let iconPath = overrideEntry?.iconPath, !iconPath.isEmpty else {
            return nil
        }

        return URL(fileURLWithPath: iconPath).lastPathComponent
    }

    /// Mirrors what the dock actually renders: user override → active
    /// theme icon → system icon. Reading via
    /// `effectiveAppIconOverrideURL` keeps this in lockstep with the
    /// tile views so the settings preview never disagrees with the
    /// running dock. System-icon fallback is fetched on demand from
    /// the cache so the Others section doesn't pay for 200+ icon
    /// loads up front.
    private var previewImage: NSImage {
        if let effectiveURL = preferences.effectiveAppIconOverrideURL(
            forBundleIdentifier: entry.bundleIdentifier
        ), let image = IconCacheService.shared.image(forImageFileURL: effectiveURL) {
            return image
        }

        return IconCacheService.shared.icon(forBundleIdentifier: entry.bundleIdentifier)
    }

    private func chooseOverrideImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        if panel.runModal() == .OK, let url = panel.url {
            preferences.setAppIconOverride(
                bundleIdentifier: entry.bundleIdentifier,
                iconPath: url.path
            )
        }
    }
}

private struct AppIconSettingsEntry: Identifiable, Sendable {
    let bundleIdentifier: String
    let displayName: String
    let subtitle: String

    var id: String { bundleIdentifier }
}

/// Off-main scanner that walks the standard application directories
/// and returns one `AppIconSettingsEntry` per discovered `.app`.
/// Bundle ids are deduped (first occurrence wins). Skips Docky
/// itself so users can't accidentally override the running app's
/// own icon. Icons are *not* loaded here — preview rows fetch them
/// lazily from `IconCacheService` so a 200-app scan stays cheap.
private enum AppIconsInstalledAppScanner {
    static func scan() -> [AppIconSettingsEntry] {
        let roots: [URL] = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appending(path: "Applications", directoryHint: .isDirectory),
        ]

        let fileManager = FileManager.default
        let selfBundleIdentifier = Bundle.main.bundleIdentifier
        var seen: [String: AppIconSettingsEntry] = [:]

        for root in roots {
            guard let topLevel = try? fileManager.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for url in topLevel {
                if url.pathExtension == "app" {
                    addEntry(at: url, into: &seen, skipping: selfBundleIdentifier)
                    continue
                }

                // One subfolder deep covers `/Applications/Utilities`
                // and similar collection directories without
                // wandering into arbitrary user folders.
                let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                guard isDirectory else { continue }

                guard let nested = try? fileManager.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                ) else { continue }

                for nestedURL in nested where nestedURL.pathExtension == "app" {
                    addEntry(at: nestedURL, into: &seen, skipping: selfBundleIdentifier)
                }
            }
        }

        return Array(seen.values)
    }

    private static func addEntry(
        at url: URL,
        into entries: inout [String: AppIconSettingsEntry],
        skipping selfBundleIdentifier: String?
    ) {
        guard let bundleIdentifier = Bundle(url: url)?.bundleIdentifier,
              !bundleIdentifier.isEmpty,
              bundleIdentifier != selfBundleIdentifier,
              entries[bundleIdentifier] == nil else { return }

        let displayName = FileManager.default.displayName(atPath: url.path)
        entries[bundleIdentifier] = AppIconSettingsEntry(
            bundleIdentifier: bundleIdentifier,
            displayName: displayName,
            subtitle: bundleIdentifier
        )
    }
}

private struct TrashIconOverrideRow: View {
    let state: TrashIconState

    @Bindable private var preferences = DockyPreferences.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(nsImage: previewImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Trash (\(state.title))")
                        .font(.headline)

                    Text(state == .empty
                         ? String(localized: "Shown when the Trash is empty.")
                         : String(localized: "Shown when the Trash has items."))
                        .foregroundStyle(.secondary)
                        .font(.caption)

                    if let overrideName {
                        Text("Override: \(overrideName)")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    Button("Choose Image...") {
                        chooseOverrideImage()
                    }

                    if overrideEntry != nil {
                        Button("Clear") {
                            preferences.removeTrashIconOverride(state: state)
                        }
                    }
                }
            }

            if overrideEntry != nil {
                paddingSlider
            }
        }
    }

    private var paddingSlider: some View {
        HStack(spacing: 8) {
            Text("Padding")
                .font(.caption)
                .foregroundStyle(.secondary)

            Slider(value: paddingFractionBinding, in: 0...0.5, step: 0.01)
                .controlSize(.small)

            Text("\(Int((overrideEntry?.paddingFraction ?? 0) * 100))%")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 36, alignment: .trailing)
        }
    }

    private var paddingFractionBinding: Binding<CGFloat> {
        Binding(
            get: { overrideEntry?.paddingFraction ?? 0 },
            set: { newValue in
                let clamped = min(max(newValue, 0), 0.5)
                preferences.setTrashIconPaddingFraction(
                    state: state,
                    paddingFraction: clamped == 0 ? nil : clamped
                )
            }
        )
    }

    private var overrideEntry: TrashIconOverride? {
        preferences.trashIconOverride(forState: state)
    }

    private var overrideName: String? {
        guard let iconPath = overrideEntry?.iconPath, !iconPath.isEmpty else {
            return nil
        }

        return URL(fileURLWithPath: iconPath).lastPathComponent
    }

    private var previewImage: NSImage {
        if let overrideURL = overrideEntry?.effectiveIconURL,
           let overrideImage = IconCacheService.shared.image(forImageFileURL: overrideURL) {
            return overrideImage
        }

        return NSImage(named: state.systemImageName) ?? NSImage()
    }

    private func chooseOverrideImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        if panel.runModal() == .OK, let url = panel.url {
            preferences.setTrashIconOverride(state: state, iconPath: url.path)
        }
    }
}

private struct FolderIconSettingsEntry: Identifiable {
    let folderPath: String
    let displayName: String
    let systemIcon: NSImage

    var id: String { folderPath }
}

private struct FolderIconOverrideRow: View {
    let entry: FolderIconSettingsEntry

    @Bindable private var preferences = DockyPreferences.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(nsImage: previewImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.displayName)
                        .font(.headline)

                    Text(entry.folderPath)
                        .foregroundStyle(.secondary)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let overrideName {
                        Text("Override: \(overrideName)")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    Button("Choose Image...") {
                        chooseOverrideImage()
                    }

                    if overrideEntry != nil {
                        Button("Clear") {
                            preferences.removeFolderIconOverride(folderPath: entry.folderPath)
                        }
                    }
                }
            }

            if overrideEntry != nil {
                paddingSlider
            }
        }
    }

    private var paddingSlider: some View {
        HStack(spacing: 8) {
            Text("Padding")
                .font(.caption)
                .foregroundStyle(.secondary)

            Slider(value: paddingFractionBinding, in: 0...0.5, step: 0.01)
                .controlSize(.small)

            Text("\(Int((overrideEntry?.paddingFraction ?? 0) * 100))%")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 36, alignment: .trailing)
        }
    }

    private var paddingFractionBinding: Binding<CGFloat> {
        Binding(
            get: { overrideEntry?.paddingFraction ?? 0 },
            set: { newValue in
                let clamped = min(max(newValue, 0), 0.5)
                preferences.setFolderIconPaddingFraction(
                    folderPath: entry.folderPath,
                    paddingFraction: clamped == 0 ? nil : clamped
                )
            }
        )
    }

    private var overrideEntry: FolderIconOverride? {
        preferences.folderIconOverride(forPath: entry.folderPath)
    }

    private var overrideName: String? {
        guard let iconPath = overrideEntry?.iconPath, !iconPath.isEmpty else {
            return nil
        }

        return URL(fileURLWithPath: iconPath).lastPathComponent
    }

    private var previewImage: NSImage {
        if let overrideURL = overrideEntry?.effectiveIconURL,
           let overrideImage = IconCacheService.shared.image(forImageFileURL: overrideURL) {
            return overrideImage
        }

        return entry.systemIcon
    }

    private func chooseOverrideImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        if panel.runModal() == .OK, let url = panel.url {
            preferences.setFolderIconOverride(folderPath: entry.folderPath, iconPath: url.path)
        }
    }
}

private struct LaunchpadIconOverrideRow: View {
    @Bindable private var preferences = DockyPreferences.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(nsImage: previewImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Launchpad")
                        .font(.headline)

                    Text("Replaces the Launchpad tile's icon.")
                        .foregroundStyle(.secondary)
                        .font(.caption)

                    if let overrideName {
                        Text("Override: \(overrideName)")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    Button("Choose Image...") {
                        chooseOverrideImage()
                    }

                    if hasOverride {
                        Button("Clear") {
                            preferences.launchpadIconPath = nil
                            preferences.launchpadIconPaddingFraction = nil
                        }
                    }
                }
            }

            if hasOverride {
                paddingSlider
            }
        }
    }

    private var paddingSlider: some View {
        HStack(spacing: 8) {
            Text("Padding")
                .font(.caption)
                .foregroundStyle(.secondary)

            Slider(value: paddingFractionBinding, in: 0...0.5, step: 0.01)
                .controlSize(.small)

            Text("\(Int((preferences.launchpadIconPaddingFraction ?? 0) * 100))%")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 36, alignment: .trailing)
        }
    }

    private var paddingFractionBinding: Binding<CGFloat> {
        Binding(
            get: { preferences.launchpadIconPaddingFraction ?? 0 },
            set: { newValue in
                let clamped = min(max(newValue, 0), 0.5)
                preferences.launchpadIconPaddingFraction = clamped == 0 ? nil : clamped
            }
        )
    }

    private var hasOverride: Bool {
        guard let path = preferences.launchpadIconPath else { return false }
        return !path.isEmpty
    }

    private var overrideName: String? {
        guard let path = preferences.launchpadIconPath, !path.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    private var previewImage: NSImage {
        if let overrideURL = preferences.effectiveLaunchpadIconOverrideURL,
           let overrideImage = IconCacheService.shared.image(forImageFileURL: overrideURL) {
            return overrideImage
        }
        return IconCacheService.shared.icon(forBundleIdentifier: LaunchpadTile.spotlightBundleIdentifier)
    }

    private func chooseOverrideImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        if panel.runModal() == .OK, let url = panel.url {
            preferences.launchpadIconPath = url.path
        }
    }
}

private struct StartMenuIconOverrideRow: View {
    @Bindable private var preferences = DockyPreferences.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(nsImage: previewImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Start Menu")
                        .font(.headline)

                    Text("Replaces the Start Menu tile's icon.")
                        .foregroundStyle(.secondary)
                        .font(.caption)

                    if let overrideName {
                        Text("Override: \(overrideName)")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    Button("Choose Image...") {
                        chooseOverrideImage()
                    }

                    if hasOverride {
                        Button("Clear") {
                            preferences.startMenuIconPath = nil
                            preferences.startMenuIconPaddingFraction = nil
                        }
                    }
                }
            }

            if hasOverride {
                paddingSlider
            }
        }
    }

    private var paddingSlider: some View {
        HStack(spacing: 8) {
            Text("Padding")
                .font(.caption)
                .foregroundStyle(.secondary)

            Slider(value: paddingFractionBinding, in: 0...0.5, step: 0.01)
                .controlSize(.small)

            Text("\(Int((preferences.startMenuIconPaddingFraction ?? 0) * 100))%")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(width: 36, alignment: .trailing)
        }
    }

    private var paddingFractionBinding: Binding<CGFloat> {
        Binding(
            get: { preferences.startMenuIconPaddingFraction ?? 0 },
            set: { newValue in
                let clamped = min(max(newValue, 0), 0.5)
                preferences.startMenuIconPaddingFraction = clamped == 0 ? nil : clamped
            }
        )
    }

    private var hasOverride: Bool {
        guard let path = preferences.startMenuIconPath else { return false }
        return !path.isEmpty
    }

    private var overrideName: String? {
        guard let path = preferences.startMenuIconPath, !path.isEmpty else {
            return nil
        }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    private var previewImage: NSImage {
        if let overrideURL = preferences.effectiveStartMenuIconOverrideURL,
           let overrideImage = IconCacheService.shared.image(forImageFileURL: overrideURL) {
            return overrideImage
        }
        return IconCacheService.shared.icon(forBundleIdentifier: StartMenuTile.iconBundleIdentifier)
    }

    private func chooseOverrideImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        if panel.runModal() == .OK, let url = panel.url {
            preferences.startMenuIconPath = url.path
        }
    }
}
