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

    /// The system takes no more than 4 KB of all this, and a page's title is its first line, however
    /// long: more of it than there's ever room for is left out.
    init(page: Int, name: String, start: Date) {
        self.page = page
        self.name = String(String.UnicodeScalarView(name.unicodeScalars.prefix(200)))
        self.start = start
    }

    struct ContentState: Codable, Hashable {
        /// Since when it's been going, what it was paused for left out: later than it started, once
        /// it has been.
        var since: Date?
        /// How long it had been going when it was paused, in seconds, a call that's taken having the
        /// microphone. None while it goes on.
        var paused: TimeInterval?
        /// Whether it's over without the person having stopped it: the day's hour is used, or it was
        /// paused for too long. Left on the Lock Screen saying so till Bite is opened.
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

/// Goes on recording, which Bite may not have been able to by itself after a call: asked by the
/// person, and shown in the Dynamic Island as long as it records, an app may start to out of sight,
/// which it otherwise may not.
struct ResumeRecordingIntent: LiveActivityIntent, AudioRecordingIntent {
    static let title: LocalizedStringResource = "Resume Recording"
    // Only means anything where the button is.
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        await RecordingStop.resumer?()
        return .result()
    }
}

/// What Bite does when it's asked to stop recording from outside, set as it starts: stops, and
/// returns once the last words are on the page and saved, as the system may stop Bite right after.
/// Or to go on with it: it returns once it does.
@MainActor
enum RecordingStop {
    static var stopper: (@MainActor () async -> Void)?
    static var resumer: (@MainActor () async -> Void)?
}
#endif
