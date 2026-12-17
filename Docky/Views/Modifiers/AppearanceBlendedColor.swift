//
//  AppearanceBlendedColor.swift
//  Docky
//
//  `NSColor.blended(withFraction:of:)` on a dynamic system color (e.g.
//  `windowBackgroundColor`) resolves it against `NSAppearance.current` at
//  call time and returns a fixed color. Inside SwiftUI updates that
//  current appearance isn't reliably the view's, so the same blend came
//  out light or dark depending on what triggered the redraw, and the
//  dock flickered between the two in Dark Mode.
//

import AppKit
import SwiftUI

extension NSColor {
    /// `base` blended with `other`, both resolved for `appearance`.
    static func blending(
        _ base: NSColor,
        fraction: CGFloat,
        of other: NSColor,
        in appearance: NSAppearance
    ) -> NSColor {
        var result = base
        appearance.performAsCurrentDrawingAppearance {
            let resolvedBase = base.usingColorSpace(.sRGB) ?? base
            let resolvedOther = other.usingColorSpace(.sRGB) ?? other
            result = resolvedBase.blended(withFraction: fraction, of: resolvedOther) ?? resolvedBase
        }
        return result
    }

    /// A dynamic blend: resolved for whichever appearance draws it.
    static func dynamicBlend(_ base: NSColor, fraction: CGFloat, of other: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            blending(base, fraction: fraction, of: other, in: appearance)
        }
    }
}

extension ColorScheme {
    var nsAppearance: NSAppearance {
        NSAppearance(named: self == .dark ? .darkAqua : .aqua) ?? NSAppearance.currentDrawing()
    }
}
