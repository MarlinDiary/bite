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
        /// A call or Siri took the microphone.
        case interrupted
        /// The day's hour is used, or no more words are coming.
        case cutShort
    }

    private let activity = RecordingActivity()
    /// What's asked of the system, one thing after another.
    private var last: Task<Void, Never>?
    private var isUp = false

    /// Puts it up for a recording on `page`, off the main thread: the system takes a moment, as the
    /// "…" menu closes.
    ///
    /// Then it's left alone till the recording's over: the system runs the time by itself. At first
    /// bars and digits were said anew every other second. But at anything that's said, even the same
    /// again, iPhone Duo's small island gives a start, all that's in it 3.5 points off and sliding
    /// back, however it's laid out (iOS 27.2 and 27.3); a finger pressing the button just then
    /// presses nothing; and bars that move that seldom go with nothing anyone says: fake (user,
    /// 2026-12-28).
    func begin(page: Int, name: String, start: Date) {
        isUp = true
        let attributes = RecordingAttributes(page: page, name: name, start: start)
        next { [activity] in await activity.begin(attributes) }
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
        // Bite may be stopped as soon as it isn't recording.
        var time = UIBackgroundTaskIdentifier.invalid
        time = UIApplication.shared.beginBackgroundTask(withName: "Recording stopped")
        next { [activity] in await activity.end(sayingSo: end == .cutShort) }
        let ending = last
        Task {
            await ending?.value
            UIApplication.shared.endBackgroundTask(time)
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
    /// is open, and the sign of one Bite crashed in.
    @discardableResult
    func tidyUp() -> Task<Void, Never>? {
        guard !isUp else { return nil }
        next { await RecordingActivity.endAll() }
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
    static func endAll() async {
        for activity in Activity<RecordingAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
