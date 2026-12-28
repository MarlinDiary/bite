import ActivityKit
import OSLog
import UIKit
import BiteKit

/// Bite's sign that it's recording once it's out of sight, where it goes on recording: in the
/// Dynamic Island, on a phone that has one, and on the Lock Screen, with a button that stops it
/// there (user, 2026-12-28; how it looks is in `RecordingActivityWidget`). Before, the system's
/// orange dot was all there was, and Bite's own menu all there was to stop it with. It's a Live
/// Activity, which an app may only start while it's in front, so it's up from the moment a
/// recording is; the system keeps it out of sight till Bite is. Turned off for Bite in the system's
/// Settings, there's none, and recording goes on the same.
@MainActor
final class RecordingSign {
    /// How a recording came to its end.
    enum End {
        /// The person stopped it.
        case stopped
        /// It was paused for so long that it's over.
        case left
        /// The day's hour is used, or what's said can't be written any more.
        case cutShort
    }

    private let activity = RecordingActivity()
    /// What's asked of the system, one thing after another.
    private var last: Task<Void, Never>?
    private var isUp = false
    /// How long a recording can stay paused, in seconds: after that, it's over.
    static let longestPause: TimeInterval = 60 * 60

    /// Puts it up for a recording on `page`, off the main thread: the system takes a moment, as the
    /// "…" menu closes.
    ///
    /// Then it's left alone till the recording's paused or over: the system runs the time by itself.
    /// At first bars and digits were said anew every other second. But at anything that's said, even
    /// the same again, iPhone Duo's small island gives a start, all that's in it 3.5 points off and
    /// sliding back, however it's laid out (iOS 27.2 and 27.3); a finger pressing the button just
    /// then presses nothing; and bars that move that seldom go with nothing anyone says: fake (user,
    /// 2026-12-28).
    func begin(page: Int, name: String, start: Date) {
        isUp = true
        let attributes = RecordingAttributes(page: page, name: name, start: start)
        next { [activity] in await activity.begin(attributes) }
    }

    /// The recording's paused, having gone on for `seconds`: something else has the microphone. The
    /// time stands still, and the button goes on with it. `sayingSo` out loud too, the island opening
    /// to show it, once Bite couldn't have the microphone back by itself.
    func pause(after seconds: TimeInterval, sayingSo: Bool = false) {
        guard isUp else { return }
        show(.init(paused: seconds), till: .now + Self.longestPause, sayingSo: sayingSo)
    }

    /// It goes on, having gone on for `seconds` before.
    func goOn(after seconds: TimeInterval) {
        guard isUp else { return }
        let since = Date.now.addingTimeInterval(-seconds)
        show(.init(since: since), till: since + RecordingAttributes.longest + 60)
    }

    private func show(_ state: RecordingAttributes.ContentState, till end: Date, sayingSo: Bool = false) {
        nextOutOfSight { [activity] in await activity.show(state, till: end, sayingSo: sayingSo) }
    }

    /// Takes it down. A recording that ended by itself, out of sight, leaves a word on the Lock
    /// Screen till Bite is opened (see `tidyUp`): it would only be found out later, whatever was
    /// said since not written.
    func end(_ end: End) {
        guard isUp else { return }
        isUp = false
        guard end != .stopped, UIApplication.shared.applicationState != .active else {
            next { [activity] in await activity.end() }
            return
        }
        nextOutOfSight { [activity] in await activity.end(sayingSo: end == .cutShort) }
    }

    /// Bite may be stopped as soon as it isn't recording: not before the system's been told.
    private func nextOutOfSight(_ step: @escaping @Sendable () async -> Void) {
        let time = ExtraTime(for: "Recording's sign")
        time.begin()
        next(step)
        let told = last
        Task {
            await told?.value
            time.end()
        }
    }

    private func next(_ step: @escaping @Sendable () async -> Void) {
        let before = last
        last = Task.detached(priority: .userInitiated) {
            await before?.value
            await step()
        }
    }

    /// Takes down what's left of recordings before: the word one left on the Lock Screen, now Bite
    /// is open, and the sign of one Bite was closed in, which, `sayingSo`, is left saying it's over.
    @discardableResult
    func tidyUp(sayingSo: Bool = false) -> Task<Void, Never>? {
        guard !isUp else { return nil }
        next { await RecordingActivity.endAll(sayingSo: sayingSo) }
        return last
    }

    /// Bite is being closed while it records, from the app switcher: the sign goes with it, before
    /// this returns.
    nonisolated static func takeDownNow() {
        let done = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            await RecordingActivity.endAll()
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
    }
}

/// The Live Activity itself, asked for one thing at a time, off the main thread (see
/// `RecordingSign.next`), as the system's `Activity` isn't made to be shared between threads.
private nonisolated final class RecordingActivity: @unchecked Sendable {
    private static let log = Logger(subsystem: "com.chenyeni.bite", category: "voice")

    private var activity: Activity<RecordingAttributes>?

    @concurrent
    func begin(_ attributes: RecordingAttributes) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        do {
            // Should Bite crash, and not be opened again, it says it's stopped once no recording
            // could go on any more. Saying so sooner takes saying now and again that it does (see
            // `RecordingSign.begin`).
            let end = attributes.start.addingTimeInterval(RecordingAttributes.longest + 60)
            activity = try Activity.request(attributes: attributes, content: .init(state: .init(), staleDate: end))
        } catch {
            Self.log.error("No Live Activity for the recording: \(error.localizedDescription)")
        }
    }

    /// `sayingSo` out loud too, the island opening for it.
    @concurrent
    func show(_ state: RecordingAttributes.ContentState, till end: Date, sayingSo: Bool) async {
        guard let activity else { return }
        let alert = sayingSo ? AlertConfiguration(title: "Recording Paused", body: "\(activity.attributes.name)", sound: .default) : nil
        await activity.update(.init(state: state, staleDate: end), alertConfiguration: alert)
    }

    @concurrent
    func end() async {
        await activity?.end(nil, dismissalPolicy: .immediate)
        activity = nil
    }

    /// Left on the Lock Screen saying it's over, `sayingSo` out loud too, the island opening for it.
    @concurrent
    func end(sayingSo: Bool) async {
        guard let activity else { return }
        self.activity = nil
        let over = ActivityContent(state: RecordingAttributes.ContentState(isOver: true), staleDate: nil)
        if sayingSo {
            await activity.update(over, alertConfiguration: AlertConfiguration(
                title: "Recording Stopped", body: "\(activity.attributes.name)", sound: .default))
            // As long as the island stays open.
            try? await Task.sleep(for: .seconds(5))
        }
        await activity.end(over, dismissalPolicy: .default)
    }

    @concurrent
    static func endAll(sayingSo: Bool = false) async {
        for activity in Activity<RecordingAttributes>.activities {
            let over = ActivityContent(state: RecordingAttributes.ContentState(isOver: true), staleDate: nil)
            await activity.end(sayingSo ? over : nil, dismissalPolicy: sayingSo ? .default : .immediate)
        }
    }
}
