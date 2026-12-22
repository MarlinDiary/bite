import Foundation
import Testing
@testable import Bite

/// What the voice relay sends back: a tidy Claude finished, never the start of one cut short, and
/// keys for what's left of the device's hour, or when it's back.
@MainActor
struct VoiceRelayTests {
    @Test func aFinishedTidyIsTheTextBeforeTheMark() throws {
        #expect(try VoiceRelay.whole("- [ ] eggs\n- [ ] bread\u{4}") == "- [ ] eggs\n- [ ] bread")
    }

    /// Cut short, after a long recording or on the way, it would lose the rest of what was said.
    @Test func oneCutShortIsNone() {
        #expect(throws: VoiceRelay.CutShort.self) { try VoiceRelay.whole("Tidied, then cu") }
        #expect(throws: VoiceRelay.CutShort.self) { try VoiceRelay.whole("") }
    }

    @Test func aKeyComesWithWhatsLeftOfTheHour() throws {
        let reply = #"{"api_key":"temp","expires_at":"2026-12-14T03:05:00.000Z","session":"s1","seconds":1800,"renews_at":"2026-12-15T02:30:00.000Z"}"#
        let key = try VoiceRelay.key(from: Data(reply.utf8), status: 200)
        #expect(key.apiKey == "temp")
        #expect(key.session == "s1")
        #expect(key.seconds == 1800)
        #expect(key.renewal == Date(timeIntervalSince1970: 1_797_301_800))
    }

    /// The developer's own builds, let in by token, aren't counted.
    @Test func theDevelopersKeyHasNoSession() throws {
        let key = try VoiceRelay.key(from: Data(#"{"api_key":"temp","expires_at":"x","seconds":18000}"#.utf8), status: 200)
        #expect(key.session == nil)
        #expect(key.seconds == 18000)
    }

    @Test func theHourUsedSaysWhenItsBack() {
        #expect {
            try VoiceRelay.key(from: Data(#"{"renews_at":"2026-12-15T02:30:00.000Z"}"#.utf8), status: 429)
        } throws: { error in
            (error as? VoiceRelay.UsedUp)?.renewal == Date(timeIntervalSince1970: 1_797_301_800)
        }
        #expect(throws: VoiceRelay.Failure.self) { try VoiceRelay.key(from: Data("Unauthorized".utf8), status: 401) }
        #expect(throws: VoiceRelay.Failure.self) { try VoiceRelay.key(from: Data("{}".utf8), status: 200) }
    }

    /// A key the relay doesn't know is attested anew; one it knows and turned away, as for a clock
    /// far off, isn't, and the person is told to check the time.
    @Test func aKeyTurnedAwayIsKeptAndTheClockBlamed() {
        let unknown = Data(#"{"error":"unknown_key"}"#.utf8)
        let untrusted = Data(#"{"error":"untrusted"}"#.utf8)
        #expect(VoiceRelay.isUnknownKey(unknown))
        #expect(!VoiceRelay.isUnknownKey(untrusted))
        #expect(!VoiceRelay.isUnknownKey(Data("Unauthorized".utf8)))
        #expect(throws: VoiceRelay.TurnedAway.self) { try VoiceRelay.key(from: untrusted, status: 401) }
        #expect(throws: VoiceRelay.Failure.self) { try VoiceRelay.key(from: unknown, status: 401) }
        #expect(VoiceRelay.failure(untrusted, status: 401) is VoiceRelay.TurnedAway)
        #expect(VoiceRelay.failure(untrusted, status: 500) is VoiceRelay.Failure)
    }

    /// How long recordings ran is kept till the relay's heard it, the latest for each.
    @Test func reportsAreKeptTillHeard() {
        let before = VoiceAllowance.reports
        defer { VoiceAllowance.reports = before }
        VoiceAllowance.reports = []
        VoiceAllowance.ran("a", seconds: 5)
        VoiceAllowance.ran("b", seconds: 12)
        let sent = VoiceAllowance.reports
        VoiceAllowance.ran("a", seconds: 9)
        VoiceAllowance.heard(sent)
        // "a" ran on after it was sent: its latest is kept for the next.
        #expect(VoiceAllowance.reports == [VoiceRelay.Report(session: "a", seconds: 9)])
    }
}
