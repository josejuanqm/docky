//
//  WidgetPermissionCTAView.swift
//  Docky
//

import SwiftUI

/// Call-to-action shown in place of a widget's content while its underlying
/// permission is missing. Widget-tied permissions (calendar, reminders,
/// location) are never requested automatically on render. The OS prompt
/// fires only when the user taps this view's button. Only the button is
/// interactive; the rest of the tile stays inert.
///
/// The layout adapts to the available size: at 1-up / thumbnail scale it
/// collapses to icon + button, and at wider spans (or when expanded) it also
/// shows a one-line reason.
struct WidgetPermissionCTAView: View {
    let permission: Permission
    /// Either `.notDetermined` (button fires the OS prompt) or `.denied`
    /// (macOS won't re-prompt, so the button deep-links to System Settings).
    let status: PermissionStatus
    let renderedSpan: TileSpan
    var isExpanded: Bool = false
    /// Foreground colour for the icon/text. Weather draws on a coloured
    /// gradient (white); calendar/reminders draw on the window background
    /// (primary).
    var foreground: Color = .primary

    @ObservedObject private var permissions = PermissionsService.shared
    @Environment(\.widgetTextScale) private var textScale

    private var showsReason: Bool {
        isExpanded || renderedSpan != .one
    }

    var body: some View {
        GeometryReader { proxy in
            let minSide = max(min(proxy.size.width, proxy.size.height), 1)
            let iconSize = min(max(minSide * (isExpanded ? 0.16 : 0.24), 16), isExpanded ? 40 : 30)
            let reasonSize = min(max(minSide * 0.11, 10), 14) * textScale
            let spacing = min(max(minSide * 0.06, 4), 12)

            // Larger widget text can outgrow the tile. Step down until it
            // fits: drop the icon, then shorten the reason, then show only
            // the button so access can always be granted.
            ViewThatFits(in: .vertical) {
                stack(iconSize: iconSize, reasonSize: reasonSize, spacing: spacing, showsIcon: true, reasonLines: 2)
                stack(iconSize: iconSize, reasonSize: reasonSize, spacing: spacing, showsIcon: false, reasonLines: 2)
                stack(iconSize: iconSize, reasonSize: reasonSize, spacing: spacing, showsIcon: false, reasonLines: 1)
                stack(iconSize: iconSize, reasonSize: reasonSize, spacing: spacing, showsIcon: false, reasonLines: 0)
            }
            .padding(min(max(minSide * 0.1, 8), 20))
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    private func stack(
        iconSize: CGFloat,
        reasonSize: CGFloat,
        spacing: CGFloat,
        showsIcon: Bool,
        reasonLines: Int
    ) -> some View {
        VStack(spacing: spacing) {
            if showsIcon {
                Image(systemName: iconName)
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundStyle(foreground.opacity(0.92))
                    .symbolRenderingMode(.hierarchical)
            }

            if showsReason, reasonLines > 0 {
                Text(reasonText)
                    .font(.system(size: reasonSize, weight: .medium))
                    .foregroundStyle(foreground.opacity(0.72))
                    .multilineTextAlignment(.center)
                    .lineLimit(reasonLines)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                performAction()
            } label: {
                Text(buttonTitle)
                    .font(.system(size: reasonSize, weight: .semibold))
                    .foregroundStyle(foreground.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, reasonSize * 0.9)
                    .padding(.vertical, reasonSize * 0.5)
                    .background(
                        Capsule().fill(foreground.opacity(0.16))
                    )
            }
            .buttonStyle(.plain)
        }
    }

    private func performAction() {
        switch status {
        case .denied:
            permissions.openSystemSettings(for: permission)
        case .notDetermined, .granted:
            Task {
                _ = await permissions.requestPermission(for: permission)
            }
        }
    }

    private var buttonTitle: String {
        switch status {
        case .denied:
            return String(localized: "Open Settings")
        case .notDetermined, .granted:
            return enableTitle
        }
    }

    private var enableTitle: String {
        switch permission {
        case .location: return String(localized: "Enable Location")
        case .calendar: return String(localized: "Enable Calendar")
        case .reminders: return String(localized: "Enable Reminders")
        default: return String(localized: "Enable Access")
        }
    }

    private var reasonText: String {
        switch permission {
        case .location: return String(localized: "Show local weather in the dock.")
        case .calendar: return String(localized: "Show your upcoming events.")
        case .reminders: return String(localized: "Show your open tasks.")
        default: return permission.explanation
        }
    }

    private var iconName: String {
        switch permission {
        case .location: return "location.fill"
        case .calendar: return "calendar"
        case .reminders: return "checklist"
        default: return "lock.fill"
        }
    }
}
