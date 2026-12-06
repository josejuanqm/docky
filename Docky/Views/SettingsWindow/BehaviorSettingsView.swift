//
//  BehaviorSettingsView.swift
//  Docky
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct BehaviorSettingsView: View {
    enum Subsection {
        case general
        case placement
        case visibility
        case appTileClick
        case widgets
        case launch
        case systemDock
        case appFolders
    }

    let subsection: Subsection

    @Bindable private var preferences = DockyPreferences.shared
    @State private var isShowingResetConfirmation = false

    var body: some View {
        Form {
            switch subsection {
            case .general:
                generalSection
            case .placement:
                placementSection
            case .visibility:
                visibilitySection
            case .appTileClick:
                appTileClickSection
            case .widgets:
                widgetsSection
            case .launch:
                launchSection
            case .systemDock:
                systemDockSection
            case .appFolders:
                appFoldersSection
            }
        }
        .formStyle(.grouped)
        .confirmationDialog(
            "Reset behavior settings?",
            isPresented: $isShowingResetConfirmation
        ) {
            Button("Reset Behavior", role: .destructive) {
                DockyPreferences.shared.resetBehaviorToDefaults()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Auto Quit, placement, visibility, app-tile click, app folders, widgets, launch, and system-dock settings will return to their defaults. Appearance, app icons, and other settings are unaffected. This cannot be undone.")
        }
    }

    @ViewBuilder
    private var generalSection: some View {
        Section("Auto Quit") {
            Toggle("Quit after closing the last window", isOn: $preferences.autoQuitsApps)

            Text("When enabled, apps quit after their last window closes, except those listed below. Minimized windows and windows on other displays or Spaces keep an app running. Requires Accessibility permission.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text("Quit Delay")
                Slider(value: $preferences.autoQuitDelay, in: 0.5...10, step: 0.5) {
                    Text("Auto Quit Delay")
                }
                .labelsHidden()
                Text("\(preferences.autoQuitDelay, specifier: "%.1f") s")
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .trailing)
            }

            Text("Exceptions")
                .font(.headline)
            if preferences.autoQuitBundleIdentifiers.isEmpty {
                Text("No applications are excluded.")
                    .foregroundStyle(.secondary)
            }
            ForEach(preferences.autoQuitBundleIdentifiers.sorted(), id: \.self) { bundleID in
                HStack(spacing: 10) {
                    Image(nsImage: IconCacheService.shared.icon(forBundleIdentifier: bundleID))
                        .resizable()
                        .frame(width: 24, height: 24)
                    VStack(alignment: .leading) {
                        Text(NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
                            .map { FileManager.default.displayName(atPath: $0.path) } ?? bundleID)
                        Text(bundleID)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        preferences.autoQuitBundleIdentifiers.removeAll { $0 == bundleID }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove \(bundleID) from exceptions")
                }
            }
            Button("Add Exceptions…", action: addAutoQuitApplications)
            Text("Finder, Docky, and system services are always excluded. A new window or hiding the app cancels the pending quit.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        Section("Behavior") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Reset Behavior Settings")
                    .font(.headline)

                HStack {
                    Button("Reset to Defaults", role: .destructive) {
                        isShowingResetConfirmation = true
                    }
                    Spacer()
                }

                Text("Reverts every behavior setting (Auto Quit, placement, visibility, app-tile click, app folders, widgets, launch, system-dock) to its built-in default. Use this when a theme has nudged behavior in a direction you want to undo.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
        }
    }

    private func addAutoQuitApplications() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = String(localized: "Add")
        guard panel.runModal() == .OK else { return }
        let identifiers = panel.urls.compactMap { url -> String? in
            guard let bundleID = Bundle(url: url)?.bundleIdentifier,
                  AutoQuitService.canManage(bundleID: bundleID, url: url) else { return nil }
            return bundleID
        }
        preferences.autoQuitBundleIdentifiers = Array(Set(preferences.autoQuitBundleIdentifiers + identifiers)).sorted()
    }

    @ViewBuilder
    private var placementSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Window Position")
                        .font(.headline)

                    Spacer()

                    Picker("Window Position", selection: $preferences.windowPosition) {
                        ForEach(DockWindowPosition.allCases) { position in
                            Text(position.title).tag(position)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }

                Text("Choose where Docky sits on screen, or mirror the macOS Dock position.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Display")
                        .font(.headline)

                    Spacer()

                    Picker("Display", selection: $preferences.windowDisplayTarget) {
                        ForEach(DockWindowDisplayTarget.allCases) { target in
                            Text(target.title).tag(target)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }

                Text("Show Docky on the primary display, on the display containing the pointer, or on all connected displays at once.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Spaces")
                        .font(.headline)

                    Spacer()

                    Picker("Spaces", selection: $preferences.windowSpaceBehavior) {
                        ForEach(DockWindowSpaceBehavior.allCases) { behavior in
                            Text(behavior.title).tag(behavior)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }

                Text("Choose whether Docky appears only in the active Space or joins every Space, including fullscreen auxiliary presentation.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var visibilitySection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Autohide Window", isOn: $preferences.autohidesWindow)
                    .font(.headline)

                Text("Slides Docky's window off-screen until the pointer reaches its edge. Hide timing is controlled by Docky's own delay below, so hiding the system Dock does not stretch it.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                Text("Autohide Delay")
                    .font(.headline)

                HStack {
                    Slider(value: $preferences.autohideWindowDelay, in: 0...5, step: 0.05) {
                        Text("Autohide Delay")
                    }
                    .labelsHidden()

                    Text("\(String(format: "%.2f", preferences.autohideWindowDelay)) s")
                        .foregroundStyle(.secondary)
                        .frame(width: 56, alignment: .trailing)
                }

                Text("Controls how long Docky waits after the pointer leaves and interactions end before the window hides.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .disabled(!preferences.autohidesWindow)

            VStack(alignment: .leading, spacing: 8) {
                Text("Animation Duration")
                    .font(.headline)

                HStack {
                    Slider(value: $preferences.autohideAnimationDuration, in: 0...1, step: 0.05) {
                        Text("Animation Duration")
                    }
                    .labelsHidden()

                    Text("\(String(format: "%.2f", preferences.autohideAnimationDuration)) s")
                        .foregroundStyle(.secondary)
                        .frame(width: 56, alignment: .trailing)
                }

                Text("How long the slide takes when Docky shows or hides its window. Set to 0 to snap instantly.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .disabled(!preferences.autohidesWindow)

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Hide in Fullscreen", isOn: $preferences.hidesDuringFullscreen)
                    .font(.headline)

                Text("When turned off, Docky stays pinned over fullscreen apps. When on, Docky autohides while a fullscreen app is on its display and reveals on edge dwell.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                Text("Fullscreen Reveal Delay")
                    .font(.headline)

                HStack {
                    Slider(value: $preferences.fullscreenRevealDelay, in: 0...2, step: 0.05) {
                        Text("Fullscreen Reveal Delay")
                    }
                    .labelsHidden()

                    Text("\(String(format: "%.2f", preferences.fullscreenRevealDelay)) s")
                        .foregroundStyle(.secondary)
                        .frame(width: 56, alignment: .trailing)
                }

                Text("How long the pointer must dwell at the screen edge before Docky reveals while a fullscreen app is active. Mirrors the macOS Dock's intent gating.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .disabled(!preferences.hidesDuringFullscreen)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Maximized Windows")
                        .font(.headline)

                    Spacer()

                    Picker("Maximized Windows", selection: $preferences.maximizedWindowBehavior) {
                        ForEach(MaximizedWindowBehavior.allCases) { behavior in
                            Text(behavior.title).tag(behavior)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }

                Text(preferences.maximizedWindowBehavior.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Overflow Behavior")
                        .font(.headline)

                    Spacer()

                    Picker("Overflow Behavior", selection: $preferences.overflowBehavior) {
                        ForEach(DockOverflowBehavior.allCases) { behavior in
                            Text(behavior.title).tag(behavior)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }

                Text("Choose whether Docky shrinks to fit the screen or keeps its size and scrolls when it runs out of room on the current dock axis.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Window Axis Size")
                        .font(.headline)

                    Spacer()

                    Picker("Window Axis Size", selection: $preferences.windowAxisSizing) {
                        ForEach(DockWindowAxisSizing.allCases) { sizing in
                            Text(sizing.title).tag(sizing)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }

                Text("Choose whether Docky hugs its tiles or stretches across the full screen width or height of the current dock axis.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Show Active/Pinned Separator", isOn: $preferences.showsActivePinnedSeparator)
                    .font(.headline)

                Text("When turned off, unpinned running apps are merged into the pinned section so the dock behaves like a single app strip.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .disabled(!preferences.showsRunningApps)

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Show Running Apps", isOn: $preferences.showsRunningApps)
                    .font(.headline)

                Text("When turned off, unpinned running apps are hidden from Docky so it acts as a static shelf alongside the system Dock.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Dim Idle App Icons", isOn: $preferences.dimsIdleAppIcons)
                    .font(.headline)

                Text("Fades an app's tile to half opacity while the app is hidden or has no windows open. Turn off to keep icons fully opaque regardless of state. Detecting open windows needs Accessibility permission.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Show Notification Badges", isOn: $preferences.showsAppBadges)
                    .font(.headline)

                Text("Paints the red notification count (like Mail's unread total) on running app tiles.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Folder Badges")
                        .font(.headline)

                    Spacer()

                    Picker("Folder Badges", selection: $preferences.folderBadgeMode) {
                        ForEach(FolderBadgeMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }

                Text("How an app folder shows its apps' badges: one combined total on the folder tile, or a badge on each app inside it.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .disabled(!preferences.showsAppBadges)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Per-App Badge Style")
                        .font(.headline)

                    Spacer()

                    Picker("Per-App Badge Style", selection: $preferences.folderBadgePreviewStyle) {
                        ForEach(FolderBadgePreviewStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }

                Text("On the folder tile preview, show a plain dot or the full count on each badged app. The opened folder always shows the count.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .disabled(!preferences.showsAppBadges || preferences.folderBadgeMode != .perApp)

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Disable Recent Apps", isOn: $preferences.hidesRecentApps)
                    .font(.headline)

                Text("Hides recent / unpinned running apps even when \"Show Running Apps\" is on. Useful when you want a stable dock layout that doesn't shift as apps launch.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Shelve Mode", isOn: $preferences.enablesShelveMode)
                    .font(.headline)

                Toggle("Hide Finder", isOn: $preferences.shelveHidesFinder)
                    .disabled(!preferences.enablesShelveMode)
                Toggle("Hide Trash", isOn: $preferences.shelveHidesTrash)
                    .disabled(!preferences.enablesShelveMode)

                Text("Treats the dock as a shelf of pinned apps and widgets. Use the toggles to pick which fixtures, Finder, Trash, or both, disappear while shelve mode is on.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Show Minimized Windows", isOn: $preferences.showsMinimizedWindows)
                    .font(.headline)

                Text("When turned off, minimized window tiles do not appear in Docky's trailing section.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                Toggle("List Minimized Windows in Switcher & Previews", isOn: $preferences.includesMinimizedWindows)
                    .font(.headline)

                Text("Include minimized windows in the window switcher and per-tile hover previews. They render dimmed with a \"(minimized)\" label so they stand out from active windows.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var appTileClickSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("When App Is Already Active")
                        .font(.headline)

                    Spacer()

                    Picker("When App Is Already Active", selection: frontmostClickBehaviorBinding) {
                        ForEach(AppTileFrontmostClickBehavior.allCases) { behavior in
                            Text(frontmostClickBehaviorTitle(behavior)).tag(behavior)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }

                Text("Choose what happens when you click the tile of an app that already has the focus. Clicking idle apps always launches, focuses, or restores their last minimized window.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var widgetsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Show Expanded Preview on Hover", isOn: $preferences.enablesWidgetHoverPreview)
                    .font(.headline)

                Text("When enabled, hovering an expandable widget tile shows a larger preview in a separate window. Turn this off to keep widgets at their pinned size.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                Text("Apply To Sizes")
                    .font(.headline)

                // `.four` is theme-only; skip it in the user-facing
                // hover-preview span toggles.
                ForEach(TileSpan.allCases.filter { $0 != .four }) { span in
                    Toggle(spanTitle(for: span), isOn: spanBinding(for: span))
                }

                Text("Choose which tile sizes trigger the expanded preview. Widgets pinned at other sizes stay at their pinned size on hover.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .disabled(!preferences.enablesWidgetHoverPreview)

            VStack(alignment: .leading, spacing: 8) {
                Text("Hover Preview Delay")
                    .font(.headline)

                HStack {
                    Slider(value: $preferences.widgetHoverPreviewDelay, in: 0...2, step: 0.05) {
                        Text("Hover Preview Delay")
                    }
                    .labelsHidden()

                    Text(preferences.widgetHoverPreviewDelay == 0
                        ? "Off"
                        : "\(String(format: "%.2f", preferences.widgetHoverPreviewDelay)) s")
                        .foregroundStyle(.secondary)
                        .frame(width: 56, alignment: .trailing)
                }

                Text("Time the cursor must rest on a widget before its expanded preview window appears. Set to zero for an immediate preview.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .disabled(!preferences.enablesWidgetHoverPreview)
        }
    }

    @ViewBuilder
    private var launchSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Open at Login", isOn: $preferences.opensAtLogin)
                    .font(.headline)

                Text("Registers Docky as a login item so it starts automatically after you sign in.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var systemDockSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Hide System Dock", isOn: $preferences.hidesSystemDock)
                    .font(.headline)

                Text("Forces the macOS Dock to autohide with a long delay, disables bouncing and launch animations, and keeps the system Dock aligned with Docky's explicit edge selection while this stays on. Docky snapshots your current Dock settings first and restores them when you turn this off or quit Docky. This no longer affects Docky's own autohide delay.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button("Restore System Dock") {
                    preferences.hidesSystemDock = false
                }
                .disabled(!preferences.hidesSystemDock)
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var appFoldersSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Shows Grouped Opened Apps In Dock", isOn: $preferences.showsGroupedOpenedAppsInDock)
                    .font(.headline)

                Text("Shows running apps from an app folder immediately to the right of that folder, and lets the folder reflect how many grouped apps are open.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Shows Grouping Backdrop", isOn: $preferences.showsGroupedOpenedAppsBackdrop)
                    .font(.headline)
                    .disabled(!preferences.showsGroupedOpenedAppsInDock)

                Text("Draws a rounded backdrop around the folder tile and its grouped opened apps. Turn off to keep the grouping without the visual halo.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Icon Size in Opened Folders")
                        .font(.headline)

                    Spacer()

                    Text("\(Int(preferences.appFolderIconSize)) pt")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                Slider(value: $preferences.appFolderIconSize, in: 56...128, step: 1)

                Text("Size of the app icons in an opened app folder. The folder window grows and shrinks with it. Default is 96 pt.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Show App Names in Opened Folders", isOn: $preferences.showsAppFolderLabels)
                    .font(.headline)

                Text("Shows each app's name below its icon. Rows get a little taller to fit the name; icons keep their size.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
        }
    }

    private func spanTitle(for span: TileSpan) -> String {
        switch span {
        case .one: "Small"
        case .two: "Medium"
        case .three: "Large"
        case .four: "Extra Large"
        }
    }

    private var frontmostClickBehaviorBinding: Binding<AppTileFrontmostClickBehavior> {
        Binding(
            get: { preferences.appTileFrontmostClickBehavior },
            set: { newValue in
                preferences.appTileFrontmostClickBehavior = newValue
            }
        )
    }

    private func frontmostClickBehaviorTitle(_ behavior: AppTileFrontmostClickBehavior) -> String {
        behavior.title
    }

    private func spanBinding(for span: TileSpan) -> Binding<Bool> {
        Binding(
            get: { preferences.widgetHoverPreviewSpans.contains(span) },
            set: { isOn in
                var spans = preferences.widgetHoverPreviewSpans
                if isOn {
                    spans.insert(span)
                } else {
                    spans.remove(span)
                }
                preferences.widgetHoverPreviewSpans = spans
            }
        )
    }
}
