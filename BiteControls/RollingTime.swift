#if os(iOS)
import CoreText
import SwiftUI
import UIKit

/// A time in round digits that change as the system's own do: the old one goes up, blurred, small and
/// faint, and the new one comes from below, one place after another (user, 2026-12-28).
struct RollingTime: View {
    enum Time: Equatable {
        /// Rolling from second to second, or, where nothing should move, its digits only swapped.
        case running(since: Date, rolls: Bool)
        case still(TimeInterval)
    }

    let time: Time
    let type: RollingType
    @Environment(\.isLuminanceReduced) private var isDimmed
    @Environment(\.displayScale) private var scale

    var body: some View {
        // The line it stands on, which is where it is whatever the time.
        Text(verbatim: "0:00")
            .font(Font(type.font))
            .lineLimit(1)
            .hidden()
            .frame(width: type.width)
            .overlay(alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline)) {
                // What's read out, and what there is wherever nothing rolls: on a dimmed screen, 0:––.
                if rolling == nil {
                    written
                } else {
                    written.foregroundStyle(.clear)
                }
            }
            .overlay(alignment: Alignment(horizontal: .leading, vertical: .firstTextBaseline)) {
                rolling.alignmentGuide(.firstTextBaseline) { _ in type.baseline }
            }
    }

    /// As the system writes it, smaller by itself from ten minutes on where there's no room.
    private var written: some View {
        text
            .font(Font(type.font))
            .multilineTextAlignment(type.alignment)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(width: type.width, alignment: type.alignment.inFrame)
    }

    private var text: Text {
        switch time {
        case .running(let since, _):
            Text(timerInterval: since...since.addingTimeInterval(60 * 60), countsDown: false, showsHours: false)
        case .still(let seconds):
            Text(Duration.seconds(seconds), format: .time(pattern: .minuteSecond(padMinuteToLength: 1, roundFractionalSeconds: .down)))
        }
    }

    /// Only on a lit screen: while it runs the system draws it for every picture the screen shows. And
    /// only on what it's recorded on, which has the fonts. A watch or a Mac that shows what's on the
    /// phone gets a card of its own, made here too, and all of it would stay empty without them;
    /// neither has as many pixels to a point as a phone with an island.
    private var rolling: RollingDigits? {
        guard !isDimmed, scale == 3 || UIDevice.current.userInterfaceIdiom == .pad else { return nil }
        switch time {
        case .running(let since, rolls: true):
            return RollingDigits(time: Text(.durationOffset(to: since), format: type.format), type: type)
        case .running:
            return nil
        case .still(let seconds):
            // The same digits, where they were, long after the last roll.
            return RollingDigits(time: Text(verbatim: type.format.format(.seconds(seconds.rounded(.down)) + .milliseconds(990))), type: type)
        }
    }
}

/// The digits that roll.
///
/// The system runs a time by itself, to the hundredth of a second, but only ever swaps what's
/// written; what it rolls is what an app says anew, and each time Bite says anything anew, iPhone
/// Duo's small island gives a start (see `RecordingSign.begin`). So the roll is in the fonts it's
/// written in (Config/rolling-digits.py makes them): they have a picture of every digit for each
/// moment of it, and put in the one that the hundredths ask for, which aren't seen themselves.
struct RollingDigits: View {
    /// As `RollingType.format` has it: 000:13.46.
    let time: Text
    let type: RollingType

    var body: some View {
        let edge = type.size / 3, height = type.size * 2
        // The colour's here, the pictures having none.
        Rectangle()
            .fill(.foreground)
            .frame(width: type.width + 2 * edge, height: height)
            .mask(alignment: .topLeading) {
                time
                    .font(.custom(type.rolling.font, fixedSize: type.size))
                    .lineLimit(1)
                    // More room than it takes. With less, the system would end it in three dots.
                    .frame(width: type.width + 4 * edge, height: height, alignment: .topLeading)
                    // A quarter of a pixel past its place. A hair short of it, as sums come out at
                    // times, all of it would be a whole pixel off.
                    .offset(x: type.start + 0.08, y: 0.08)
            }
            .padding(.horizontal, -edge)
            // Else the system writes it as the reader's region does, whatever the format says: with a
            // comma after the thousands, or before the hundredths. The fonts only know the one way.
            .environment(\.locale, RollingType.locale)
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityHidden(true)
    }
}

