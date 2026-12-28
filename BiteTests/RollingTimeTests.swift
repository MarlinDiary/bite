import CoreText
import SwiftUI
import Testing
import UIKit
@testable import Bite

/// The time that rolls in the Dynamic Island and on the Lock Screen (see `RollingTime`). The system
/// runs it there, which no test sees: here's what its fonts make of every time there is.
@MainActor
struct RollingTimeTests {
    enum Place: CaseIterable {
        case narrowIsland, island, openedIsland, card, openedIslandInLargerText, cardInLargerText

        var type: RollingType {
            switch self {
            case .narrowIsland: .narrow
            case .island: RollingType(size: 15, scale: 3)
            case .openedIsland: RollingType(size: 17, scale: 3)
            case .card: RollingType(size: 15, alignment: .leading, scale: 3)
            case .openedIslandInLargerText: RollingType(size: 19, scale: 3)
            case .cardInLargerText: RollingType(size: 21, alignment: .leading, scale: 3)
            }
        }
    }

    init() {
        Self.registered
    }

    /// Well into each second of an hour, every digit is its own, and always the same one.
    @Test(arguments: Place.allCases)
    func everySecondComesToRest(_ place: Place) throws {
        let type = place.type
        let font = try Self.font(type)
        var signs: [String: CGGlyph] = [:]
        for second in 0...3600 {
            let read = Array(Self.read(second))
            let seen = Self.seen(Self.time(second, 84, type), font)
            #expect(seen.map(\.glyph) == Self.seen(Self.time(second, 99, type), font).map(\.glyph))
            try #require(seen.count == read.count, "\(second) seconds")
            for (sign, there) in zip(read, seen) {
                // From ten minutes on they may be smaller.
                let kind = "\(sign)\(second < 600)"
                #expect(signs[kind, default: there.glyph] == there.glyph, "\(sign), \(second) seconds")
                signs[kind] = there.glyph
            }
            #expect(zip(seen, seen.dropFirst()).allSatisfy { $0.x < $1.x })
        }
        #expect(Set(signs.filter { $0.key.hasSuffix("true") }.values).count == 11)
        #expect(Set(signs.filter { $0.key.hasSuffix("false") }.values).count == 11)
    }

    /// From one hundredth to the next no more changes than in any other roll, wherever it is: neither as
    /// a second begins nor as it comes to rest, nor where ten minutes put everything somewhere else.
    @Test(arguments: Place.allCases)
    func nothingJumps(_ place: Place) throws {
        let type = place.type
        for second in [1, 10, 13, 60, 600, 754, 1200, 3600] {
            var last = try Self.picture(second - 1, 99, type)
            for hundredth in 0..<100 {
                let now = try Self.picture(second, hundredth, type)
                #expect(Self.difference(now, last) < 0.4, "\(second) seconds and \(hundredth)")
                last = now
            }
        }
    }

    /// A recording begins with nothing before it to roll away.
    @Test(arguments: Place.allCases)
    func itBeginsStandingStill(_ place: Place) throws {
        let type = place.type
        let font = try Self.font(type)
        let rest = Self.seen(Self.time(0, 99, type), font).map(\.glyph)
        #expect(rest.count == 4)
        for hundredth in 0..<100 {
            #expect(Self.seen(Self.time(0, hundredth, type), font).map(\.glyph) == rest)
        }
    }

    /// One place after another, from the left, and none that stays as it is: minutes, colon, tens, ones.
    @Test func thePlacesTakeTurns() throws {
        let type = RollingType(size: 15, scale: 3)
        let font = try Self.font(type)
        func rolling(_ second: Int, _ hundredth: Int, of places: Int = 4) -> [Bool] {
            Self.glyphs(Self.time(second, hundredth, type), font).filter { $0.room > 0 }.dropLast().suffix(places).map { Self.isPicture($0.glyph, font) }
        }
        #expect(rolling(13, 5) == [false, false, false, true])
        #expect(rolling(20, 5) == [false, false, true, false])
        #expect(rolling(20, 30) == [false, false, true, true])
        #expect(rolling(60, 5) == [true, false, false, false])
        #expect(rolling(60, 14) == [true, true, true, false])
        #expect(rolling(60, 30) == [true, true, true, true])
        #expect(rolling(60, 45) == [false, true, true, true])
        #expect(rolling(1200, 2, of: 5) == [true, false, false, false, false])
        #expect(rolling(1200, 20, of: 5) == [true, true, true, true, true])
    }

