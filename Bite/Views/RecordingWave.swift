import SwiftUI

/// The "…" button's dots while Bite records: three bars that go with the voice, as the Dynamic
/// Island's do with music playing (user, 2026-11-01). Each stands where a dot of the button's
/// ellipsis does, as wide, and grows up and down from its middle with a band of what's heard, low
/// to high from left to right (see `VoiceMeter`), so they move apart as the sounds said do, a
/// fiftieth of a second at a time, a little behind. In silence they barely stir, a little longer
/// than the dots, so it still shows it's listening; paused, they stand still. Started, the dots
/// draw out into bars; stopped, they draw back into dots. All of it goes as springs that don't
/// overshoot, setting off and settling gently.
struct RecordingWave: View {
    /// Whether it's recording: the bars draw back into dots once it isn't.
    let isOn: Bool
    @State private var motion = WaveMotion()
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { timeline in
            Canvas { context, size in
                let drawn = motion.drawn(at: timeline.date, isOn: isOn, isCalm: reducesMotion)
                for (index, drawn) in drawn.enumerated() {
                    let length = Self.width + CGFloat(drawn) * (Self.longest - Self.width)
                    let x = size.width / 2 + CGFloat(index - 1) * Self.spacing
                    let bar = CGRect(x: x - Self.width / 2, y: (size.height - length) / 2 + Self.below, width: Self.width, height: length)
                    context.fill(Path(roundedRect: bar, cornerRadius: Self.width / 2), with: .foreground)
                }
            }
            // Room to spare round the label.
            .padding(-4)
        }
    }

    // The ellipsis's dots, at 17 points semibold, as measured on the screen: 3.5 across, their
    // middles 6.24 apart, a quarter of a point below the label's middle. The bars start from them
    // exactly, nothing shifting as the one takes over from the other.
    static let width: CGFloat = 3.5
    static let spacing: CGFloat = 6.24
    static let below: CGFloat = 0.23
    /// How long the bars grow, the voice at its loudest.
    static let longest: CGFloat = 13
    /// How long the bars take to draw back into dots, near enough, once recording stops, in seconds.
    static let drawingBack = 0.5

    /// The bars drawn out `drawn` of the way, as an image for an iPad's "…" button to show in place
    /// of its ellipsis (see `SystemBarButtonView.isRecording`): the symbol's image as the button
    /// draws it, with room above and below for the bars, which start from its dots, so the button
    /// lines it up as it does the symbol, the dots standing where the symbol's did. The dots being
    /// bigger than a phone's, the bars grow as much longer.
    static func image(_ drawn: [Double], scale: CGFloat) -> UIImage? {
        guard let ellipsis = PadEllipsis.drawn(at: scale) else { return nil }
        let symbol = ellipsis.symbol
        let width = ellipsis.width
        let longest = Self.longest * ellipsis.spacing / Self.spacing
        // Whole points, so the image lands on the screen's pixels as the symbol's did.
        let room = ellipsis.middles.map { max(longest / 2 - $0.y, $0.y + longest / 2 - symbol.size.height) }
            .reduce(0, max).rounded(.up)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let image = UIGraphicsImageRenderer(size: CGSize(width: symbol.size.width, height: symbol.size.height + room * 2),
                                            format: format).image { _ in
            for (middle, drawn) in zip(ellipsis.middles, drawn) {
                let length = width + CGFloat(drawn) * (longest - width)
                let bar = CGRect(x: middle.x - width / 2, y: room + middle.y - length / 2, width: width, height: length)
                UIBezierPath(roundedRect: bar, cornerRadius: width / 2).fill()
            }
        }
        let insets = symbol.alignmentRectInsets
        var placed = image.withAlignmentRectInsets(UIEdgeInsets(top: insets.top + room, left: insets.left,
                                                                bottom: insets.bottom + room, right: insets.right))
        if let baseline = symbol.baselineOffsetFromBottom {
            placed = placed.withBaselineOffset(fromBottom: baseline + room)
        }
        return placed.withRenderingMode(.alwaysTemplate)
    }
}

/// The ellipsis as an iPad's "…" button draws it, a bar button of the system's: at the symbols'
/// large scale (iOS 26), and at the screen's scale, which moves its dots a little from where a
/// finer drawing has them, by up to a fifth of a point. So they're read off a drawing of it, for
/// the bars to start from them exactly.
@MainActor
private struct PadEllipsis {
    let symbol: UIImage
    /// Each dot's middle, left to right, in the symbol's image.
    let middles: [CGPoint]
    /// How wide the dots are: as wide as a circle as big as one.
    let width: CGFloat
    /// How far apart the dots' middles are.
    var spacing: CGFloat { (middles[2].x - middles[0].x) / 2 }

    private static var last: (scale: CGFloat, ellipsis: PadEllipsis)?

