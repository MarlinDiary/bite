import SwiftUI
import BiteKit
#if canImport(UIKit)
import UIKit

typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
#else
import AppKit

typealias PlatformFont = NSFont
typealias PlatformColor = NSColor

nonisolated extension NSFont {
    /// A row of text in the font, as UIKit's `lineHeight` gives it.
    var lineHeight: CGFloat {
        ceil(ascender - descender + leading)
    }
}
#endif

nonisolated extension PlatformColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    /// `light` in light appearance and `dark` in dark, as the widget is shown. A watch is always dark.
    /// With Increase Contrast on, the contrasting ones, if any.
    static func adaptive(light: UInt32, dark: UInt32, contrastingLight: UInt32? = nil, contrastingDark: UInt32? = nil) -> PlatformColor {
        #if os(watchOS)
        UIColor(hex: dark)
        #elseif canImport(UIKit)
        UIColor { traits in
            let isHigh = traits.accessibilityContrast == .high
            return traits.userInterfaceStyle == .dark
                ? UIColor(hex: isHigh ? contrastingDark ?? dark : dark)
                : UIColor(hex: isHigh ? contrastingLight ?? light : light)
        }
        #else
        NSColor(name: nil) { appearance in
            let isHigh = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(hex: isHigh ? contrastingDark ?? dark : dark)
                : NSColor(hex: isHigh ? contrastingLight ?? light : light)
        }
        #endif
    }
}

extension Color {
    init(platform color: PlatformColor) {
        #if canImport(UIKit)
        self.init(uiColor: color)
        #else
        self.init(nsColor: color)
        #endif
    }
}

extension DotColor {
    /// The colour, in light appearance or dark, deeper with Increase Contrast on (see
    /// `contrastingLight`).
    var color: Color {
        Color(platform: .adaptive(light: light, dark: dark, contrastingLight: contrastingLight, contrastingDark: contrastingDark))
    }

    /// The colour a page is washed with: always the one drawn (see `contrastingLight`).
    var washColor: Color {
        Color(platform: .adaptive(light: light, dark: dark))
    }

    /// The colour made lighter or darker by `delta` in OKLab, in light appearance or dark.
    func shade(_ delta: Double) -> Color {
        Color(platform: .adaptive(light: ColorMath.adjustingLightness(light, by: delta),
                                  dark: ColorMath.adjustingLightness(dark, by: delta)))
    }
}
