//
//  BatteriesWidgetSettingsContent.swift
//  Docky
//

import SwiftUI

enum BatteriesWidgetSettings {
    /// `.string` raw value of `RingCenter`; absent = `.deviceIcon`.
    static let ringCenterKey = "batteries.ringCenter"

    /// What sits inside each battery ring.
    enum RingCenter: String, CaseIterable {
        /// Device glyph in the ring, percentage under it.
        case deviceIcon
        /// Percentage in a larger ring; the device glyph moves under it
        /// only when several devices show.
        case percentage

        var title: String {
            switch self {
            case .deviceIcon: String(localized: "Device Icon")
            case .percentage: String(localized: "Percentage")
            }
        }
    }

    static func ringCenter(for settings: WidgetSettings) -> RingCenter {
        settings.string(ringCenterKey).flatMap(RingCenter.init(rawValue:)) ?? .deviceIcon
    }
}

struct BatteriesWidgetSettingsContent: View {
    let tileID: String

    @State private var ringCenter: String

    init(tileID: String) {
        self.tileID = tileID
        let settings = TileStore.shared.widgetSettings(tileID: tileID) ?? [:]
        _ringCenter = State(initialValue: BatteriesWidgetSettings.ringCenter(for: settings).rawValue)
    }

    var body: some View {
        WidgetSettingsPicker(
            title: String(localized: "Inside the Ring"),
            options: BatteriesWidgetSettings.RingCenter.allCases.map {
                WidgetSettingsField.Option(value: $0.rawValue, label: $0.title)
            },
            selection: Binding(
                get: { ringCenter },
                set: { newValue in
                    ringCenter = newValue
                    TileStore.shared.setWidgetSetting(
                        tileID: tileID,
                        key: BatteriesWidgetSettings.ringCenterKey,
                        value: newValue == BatteriesWidgetSettings.RingCenter.deviceIcon.rawValue ? nil : .string(newValue)
                    )
                }
            )
        )
    }
}
