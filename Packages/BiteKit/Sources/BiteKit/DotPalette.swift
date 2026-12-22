import Foundation

/// A dot's colour, as sRGB hex for light and dark appearance.
public struct DotColor: Sendable, Hashable {
    public let name: String
    public let light: UInt32
    public let dark: UInt32
}

public enum DotPalette {
    /// Earthy, slightly muted tones that read as one set rather than a rainbow. In order they
    /// go once round the colour wheel, from yellow through red and blue back to green.
    public static let colors: [DotColor] = [
        DotColor(name: "Yellow", light: 0xD9A21B, dark: 0xF0C041),
        DotColor(name: "Orange", light: 0xDD7B2C, dark: 0xF29A4E),
        DotColor(name: "Red", light: 0xD4523F, dark: 0xEE735F),
        DotColor(name: "Purple", light: 0x8C5BB6, dark: 0xB083DB),
        DotColor(name: "Blue", light: 0x4A6FC4, dark: 0x7394E6),
        DotColor(name: "Teal", light: 0x2E8F8C, dark: 0x4FB5B1),
        DotColor(name: "Green", light: 0x5E9E4A, dark: 0x7FBF69),
    ]

    /// The neutral grey a dot shows while it's empty. Lighter than the colours so empty dots recede.
    public static let empty = DotColor(name: "Empty", light: 0xBEBEC2, dark: 0x5E5E62)

    public static var count: Int { colors.count }
}

extension DotColor {
    /// The colour's name in the language Bite is shown in. `name` stays as it is, English, as it
    /// names Bite's pictures and icons too.
    public var localizedName: String {
        Bundle.module.localizedString(forKey: name, value: name, table: nil)
    }

    /// What a page with no title of its own is called: "Yellow Dot".
    public var pageName: String {
        String(format: String(localized: "%@ Dot", bundle: .module), localizedName)
    }

    /// The colour for marks and text on its page, a caret or a link, when the person has asked
    /// for more contrast: in light appearance darkened, in dark lightened, as far as it takes to
    /// stand 4.5:1 apart from the page washed with it, as text must. As drawn, Yellow stood only
    /// 2.2:1 apart from its own page. Otherwise the colours stay as they are.
    public var contrastingLight: UInt32 {
        ContrastingInk.light[light] ?? ContrastingInk.standingOut(light, isDark: false)
    }

    public var contrastingDark: UInt32 {
        ContrastingInk.dark[dark] ?? ContrastingInk.standingOut(dark, isDark: true)
    }
}

/// The colours that stand apart enough, worked out once for the palette's.
private enum ContrastingInk {
    static let light = Dictionary(DotPalette.colors.map { ($0.light, standingOut($0.light, isDark: false)) }, uniquingKeysWith: { a, _ in a })
    static let dark = Dictionary(DotPalette.colors.map { ($0.dark, standingOut($0.dark, isDark: true)) }, uniquingKeysWith: { a, _ in a })

    /// Against the page as it's washed with the colour: as `PageTint` washes it, over white, or
    /// in dark appearance black.
    static func standingOut(_ hex: UInt32, isDark: Bool) -> UInt32 {
        let page = ColorMath.laying(hex, at: isDark ? 0.09 : 0.08, over: isDark ? 0x000000 : 0xFFFFFF)
        return ColorMath.standingOut(hex, from: page, by: 4.5)
    }
}
