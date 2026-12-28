#if os(iOS)
import ActivityKit
import AppIntents
import Foundation

/// A recording, as the Dynamic Island and the Lock Screen show it once Bite is out of sight (see
/// `RecordingActivityWidget`). Bite starts it and ends it (see `RecordingSign`), and has this file
/// too.
nonisolated struct RecordingAttributes: ActivityAttributes {
    /// The page what's said is written on, counted from 0.
    let page: Int
    /// What the page is called: its title as the recording started, or its dot's name. It stays as
    /// it was: an empty page's title would be the first words said, there on the Lock Screen for
    /// anyone to read.
    let name: String
    let start: Date

    /// As long as a recording can go on: the hour a device has in a day, all at once.
    static let longest: TimeInterval = 60 * 60

    struct ContentState: Codable, Hashable {
        /// Whether it's over without the person having stopped it: a call took the microphone, or
        /// the day's hour is used. Left on the Lock Screen saying so till Bite is opened.
        var isOver = false
    }
}

/// Stops recording, from the Dynamic Island or the Lock Screen, without opening Bite, which goes on
/// running out of sight as long as it records. It's Bite that runs it, as it does a widget's tick.
struct StopRecordingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Recording"
    // Only means anything where the button is.
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        await RecordingStop.stopper?()
        return .result()
    }
}

/// What Bite does when it's asked to stop recording from outside, set as it starts: stops, and
/// returns once the last words are on the page and saved, as the system may stop Bite right after.
@MainActor
enum RecordingStop {
    static var stopper: (@MainActor () async -> Void)?
}
#endif
