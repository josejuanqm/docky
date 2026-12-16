//
//  RemindersWidgetTileView.swift
//  Docky
//

import AppKit
import SwiftUI

struct RemindersWidgetTileView: View {
    @Environment(\.widgetTextScale) private var textScale

    let tile: WidgetTile
    let cornerRadius: CGFloat
    let renderedSpan: TileSpan
    let isWithinStack: Bool
    var isExpanded: Bool = false
    var isExpandedPreviewOpen: Bool = false

    @ObservedObject private var reminders = RemindersService.shared

    var body: some View {
        #if DEBUG
        let _ = Self._printChanges()
        #endif

        TimelineView(.periodic(from: .now, by: 60)) { context in
            GeometryReader { proxy in
                let layout = layout(in: proxy.size)

                ZStack {
                    Color(nsColor: backgroundTintColor)
                        .dockyGlassBorder(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))

                    if !isWithinStack {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                    }

                    content(layout: layout, now: context.date)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task {
            reminders.ensureFreshReminders()
        }
    }

    @ViewBuilder
    private func content(layout: LayoutMetrics, now: Date) -> some View {
        if reminders.permissionStatus != .granted {
            WidgetPermissionCTAView(
                permission: .reminders,
                status: reminders.permissionStatus,
                renderedSpan: renderedSpan,
                isExpanded: isExpanded
            )
        } else if let nextItem = reminders.snapshot?.primaryItem {
            switch renderedSpan {
            case .one:
                oneUp(item: nextItem, layout: layout, now: now)
            case .two:
                twoUp(item: nextItem, layout: layout, now: now)
            case .three, .four:
                threeUp(item: nextItem, layout: layout, now: now)
            }
        } else {
            emptyState(layout: layout)
        }
    }

    private func oneUp(item: ReminderItemSnapshot, layout: LayoutMetrics, now: Date) -> some View {
        VStack(spacing: layout.stackSpacing) {
            Text("UP NEXT")
                .font(.system(size: layout.captionFontSize, weight: .semibold))
                .foregroundStyle(Color.primary.opacity(0.72))

            Text(nextUpBadgeText(for: item, now: now))
                .font(.system(size: layout.prominentFontSize, weight: .bold, design: .rounded))
                .foregroundStyle(Color.primary.opacity(0.98))
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Text(item.title)
                .font(.system(size: layout.detailFontSize, weight: .medium))
                .foregroundStyle(Color.primary.opacity(0.68))
                .lineLimit(1)
        }
        .padding(layout.contentPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func twoUp(item: ReminderItemSnapshot, layout: LayoutMetrics, now: Date) -> some View {
        HStack(spacing: layout.contentGap) {
            accent(item: item, layout: layout, now: now)

            VStack(alignment: .leading, spacing: layout.stackSpacing) {
                Text("UP NEXT")
                    .font(.system(size: layout.captionFontSize, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.72))

                Text(item.title)
                    .font(.system(size: layout.titleFontSize, weight: .bold))
                    .foregroundStyle(Color.primary.opacity(0.98))
                    .lineLimit(2)

                Text(reminderDetailLine(for: item, now: now))
                    .font(.system(size: layout.detailFontSize, weight: .medium))
                    .foregroundStyle(Color.primary.opacity(0.82))
                    .lineLimit(2)
            }

            Spacer(minLength: 0)
        }
        .padding(layout.contentPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func threeUp(item: ReminderItemSnapshot, layout: LayoutMetrics, now: Date) -> some View {
        HStack(spacing: layout.contentGap) {
            accent(item: item, layout: layout, now: now)

            VStack(alignment: .leading, spacing: layout.stackSpacing) {
                Text("UP NEXT")
                    .font(.system(size: layout.captionFontSize, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.72))

                Text(item.title)
                    .font(.system(size: layout.titleFontSize, weight: .bold))
                    .foregroundStyle(Color.primary.opacity(0.98))
                    .lineLimit(2)

                Text(detailedDueLine(for: item, now: now))
                    .font(.system(size: layout.detailFontSize, weight: .medium))
                    .foregroundStyle(Color.primary.opacity(0.82))
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(layout.contentPadding)
        .padding(.horizontal, (cornerRadius - layout.contentPadding) / 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    /// Drops the icon (or spinner) when larger widget text no longer
    /// leaves room for it, so the message itself stays readable.
    private func emptyState(layout: LayoutMetrics) -> some View {
        ViewThatFits(in: .vertical) {
            emptyStateStack(layout: layout, showsIcon: true)
            emptyStateStack(layout: layout, showsIcon: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func emptyStateStack(layout: LayoutMetrics, showsIcon: Bool) -> some View {
        VStack(alignment: .center, spacing: layout.stackSpacing) {
            if showsIcon {
                if reminders.isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Color.primary.opacity(0.92))
                } else {
                    Image(systemName: reminders.lastErrorDescription == nil ? "checklist.checked" : "checklist.unchecked")
                        .font(.system(size: layout.emptyIconSize, weight: .semibold))
                        .foregroundStyle(Color.primary.opacity(0.9))
                }
            }

            Text(emptyTitle)
                .font(.system(size: layout.titleFontSize, weight: .semibold))
                .foregroundStyle(Color.primary.opacity(0.96))
                .multilineTextAlignment(.center)
                .lineLimit(2)

            if renderedSpan != .one, let detail = emptyDetail {
                Text(detail)
                    .font(.system(size: layout.detailFontSize))
                    .foregroundStyle(Color.primary.opacity(0.68))
                    .multilineTextAlignment(.center)
                    .lineLimit(renderedSpan == .two ? 2 : 3)
            }
        }
        .padding(layout.contentPadding)
    }

    private func accent(item: ReminderItemSnapshot, layout: LayoutMetrics, now: Date) -> some View {
        RoundedRectangle(cornerRadius: layout.accentWidth / 2, style: .continuous)
            .fill(Color(nsColor: accentColor(for: item, now: now)).opacity(0.96))
            .frame(width: layout.accentWidth)
    }

    private func layout(in size: CGSize) -> LayoutMetrics {
        let width = max(size.width, 1)
        let height = max(size.height, 1)
        let minSide = min(width, height)
        let contentPadding = min(minSide * 0.12, minSide * 0.18)
        let contentGap = min(minSide * 0.1, minSide * 0.18)
        let stackSpacing = min(minSide * 0.05, minSide * 0.1)

        return LayoutMetrics(
            contentPadding: contentPadding,
            contentGap: contentGap,
            stackSpacing: stackSpacing,
            accentWidth: min(minSide * 0.09, 10),
            captionFontSize: min(minSide * 0.1, 11) * textScale,
            titleFontSize: min(minSide * 0.17, renderedSpan == .one ? 14 : 16) * textScale,
            prominentFontSize: min(minSide * 0.27, 26) * textScale,
            detailFontSize: min(minSide * 0.12, 13) * textScale,
            emptyIconSize: min(minSide * 0.28, 28)
        )
    }

    private var backgroundTintColor: NSColor {
        let tint = reminders.snapshot?.primaryItem.map { accentColor(for: $0, now: Date()) } ?? .systemYellow

        return NSColor.windowBackgroundColor.blended(withFraction: 0.18, of: tint) ?? .windowBackgroundColor
    }

    private var emptyTitle: String {
        if reminders.isLoading {
            return String(localized: "Loading Reminders")
        }

        if reminders.lastErrorDescription != nil {
            return String(localized: "Reminders Unavailable")
        }

        return String(localized: "All Clear")
    }

    private var emptyDetail: String? {
        if let lastErrorDescription = reminders.lastErrorDescription {
            return lastErrorDescription
        }

        return String(localized: "No incomplete reminders right now.")
    }

    private func nextUpBadgeText(for item: ReminderItemSnapshot, now: Date) -> String {
        switch item.timingCategory(relativeTo: now) {
        case .overdue:
            return String(localized: "Overdue")
        case .today, .upcoming:
            if let dueDate = item.dueDate {
                return compactDueLabel(for: item, dueDate: dueDate, now: now)
            }
            return String(localized: "TO DO")
        case .unscheduled:
            return String(localized: "TO DO")
        }
    }

    private func reminderDetailLine(for item: ReminderItemSnapshot, now: Date) -> String {
        let dueLine = detailedDueLine(for: item, now: now)
        guard !item.listTitle.isEmpty else {
            return dueLine
        }

        switch item.timingCategory(relativeTo: now) {
        case .unscheduled:
            return item.listTitle
        default:
            return "\(dueLine) • \(item.listTitle)"
        }
    }

    private func detailedDueLine(for item: ReminderItemSnapshot, now: Date) -> String {
        guard let dueDate = item.dueDate else {
            return String(localized: "No due date")
        }

        var list = ""
        if !item.listTitle.isEmpty {
            list = String(localized: " in \(item.listTitle)")
        }

        switch item.timingCategory(relativeTo: now) {
        case .overdue:
            return item.hasDueTime && Calendar.autoupdatingCurrent.isDate(dueDate, inSameDayAs: now)
                ? String(localized: "Overdue • \(timeFormatter.string(from: dueDate))\(list)")
                : String(localized: "Overdue • \(dayLabel(for: item, dueDate: dueDate, now: now))\(list)")
        case .today:
            return item.hasDueTime ? timeFormatter.string(from: dueDate) : String(localized: "Today\(list)")
        case .upcoming:
            return dayLabel(for: item, dueDate: dueDate, now: now) + list
        case .unscheduled:
            return String(localized: "No due date\(list)")
        }
    }

    private func compactDueLabel(for item: ReminderItemSnapshot, dueDate: Date, now: Date) -> String {
        let calendar = Calendar.autoupdatingCurrent

        if item.hasDueTime && calendar.isDate(dueDate, inSameDayAs: now) {
            return timeFormatter.string(from: dueDate).uppercased()
        }

        if calendar.isDateInToday(dueDate) {
            return String(localized: "Today")
        }

        if calendar.isDateInTomorrow(dueDate) {
            return String(localized: "Tomorrow")
        }

        return compactDayFormatter.string(from: dueDate).uppercased()
    }

    private func dayLabel(for item: ReminderItemSnapshot, dueDate: Date, now: Date) -> String {
        let calendar = Calendar.autoupdatingCurrent

        if calendar.isDateInToday(dueDate) {
            return item.hasDueTime ? timeFormatter.string(from: dueDate) : String(localized: "Today")
        }

        if calendar.isDateInTomorrow(dueDate) {
            return item.hasDueTime ? String(localized: "Tomorrow \(timeFormatter.string(from: dueDate))") : String(localized: "Tomorrow")
        }

        if calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: dueDate)).day ?? 0 < 7 {
            return item.hasDueTime
                ? "\(weekdayFormatter.string(from: dueDate)) \(timeFormatter.string(from: dueDate))"
                : weekdayFormatter.string(from: dueDate)
        }

        return item.hasDueTime
            ? shortDateTimeFormatter.string(from: dueDate)
            : shortDateFormatter.string(from: dueDate)
    }

    private func accentColor(for snapshot: RemindersSnapshot, now: Date) -> NSColor {
        guard let primaryItem = snapshot.primaryItem else {
            return .systemYellow
        }

        return accentColor(for: primaryItem, now: now)
    }

    private func accentColor(for item: ReminderItemSnapshot, now: Date) -> NSColor {
        switch item.timingCategory(relativeTo: now) {
        case .overdue:
            .systemRed
        case .today:
            .systemOrange
        case .upcoming:
            .systemYellow
        case .unscheduled:
            .secondaryLabelColor
        }
    }

    private var timeFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }

    private var shortDateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.setLocalizedDateFormatFromTemplate("MMM d")
        return formatter
    }

    private var shortDateTimeFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.setLocalizedDateFormatFromTemplate("MMM d j:mm")
        return formatter
    }

    private var weekdayFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.setLocalizedDateFormatFromTemplate("EEE")
        return formatter
    }

    private var compactDayFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.setLocalizedDateFormatFromTemplate("EEE")
        return formatter
    }
}

private struct LayoutMetrics {
    let contentPadding: CGFloat
    let contentGap: CGFloat
    let stackSpacing: CGFloat
    let accentWidth: CGFloat
    let captionFontSize: CGFloat
    let titleFontSize: CGFloat
    let prominentFontSize: CGFloat
    let detailFontSize: CGFloat
    let emptyIconSize: CGFloat
}