    static func drawn(at scale: CGFloat) -> PadEllipsis? {
        if let last, last.scale == scale { return last.ellipsis }
        let ellipsis = PadEllipsis(scale: scale)
        last = ellipsis.map { (scale, $0) }
        return ellipsis
    }

    private init?(scale: CGFloat) {
        guard let symbol = SystemBarButtonView.image("ellipsis")?.applyingSymbolConfiguration(.init(scale: .large)) else {
            return nil
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        guard let drawing = UIGraphicsImageRenderer(size: symbol.size, format: format).image(actions: { _ in
            symbol.withTintColor(.black, renderingMode: .alwaysOriginal).draw(at: .zero)
        }).cgImage else { return nil }
        let columns = drawing.width
        let rows = drawing.height
        var pixels = [UInt8](repeating: 0, count: columns * rows * 4)
        guard let context = CGContext(data: &pixels, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(drawing, in: CGRect(x: 0, y: 0, width: columns, height: rows))
        // Each dot a run of columns with something drawn in them, its middle and size by how much
        // of each pixel it covers.
        var dots: [(x: CGFloat, y: CGFloat, covered: CGFloat)] = []
        var isInDot = false
        for column in 0..<columns {
            var x: CGFloat = 0
            var y: CGFloat = 0
            var covered: CGFloat = 0
            for row in 0..<rows {
                let alpha = CGFloat(pixels[(row * columns + column) * 4 + 3]) / 255
                x += (CGFloat(column) + 0.5) * alpha
                y += (CGFloat(row) + 0.5) * alpha
                covered += alpha
            }
            guard covered > 0 else {
                isInDot = false
                continue
            }
            if !isInDot { dots.append((0, 0, 0)) }
            isInDot = true
            dots[dots.count - 1].x += x
            dots[dots.count - 1].y += y
            dots[dots.count - 1].covered += covered
        }
        guard dots.count == 3 else { return nil }
        self.symbol = symbol
        middles = dots.map { CGPoint(x: $0.x / $0.covered / scale, y: $0.y / $0.covered / scale) }
        let area = dots.map(\.covered).reduce(0, +) / 3 / (scale * scale)
        width = (4 * area / .pi).squareRoot()
    }
}

/// How far each bar is drawn out, from one frame to the next: each follows its band of what was
/// heard a moment before as a spring that doesn't overshoot, quick to rise and slower to fall back,
/// as a level meter's do.
@MainActor
final class WaveMotion {
    /// From the dots, 0, to bars, 1.
    private var presence = 0.0
    private var presenceSpeed = 0.0
    /// Each bar's length past a dot's, from 0 to the longest, and how fast it's changing.
    private var drawn = [0.0, 0.0, 0.0]
    private var speeds = [0.0, 0.0, 0.0]
    private var last: Date?

    func drawn(at date: Date, isOn: Bool, isCalm: Bool) -> [Double] {
        let step = last.map { min(0.1, max(0, date.timeIntervalSince($0))) } ?? 0
        last = date
        let time = date.timeIntervalSinceReferenceDate
        Self.spring(&presence, &presenceSpeed, to: isOn ? 1 : 0, rate: 14, over: step)
        let isStill = isCalm || VoiceInput.shared.isPaused
        // What was heard an eighth of a second ago: it comes a tenth of a second at a time.
        let heard = VoiceInput.shared.levels(at: time - 0.12) ?? []
        let middle = Double(drawn.count - 1) / 2
        for bar in drawn.indices {
            let offset = Double(bar)
            // Barely stirring, a slow wave along them.
            let stir = isStill ? 0.2 : 0.2 + 0.06 * sin(time * 2 * .pi / 1.6 - offset * 3.6 / Double(drawn.count))
            // Calm, they go together, with the voice's loudness.
            let level = heard.isEmpty ? 0 : isCalm ? heard.reduce(0, +) / Double(heard.count) : heard[min(bar, heard.count - 1)]
            // The middle one a little longer, as a voice's shape is.
            let weight = 1 - 0.18 * abs(offset - middle) / max(middle, 1)
            let target = presence * (stir + (1 - stir) * weight * level)
            Self.spring(&drawn[bar], &speeds[bar], to: target, rate: target > drawn[bar] ? 30 : 12, over: step)
        }
        return drawn
    }

    /// Moves `value` toward `target` as a spring that doesn't overshoot, `rate` its natural
    /// frequency, in radians a second; never past 0 or 1.
    private static func spring(_ value: inout Double, _ speed: inout Double, to target: Double, rate: Double, over step: Double) {
        let off = value - target
        let fade = exp(-rate * step)
        let pull = (speed + rate * off) * step
        value = target + (off + pull) * fade
        speed = (speed - rate * pull) * fade
        if value < 0 || value > 1 {
            value = min(1, max(0, value))
            speed = 0
        }
    }
}
