import AppIntents
import Testing
import UIKit
@testable import Bite

/// Bite recording out of sight, in the Dynamic Island and on the Lock Screen (see `RecordingSign`).
/// The system draws it there and runs its time, which no test sees: here's what Bite hands it.
@MainActor
struct RecordingSignTests {
    /// The system starts no Live Activity for an app that doesn't say it has them.
    @Test func biteSaysItHasLiveActivities() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool == true)
    }

    /// What's handed over is small: past 4 KB the system takes none of it. A page is called by its
    /// first line, which may be all there is on it.
    @Test(arguments: ["A page's first words can go on and on. ", "一页的第一行可以写得很长很长，", "👩‍👩‍👧‍👦\"\\\t"])
    func whatsSaidIsSmall(words: String) throws {
        for count in [1, 4, 5000] {
            let page = String(repeating: words, count: count)
            let attributes = RecordingAttributes(page: 6, name: page, start: .now)
            let state = RecordingAttributes.ContentState(since: .now, paused: 1800, isOver: true)
            let size = try JSONEncoder().encode(attributes).count + JSONEncoder().encode(state).count
            #expect(size < 2048)
            // As much of it as there's ever room for.
            #expect(page.hasPrefix(attributes.name.dropLast()) && attributes.name.count >= min(page.count, 25))
        }
    }

    /// The button there stops the recording and waits for its last words, Bite staying closed, and
    /// isn't among Shortcuts' actions.
    @Test func itsButtonStopsTheRecordingWithBiteClosed() async throws {
        let stopper = RecordingStop.stopper
        defer { RecordingStop.stopper = stopper }
        // Set as Bite starts, as it may only be started for the button.
        #expect(stopper != nil)
        var words: [String] = []
        RecordingStop.stopper = {
            words.append("stopped")
            try? await Task.sleep(for: .milliseconds(20))
            words.append("saved")
        }
        _ = try await StopRecordingIntent().perform()
        #expect(words == ["stopped", "saved"])
        #expect(StopRecordingIntent.supportedModes == .background)
        #expect(!StopRecordingIntent.isDiscoverable)
    }

    /// The button that goes on with a paused one may start to record out of sight: the system lets
    /// only an intent that says it records.
    @Test func itsOtherButtonGoesOnWithIt() async throws {
        let resumer = RecordingStop.resumer
        defer { RecordingStop.resumer = resumer }
        #expect(resumer != nil)
        var isAsked = false
        RecordingStop.resumer = { isAsked = true }
        _ = try await ResumeRecordingIntent().perform()
        #expect(isAsked)
        #expect(ResumeRecordingIntent() as Any is any AudioRecordingIntent)
        #expect(!ResumeRecordingIntent.isDiscoverable)
    }

    /// With nothing recording, there's nothing to stop, and it says so at once.
    @Test func stoppingWithNothingRecordingIsNothing() async {
        #expect(!VoiceInput.shared.isRecording)
        await VoiceInput.shared.stopFromOutside()
        #expect(!VoiceInput.shared.isRecording)
    }
}
