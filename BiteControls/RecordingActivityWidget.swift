#if os(iOS)
import ActivityKit
import AppIntents
import SwiftUI
import UIKit
import WidgetKit
import BiteKit

/// Bite recording while it's out of sight (user, 2026-12-28). In the Dynamic Island, the page's
/// ring on one side and on the other how long it's been going; held, and on the Lock Screen, what
/// the page is called too, and a button that stops it. Paused, a call having the microphone, the
/// time stands still, without its colour, where the page's name was it says so, and the button goes
/// on with it. Nothing of what's being said: a Lock Screen is for anyone to read. A tap opens Bite on
/// the page.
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
                        RecordingButton(recording: recording)
                            .frame(maxHeight: .infinity)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    IslandWords(recording: recording)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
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
    /// Since when it's been going, what it was paused for left out.
    let since: Date
    /// How long it had been going when it was paused, if it is.
    let paused: TimeInterval?
    /// Whether it's over: it stopped by itself, or can't be going on any more (see
    /// `RecordingActivity.begin`), as when Bite crashed.
    let isOver: Bool

    var ink: DotColor {
        DotPalette.colors[DotPalette.colors.indices.contains(page) ? page : 0]
    }

    init(_ context: ActivityViewContext<RecordingAttributes>) {
        page = context.attributes.page
        name = context.attributes.name
        since = context.state.since ?? context.attributes.start
        paused = context.state.paused
        isOver = context.state.isOver || context.isStale
    }
}

enum RecordingLook {
    /// The ring and the button either side of the words, across.
    static let control: CGFloat = 48
    /// The island held open, from top to bottom (see `IslandWords`).
    static let island: CGFloat = 96
    /// The ring in the small island, across, and the size of the type of the time beyond the camera.
    static let smallRing: CGFloat = 22
    static let smallTime: CGFloat = 15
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
            .accessibilityLabel(recording.isOver ? "Recording Stopped" : recording.paused != nil ? "Recording Paused" : "Recording")
    }
}

/// The ring in the small island. It has as much room as the time across from it: the island grows to
/// each side by what's there, and would be off the middle of the screen, 6 points to the right. A
/// narrow one has the same room for both.
struct SmallRing: View {
    let recording: Recording
    @Environment(\.displayScale) private var scale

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
            ring
                .frame(width: RollingType(size: RecordingLook.smallTime, scale: scale).width, alignment: .leading)
        }
    }
}

/// How long it's been recording, across from the ring in the small island. One that's narrow, on
/// iPhone Duo, where it's upright, and on a phone on its side, has little room for it: smaller digits
/// there, and from ten minutes on smaller ones still, a little stronger for it. Not a microphone, one
/// sign being enough (user, 2026-12-28); nor nothing, the island being as long all the same (iOS
/// 27.2), black below the ring.
struct SmallTime: View {
    let recording: Recording
    @Environment(\.displayScale) private var scale

    var body: some View {
        if #available(iOS 27.0, *) {
            IfNarrow { narrow } else: { wide }
        } else {
            wide
        }
    }

    private var wide: some View {
        RecordingTime(recording: recording, type: RollingType(size: RecordingLook.smallTime, scale: scale))
    }

    /// In the middle, as the ring is, and with as much room: held to the room there is, the system
    /// would cut it short.
    private var narrow: some View {
        RecordingTime(recording: recording, type: .narrow)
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
/// with the ring and the button. Two were too low between them, the camera being above. Paused or
/// over, that in place of the name, the ring saying which page's it is: there's no room for both.
struct IslandWords: View {
    let recording: Recording
    @ScaledMetric(relativeTo: .headline) private var size = 17
    @Environment(\.displayScale) private var scale

    var body: some View {
        HStack(spacing: 8) {
            Text(recording.isOver ? String(localized: "Recording Stopped") : recording.paused != nil ? String(localized: "Paused") : recording.name)
                .foregroundStyle(Color.systemLabel)
            Spacer(minLength: 0)
            if !recording.isOver {
                RecordingTime(recording: recording, type: RollingType(size: size, scale: scale))
            }
        }
        .font(.headline)
        .lineLimit(1)
        // On a whole pixel. Halfway between two, the name could go to the one and the time to the other.
        .alignmentGuide(VerticalAlignment.center) { [scale] in ($0.height / 2 * scale).rounded(.down) / scale }
        // As much below the line as the camera takes above it, 18 points of it a margin the system
        // leaves.
        .frame(height: 22)
        .padding(EdgeInsets(top: 0, leading: 6, bottom: 19 + 1 / 3, trailing: 6))
    }
}

/// What the page is called, and under it how long it's been recording, or that it isn't now, or any
/// more.
struct CardWords: View {
    let recording: Recording
    @ScaledMetric(relativeTo: .subheadline) private var size = 15
    @Environment(\.displayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(recording.name)
                .font(.headline)
                .foregroundStyle(Color.systemLabel)
            Group {
                if recording.isOver {
                    Text("Recording Stopped")
                        .foregroundStyle(Color.systemSecondaryLabel)
                } else if recording.paused != nil {
                    Text("Paused")
                        .foregroundStyle(Color.systemSecondaryLabel)
                } else {
                    RecordingTime(recording: recording, type: RollingType(size: size, alignment: .leading, scale: scale))
                }
            }
            .font(.subheadline)
        }
        .lineLimit(1)
    }
}

/// How long it's been recording: 0:07. The system runs it by itself (see `RecordingSign.begin`), and
/// its digits, round as the ring is (user, 2026-12-28), roll from one second to the next. Paused, it
/// stands still, as grey as anything that's off.
struct RecordingTime: View {
    let recording: Recording
    let type: RollingType

    var body: some View {
        RollingTime(time: recording.paused.map { .still($0) } ?? .running(since: recording.since, rolls: Self.rolls), type: type)
            .foregroundStyle(recording.paused == nil ? recording.ink.color : Color.systemSecondaryLabel)
    }

    /// Rolling, it's drawn for every picture the screen shows, as a stopwatch with hundredths is. Not
    /// so with little left in the battery, or for anyone who'd rather have less move: then its digits
    /// are only swapped.
    private static var rolls: Bool {
        !ProcessInfo.processInfo.isLowPowerModeEnabled && !UIAccessibility.isReduceMotionEnabled
    }
}

/// Stops recording there and then: a square on a round of the page's colour, thinned. Paused, it
/// goes on with it: a disc on the same round, as buttons that record have. It goes on by itself once
/// a call's over, but the system may have put Bite to sleep by then, and not wake it.
struct RecordingButton: View {
    let recording: Recording

    var body: some View {
        if recording.paused != nil {
            Button(intent: ResumeRecordingIntent()) {
                round { Circle().frame(width: 18, height: 18) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Resume Recording")
        } else {
            Button(intent: StopRecordingIntent()) {
                round { RoundedRectangle(cornerRadius: 4.5, style: .continuous).frame(width: 16, height: 16) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop Recording")
        }
    }

    private func round(@ViewBuilder _ sign: () -> some View) -> some View {
        Circle()
            .fill(recording.ink.color.opacity(0.24))
            .overlay { sign().foregroundStyle(recording.ink.color) }
            .frame(width: RecordingLook.control, height: RecordingLook.control)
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
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            Spacer(minLength: 0)
            if !recording.isOver {
                RecordingButton(recording: recording)
            }
        }
        .padding(18)
    }
}
#endif