/// What a rolling time is set in, and where everything is.
nonisolated struct RollingType {
    /// The digits that roll, in one of the fonts from Config/rolling-digits.py. Three are for one size
    /// each, with whole pixels of room for every digit; the last is for any other.
    struct Rolling {
        let font: String
        /// From the start of 0:00, or of 10:00, to its end, in the size.
        let width: CGFloat

        static let narrow = Rolling(font: "BiteRoll-Narrow", width: 88 / 36)
        static let small = Rolling(font: "BiteRoll-Small", width: 129 / 45)
        static let large = Rolling(font: "BiteRoll-Large", width: 146 / 51)
        static let any = Rolling(font: "BiteRoll-Any", width: 204 / 72)
    }

    let size: CGFloat
    let alignment: TextAlignment
    let rolling: Rolling
    /// Where nothing rolls: the system's round type, every digit with the same room.
    let font: UIFont
    /// The whole time, from side to side, with room for two digits of minutes.
    let width: CGFloat
    /// Where the digits that roll start in that, and what they stand on, from the top of their line.
    let start: CGFloat
    let baseline: CGFloat

    init(size: CGFloat, alignment: TextAlignment = .trailing, scale: CGFloat) {
        let rolling: Rolling = switch size * scale {
        case 45: .small
        case 51: .large
        default: .any
        }
        let time = NSAttributedString(string: "10:00", attributes: [.font: Self.font(size)])
        let widest = max(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(time), nil, nil, nil), rolling.width * size)
        // An even number of pixels, so that the middle is between two, as that of what it's in.
        self.init(size: size, alignment: alignment, rolling: rolling, width: (widest * scale / 2 - 0.001).rounded(.up) * 2 / scale)
    }

    /// Where there's little room: in iPhone Duo's small island, upright, and in a phone's on its side,
    /// which show 29 points of it. In digits of 12 points, and of 9.5 from ten minutes on, a little
    /// stronger, it takes 28 at 44:44, the widest there is.
    static let narrow = RollingType(size: 12, alignment: .center, rolling: .narrow, width: 30)

    private init(size: CGFloat, alignment: TextAlignment, rolling: Rolling, width: CGFloat) {
        self.size = size
        self.alignment = alignment
        self.rolling = rolling
        self.width = width
        font = Self.font(size)
        let free = width - rolling.width * size
        start = switch alignment {
        case .leading: 0
        case .center: free / 2
        case .trailing: free
        }
        baseline = size * 4 / 3
    }

    private static func font(_ size: CGFloat) -> UIFont {
        let system = UIFont.systemFont(ofSize: size, weight: .medium).fontDescriptor
        let sameRoom = [[UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                         UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector]]
        return UIFont(descriptor: (system.withDesign(.rounded) ?? system).addingAttributes([.featureSettings: sameRoom]), size: size)
    }

    /// 000:13.46, in the digits the fonts know. They go by how many digits the minutes have, more than
    /// they need: from a fourth they know that it's written from the left.
    var format: Duration.TimeFormatStyle {
        Duration.TimeFormatStyle(pattern: .minuteSecond(padMinuteToLength: alignment == .leading ? 4 : 3, fractionalSecondsLength: 2,
                                                        roundFractionalSeconds: .down),
                                 locale: Self.locale)
    }

    static let locale = Locale(identifier: "en_US_POSIX")
}

private extension TextAlignment {
    var inFrame: Alignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}
#endif
