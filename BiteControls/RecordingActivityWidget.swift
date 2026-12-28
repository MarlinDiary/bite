#if os(iOS)
import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit
import BiteKit

/// Bite recording while it's out of sight (user, 2026-12-28). In the Dynamic Island, the page's
/// ring on one side and on the other how long it's been going; held, and on the Lock Screen, what
/// the page is called too, and a button that stops it. Nothing of what's being said: a Lock Screen
/// is for anyone to read. A tap opens Bite on the page.
struct RecordingActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecordingAttributes.self) { context in
            RecordingCard(recording: Recording(context))
                .widgetURL(PageTurns.link(to: context.attributes.page))
        } dynamicIsland: { context in
            let recording = Recording(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    RecordingRing(recording: recording, diameter: RecordingLook.control)
                        .frame(maxHeight: .infinity)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !recording.isOver {
                        StopButton(recording: recording)
                            .frame(maxHeight: .infinity)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    IslandWords(recording: recording)
                }
            } compactLeading: {
                SmallRing(recording: recording)
            } compactTrailing: {
                if !recording.isOver {
                    SmallTime(recording: recording)
                }
            } minimal: {
                RecordingRing(recording: recording, diameter: RecordingLook.smallRing)
            }
            // The ring and the button as far from the island's round ends as from its top and bottom.
            .contentMargins([.leading, .trailing], (RecordingLook.island - RecordingLook.control) / 2, for: .expanded)
            .keylineTint(recording.ink.color)
            .widgetURL(PageTurns.link(to: context.attributes.page))
        }
    }
}

/// What's shown of a recording, wherever it's shown.
struct Recording {
    let page: Int
    let name: String
    let start: Date
    /// Whether it's over: it stopped by itself, or can't be going on any more (see
    /// `RecordingActivity.begin`), as when Bite crashed.
    let isOver: Bool

    var ink: DotColor {
        DotPalette.colors[DotPalette.colors.indices.contains(page) ? page : 0]
    }

    init(_ context: ActivityViewContext<RecordingAttributes>) {
        page = context.attributes.page
        name = context.attributes.name
        start = context.attributes.start
        isOver = context.state.isOver || context.isStale
    }
}

enum RecordingLook {
    /// The ring and the button either side of the words, across.
    static let control: CGFloat = 48
    /// The island held open, from top to bottom (see `IslandWords`).
    static let island: CGFloat = 96
    /// The ring in the small island, across, and the size of the type of the time beyond the camera,
    /// or below the ring in an island that's upright.
    static let smallRing: CGFloat = 22
    static let smallTime: CGFloat = 15
    static let narrowTime: CGFloat = 13
}

/// The page's ring, as Bite's icon has it: its band the icon's share of the ring across, deeper at
/// the top and lighter at the bottom, with the fine shadow along its top edge that Bite's dots have.
/// On black, as the island is, and the Lock Screen's card, the watch's shades of it: in the dark
/// colour alone it was pale there.
struct RecordingRing: View {
    let recording: Recording
    let diameter: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let ink = recording.ink
        let shades = colorScheme == .light ? [ink.shade(-0.06), ink.shade(0.06)]
            : [Color(platform: PlatformColor(hex: ColorMath.adjustingLightness(ink.light, by: -0.06))),
               Color(platform: PlatformColor(hex: ColorMath.adjustingLightness(ink.dark, by: 0.06)))]
        Circle()
            .strokeBorder(LinearGradient(colors: shades, startPoint: .top, endPoint: .bottom)
                            .shadow(.inner(color: .black.opacity(0.3), radius: diameter / 40, x: 0, y: diameter / 40)),
                          lineWidth: diameter * 160 / 770)
            .frame(width: diameter, height: diameter)
            .accessibilityElement()
            .accessibilityLabel(recording.isOver ? "Recording Stopped" : "Recording")
    }
}

/// The ring in the small island. It has as much room as the time across from it: the island grows to
/// each side by what's there, and would be off the middle of the screen, 6 points to the right. A
/// narrow one has the same room for both.
struct SmallRing: View {
    let recording: Recording

    var body: some View {
        if #available(iOS 27.0, *) {
            IfNarrow { ring } else: { levelled }
        } else {
            levelled
        }
    }

    private var ring: some View {
        RecordingRing(recording: recording, diameter: RecordingLook.smallRing)
    }

    @ViewBuilder private var levelled: some View {
        if recording.isOver {
            ring
        } else {
            RecordingTime.room
                .font(.system(size: RecordingLook.smallTime))
                .frame(height: RecordingLook.smallRing)
                .overlay(alignment: .leading) { ring }
        }
    }
}