    /// iPhone Duo's small island shows 29 points of it: every time there is, in the middle.
    @Test func itFitsIPhoneDuosIsland() throws {
        let type = RollingType.narrow
        let font = try Self.font(type)
        for second in 0...3600 {
            let ink = CTLineGetBoundsWithOptions(Self.line(Self.time(second, 99, type), font), .useGlyphPathBounds)
                .offsetBy(dx: type.start - type.size / 3 - type.width / 2, dy: 0)
            #expect(ink.minX >= -14.5 && ink.maxX <= 14.5, "\(second) seconds")
            #expect(abs(ink.midX) < 2)
        }
    }

    /// Paused, it's the digits it came to rest in, just where they are.
    @Test(arguments: Place.allCases)
    func itStandsStillWhereItRolled(_ place: Place) throws {
        let type = place.type
        for second in [0, 13, 284, 599, 600, 754, 2689, 3600] {
            let still = try #require(Self.picture(of: RollingTime(time: .still(Double(second) + 0.6), type: type), type, 3))
            #expect(Self.difference(try Self.picture(second, 99, type), still) == 0, "\(Self.read(second))")
        }
    }

    /// Its digits are drawn for it, but nobody should see that they aren't the system's: each is where
    /// the system's is, or a pixel beside it, and as big.
    @Test(arguments: Place.allCases)
    func theyAreLikeTheSystems(_ place: Place) throws {
        let type = place.type
        for second in [0, 13, 284, 599, 600, 754, 2689, 3600] where second < 600 || place != .narrowIsland {
            let rolled = Self.signs(in: try Self.picture(second, 99, type))
            let time = RollingTime(time: .running(since: .now.addingTimeInterval(-Double(second) - 0.3), rolls: false), type: type)
            let systems = Self.signs(in: try #require(Self.picture(of: time, type, 3)))
            try #require(rolled.count == Self.read(second).count && systems.count == rolled.count, "\(Self.read(second))")
            for (one, other) in zip(rolled, systems) {
                #expect(abs(one.minX - other.minX) <= 2 && abs(one.width - other.width) <= 2, "\(Self.read(second)): \(one), \(other)")
                #expect(abs(one.minY - other.minY) <= 1 && abs(one.height - other.height) <= 1, "\(Self.read(second)): \(one), \(other)")
            }
        }
    }

    /// Nor does anything move sideways, or give a start, as a picture of a digit gives way to the digit.
    @Test(arguments: Place.allCases)
    func itComesToRestWhereItIs(_ place: Place) throws {
        let type = place.type
        var last: CGRect?
        for hundredth in 30..<100 {
            let digit = try #require(Self.signs(in: try Self.picture(13, hundredth, type)).last)
            if let last {
                #expect(abs(digit.midX - last.midX) <= 0.5 && abs(digit.maxY - last.maxY) <= 1, "\(hundredth) hundredths")
            }
            last = digit
        }
    }

    /// Wherever the reader is from. The system writes a running time as their region does: 0,000:13.70,
    /// 000:13,70, and in digits of its own.
    @Test(arguments: ["en_US", "de_DE", "fr_FR", "de_CH", "ar_EG", "fa_IR", "hi_IN@numbers=deva"])
    func itsTheSameInEveryRegion(_ region: String) throws {
        for place in [Place.narrowIsland, .island, .card] {
            let still = try #require(Self.picture(of: RollingTime(time: .still(13), type: place.type), place.type, 3))
            // Time goes on while it's drawn.
            let isTheSame = try (0..<5).contains { _ in
                let running = RollingTime(time: .running(since: .now.addingTimeInterval(-13.7), rolls: true), type: place.type)
                    .environment(\.locale, Locale(identifier: region))
                return Self.difference(try #require(Self.picture(of: running, place.type, 3)), still) == 0
            }
            #expect(isTheSame, "\(place)")
        }
    }

    /// The card that's shown on a watch or a Mac is made here too, but the fonts aren't there: it's in
    /// the system's digits. So it is where nothing should move.
    @Test func withoutTheFontsItsTheSystemsTime() throws {
        let type = RollingType(size: 15, scale: 2)
        func picture(_ rolls: Bool, _ scale: CGFloat) throws -> Greys {
            try #require(Self.picture(of: RollingTime(time: .running(since: .now.addingTimeInterval(-13.05), rolls: rolls), type: type), type, scale))
        }
        #expect(Self.difference(try picture(true, 3), try picture(false, 3)) > 0.01)
        if UIDevice.current.userInterfaceIdiom == .phone {
            #expect(Self.difference(try picture(true, 2), try picture(false, 2)) == 0)
        }
    }

    /// The extension that shows it has every font there is, and says so.
    @Test func theExtensionHasTheFonts() throws {
        let plugIns = try #require(Bundle.main.builtInPlugInsURL)
        let controls = try #require(Bundle(url: plugIns.appending(path: "BiteControls.appex")))
        let said = try #require(controls.object(forInfoDictionaryKey: "UIAppFonts") as? [String])
        #expect(Set(said) == Set(Self.fonts.map { $0 + ".ttf" }))
        #expect(Self.fonts.allSatisfy { controls.url(forResource: $0, withExtension: "ttf") != nil })
    }

    private static let fonts = [RollingType.Rolling.narrow, .small, .large, .any].map(\.font)

    private static let registered: Void = {
        for font in fonts {
            guard let url = Bundle(for: Marker.self).url(forResource: font, withExtension: "ttf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }()

    private static func font(_ type: RollingType) throws -> CTFont {
        let font = CTFontCreateWithName(type.rolling.font as CFString, type.size, nil)
        try #require(CTFontCopyPostScriptName(font) as String == type.rolling.font)
        return font
    }

    /// As the system writes it for the fonts.
    private static func time(_ second: Int, _ hundredth: Int, _ type: RollingType) -> String {
        type.format.format(.milliseconds(second * 1000 + hundredth * 10))
    }

    /// As it's read.
    private static func read(_ second: Int) -> String {
        String(format: "%d:%02d", second / 60, second % 60)
    }

    private static func line(_ text: String, _ font: CTFont) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.init(kCTFontAttributeName as String): font]))
    }

    private static func glyphs(_ text: String, _ font: CTFont) -> [(glyph: CGGlyph, x: CGFloat, room: CGFloat)] {
        (CTLineGetGlyphRuns(line(text, font)) as? [CTRun] ?? []).flatMap { run in
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count), places = [CGPoint](repeating: .zero, count: count)
            var rooms = [CGSize](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetPositions(run, CFRange(), &places)
            CTRunGetAdvances(run, CFRange(), &rooms)
            return (0..<count).map { (glyphs[$0], places[$0].x, rooms[$0].width) }
        }
    }

    /// Or nothing. A digit that's all there has an outline.
    private static func isPicture(_ glyph: CGGlyph, _ font: CTFont) -> Bool {
        CTFontCreatePathForGlyph(font, glyph, nil)?.isEmpty ?? true
    }

    private static func seen(_ text: String, _ font: CTFont) -> [(glyph: CGGlyph, x: CGFloat, room: CGFloat)] {
        glyphs(text, font).filter { !isPicture($0.glyph, font) }
    }

    private struct Greys {
        var greys: [UInt8]
        let across: Int
    }

    /// How much of the ink is somewhere else.
    private static func difference(_ one: Greys, _ other: Greys) -> Double {
        let ink = max(1, other.greys.reduce(0) { $0 + Int($1) })
        return Double(zip(one.greys, other.greys).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(ink)
    }

    /// Where its digits and its colon are, in pixels, from left to right.
    private static func signs(in picture: Greys) -> [CGRect] {
        let rows = picture.greys.count / picture.across
        var signs: [CGRect] = [], sign = CGRect.null
        for x in 0..<picture.across {
            let inked = (0..<rows).filter { picture.greys[$0 * picture.across + x] > 127 }
            if let top = inked.first, let bottom = inked.last {
                sign = sign.union(CGRect(x: x, y: top, width: 1, height: bottom - top + 1))
            } else if !sign.isNull {
                signs.append(sign)
                sign = .null
            }
        }
        return signs
    }

    private static func picture(_ second: Int, _ hundredth: Int, _ type: RollingType) throws -> Greys {
        let rolled = Text(verbatim: "0:00")
            .font(Font(type.font))
            .hidden()
            .frame(width: type.width)
            .overlay(alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline)) {
                RollingDigits(time: Text(verbatim: time(second, hundredth, type)), type: type)
                    .alignmentGuide(.firstTextBaseline) { _ in type.baseline }
            }
        return try #require(picture(of: rolled, type, 3))
    }

    /// As white on black, in greys, the line it stands on where it is in the island: on a whole pixel.
    private static func picture(of view: some View, _ type: RollingType, _ scale: CGFloat) -> Greys? {
        let edge = type.size
        let renderer = ImageRenderer(content: view
            .foregroundStyle(.white)
            .frame(width: type.width, height: type.baseline, alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline))
            .frame(width: type.width + 2 * edge, height: type.size * 2, alignment: .top)
            .background(.black)
            .environment(\.displayScale, scale))
        renderer.scale = scale
        guard let image = renderer.cgImage else { return nil }
        var greys = [UInt8](repeating: 0, count: image.width * image.height)
        let context = CGContext(data: &greys, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Greys(greys: greys, across: image.width)
    }

    private final class Marker {}
}