/// How long it's been recording, across from the ring in the small island. One that's narrow, on
/// iPhone Duo, where it's upright, and on a phone on its side, has 28 points for it: smaller digits
/// there, and narrower ones. Not a microphone, one sign being enough (user, 2026-12-28); nor
/// nothing, the island being as long all the same (iOS 27.2), black below the ring.
struct SmallTime: View {
    let recording: Recording

    var body: some View {
        if #available(iOS 27.0, *) {
            IfNarrow { narrow } else: { wide }
        } else {
            wide
        }
    }

    private var wide: some View {
        RecordingTime(recording: recording)
            .font(.system(size: RecordingLook.smallTime))
    }

    /// As wide as it needs from ten minutes on, a point and a half more than there is: held to that,
    /// the system would cut it short.
    private var narrow: some View {
        RecordingTime(recording: recording, alignment: .center)
            .font(.system(size: RecordingLook.narrowTime))
            .fontWidth(.condensed)
            .fixedSize()
            .frame(width: RecordingLook.smallRing)
    }
}

@available(iOS 27.0, *)
private struct IfNarrow<Narrow: View, Wide: View>: View {
    @Environment(\.isDynamicIslandLimitedInWidth) private var isNarrow
    @ViewBuilder let narrow: Narrow
    @ViewBuilder let `else`: Wide

    var body: some View {
        if isNarrow { narrow } else { `else` }
    }
}

/// What the page is called, and beside the button how long it's been recording: in one line, level
/// with the ring and the button. Two were too low between them, the camera being above. Over, only
/// that, the ring saying which page's it was: there's no room for both.
struct IslandWords: View {
    let recording: Recording

    var body: some View {
        HStack(spacing: 8) {
            Text(recording.isOver ? String(localized: "Recording Stopped") : recording.name)
                .foregroundStyle(Color.systemLabel)
            Spacer(minLength: 0)
            if !recording.isOver {
                RecordingTime(recording: recording)
                    .layoutPriority(1)
            }
        }
        .font(.headline)
        .lineLimit(1)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        // As much below the line as the camera takes above it, 18 points of it a margin the system
        // leaves.
        .frame(height: 22)
        .padding(EdgeInsets(top: 0, leading: 6, bottom: 19 + 1 / 3, trailing: 6))
    }
}

/// What the page is called, and under it how long it's been recording, or that it isn't any more.
struct CardWords: View {
    let recording: Recording

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(recording.name)
                .font(.headline)
                .foregroundStyle(Color.systemLabel)
            Group {
                if recording.isOver {
                    Text("Recording Stopped")
                        .foregroundStyle(Color.systemSecondaryLabel)
                } else {
                    RecordingTime(recording: recording, alignment: .leading)
                }
            }
            .font(.subheadline)
        }
        .lineLimit(1)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// How long it's been recording: 0:07. The system runs it by itself (see `RecordingSign.begin`), and
/// is asked to roll its digits from one second to the next.
struct RecordingTime: View {
    let recording: Recording
    /// Where it is in the room for two digits of minutes, with one.
    var alignment = Alignment.trailing

    /// As much as it takes at its widest: a running one takes all the room there is.
    static var room: some View {
        Text(verbatim: "00:00")
            .monospacedDigit()
            .fontWeight(.medium)
            .hidden()
    }

    var body: some View {
        Self.room
            .overlay(alignment: alignment) {
                Text(timerInterval: recording.start...recording.start.addingTimeInterval(RecordingAttributes.longest),
                     countsDown: false, showsHours: false)
                    .contentTransition(.numericText(countsDown: false))
                    .multilineTextAlignment(textAlignment)
                    .monospacedDigit()
                    .fontWeight(.medium)
            }
            .foregroundStyle(recording.ink.color)
    }

    private var textAlignment: TextAlignment {
        switch alignment {
        case .leading: .leading
        case .center: .center
        default: .trailing
        }
    }
}

/// Stops recording there and then: a square on a round of the page's colour, thinned.
struct StopButton: View {
    let recording: Recording

    var body: some View {
        Button(intent: StopRecordingIntent()) {
            Circle()
                .fill(recording.ink.color.opacity(0.24))
                .overlay {
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .fill(recording.ink.color)
                        .frame(width: 16, height: 16)
                }
                .frame(width: RecordingLook.control, height: RecordingLook.control)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Stop Recording")
    }
}

/// The recording on the Lock Screen: the island's own ring and button, with room for two lines
/// between them.
struct RecordingCard: View {
    let recording: Recording

    var body: some View {
        HStack(spacing: 14) {
            RecordingRing(recording: recording, diameter: RecordingLook.control)
            CardWords(recording: recording)
            Spacer(minLength: 0)
            if !recording.isOver {
                StopButton(recording: recording)
            }
        }
        .padding(18)
    }
}
#endif
