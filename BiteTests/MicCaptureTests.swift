import Foundation
import Testing
@testable import Bite

/// A recording's microphone, taken by calls and had back, changed and gone (see `MicCapture`), on a
/// clock of the tests' own.
@MainActor
struct MicCaptureTests {
    @Test func aCallPausesItAndItGoesOnAfter() {
        let trial = Trial()
        trial.capture.start()
        trial.run(10)
        #expect(trial.told.isEmpty)
        trial.mic.isFree = false
        trial.mic.onEvent(.taken)
        #expect(trial.told == ["paused"] && !trial.mic.isOpen)
        trial.run(300)
        #expect(trial.told == ["paused"] && trial.mic.openings.count == 1)
        trial.mic.isFree = true
        trial.mic.onEvent(.free)
        trial.run(1)
        #expect(trial.told == ["paused", "goes on"] && trial.mic.isOpen)
        trial.run(100)
        #expect(trial.told == ["paused", "goes on"] && trial.mic.openings.count == 2)
    }

    /// Said twice, as iOS 27 says it in its own words and in those of before.
    @Test func whatsSaidTwiceIsHeardOnce() {
        let trial = Trial()
        trial.capture.start()
        trial.capture.moved(toFront: false)
        trial.mic.onEvent(.taken)
        trial.mic.onEvent(.taken)
        trial.run(60)
        trial.mic.onEvent(.free)
        trial.mic.onEvent(.free)
        trial.run(5)
        trial.mic.onEvent(.free)
        trial.run(5)
        #expect(trial.told == ["paused", "goes on"])
        #expect(trial.mic.openings == [.taking(inFront: true), .taking(inFront: false)])
    }

    /// The system says it's free a moment before it is.
    @Test func itTriesAgainForHalfAMinute() {
        let trial = Trial()
        trial.capture.start()
        trial.capture.moved(toFront: false)
        trial.mic.onEvent(.taken)
        trial.run(60)
        trial.mic.refuses = true
        trial.mic.onEvent(.free)
        trial.run(12)
        #expect(trial.told == ["paused"] && trial.mic.openings.count > 4)
        trial.mic.refuses = false
        trial.run(10)
        #expect(trial.told == ["paused", "goes on"])
        // Not for ever: out of sight, till it's said to be free again or Bite is opened.
        trial.mic.onEvent(.taken)
        trial.mic.refuses = true
        trial.mic.onEvent(.free)
        trial.run(60)
        let tried = trial.mic.openings.count
        trial.run(600)
        #expect(trial.mic.openings.count == tried)
        #expect(trial.told == ["paused", "goes on", "paused", "waits"])
        trial.mic.refuses = false
        trial.capture.moved(toFront: true)
        trial.run(1)
        #expect(trial.told == ["paused", "goes on", "paused", "waits", "goes on"])
    }

    /// Nothing says it's free, as some apps don't: in front, it's looked at every few seconds, and
    /// never taken from an app that has it.
    @Test func inFrontItsHadBackUnasked() {
        let trial = Trial()
        trial.capture.start()
        trial.mic.isFree = false
        trial.mic.onEvent(.taken)
        trial.run(60)
        #expect(trial.told == ["paused"] && trial.mic.openings.count == 1)
        trial.mic.isFree = true
        trial.run(6)
        #expect(trial.told == ["paused", "goes on"])
    }

    /// Bite opened in the middle of a call doesn't try to take the microphone from it, over and
    /// over till it gives up.
    @Test func openedInTheMiddleOfACallItWaitsForItsEnd() {
        let trial = Trial()
        trial.capture.start()
        trial.capture.moved(toFront: false)
        trial.mic.isFree = false
        trial.mic.refuses = true
        trial.mic.onEvent(.taken)
        trial.run(20)
        trial.capture.moved(toFront: true)
        trial.run(200)
        #expect(trial.told == ["paused"] && trial.mic.openings.count == 1)
        trial.mic.refuses = false
        trial.mic.isFree = true
        trial.run(6)
        #expect(trial.told == ["paused", "goes on"])
    }

    /// Asked to from the island, once it couldn't by itself.
    @Test func askedToItGoesOn() {
        let trial = Trial()
        trial.capture.start()
        trial.capture.moved(toFront: false)
        trial.mic.onEvent(.taken)
        trial.mic.refuses = true
        trial.mic.onEvent(.free)
        trial.run(60)
        #expect(trial.told == ["paused", "waits"])
        trial.mic.refuses = false
        trial.capture.goOn()
        trial.run(1)
        #expect(trial.told == ["paused", "waits", "goes on"])
    }

    @Test func aHeadsetTakenOffChangesNothingToTell() {
        let trial = Trial()
        trial.capture.start()
        trial.run(3)
        trial.mic.onEvent(.changed)
        trial.run(3)
        #expect(trial.told.isEmpty)
        #expect(trial.mic.openings == [.taking(inFront: true), .again])
        // One that isn't there at once is waited for.
        trial.mic.refuses = true
        trial.mic.onEvent(.changed)
        trial.run(2)
        trial.mic.refuses = false
        trial.run(3)
        #expect(trial.told.isEmpty && trial.mic.isOpen)
    }

    /// Open but silent, it says it's paused rather than let on to be recording, and after a while
    /// that it waits.
    @Test func withNoSoundItDoesntLetOn() {
        let trial = Trial()
        trial.capture.start()
        trial.run(3)
        trial.mic.isSilent = true
        trial.run(4)
        #expect(trial.told.isEmpty && trial.mic.openings.count == 2)
        trial.run(4)
        #expect(trial.told == ["paused"])
        #expect(trial.mic.openings == [.taking(inFront: true), .again, .taking(inFront: true)])
        trial.mic.isSilent = false
        trial.run(3)
        #expect(trial.told == ["paused", "goes on"])
        // Something else has it, and never said so: it isn't taken from that.
        trial.mic.isFree = false
        trial.mic.isSilent = true
        trial.run(12)
        #expect(trial.told == ["paused", "goes on", "paused"])
        #expect(trial.mic.openings.suffix(3) == [.again, .again, .again])
        trial.mic.isSilent = false
        trial.run(3)
        trial.mic.isFree = true
        trial.mic.isSilent = true
        trial.capture.moved(toFront: false)
        trial.run(40)
        #expect(trial.told.suffix(3) == ["goes on", "paused", "waits"] && !trial.mic.isOpen)
        trial.mic.isSilent = false
        trial.capture.moved(toFront: true)
        trial.run(1)
        #expect(trial.told.suffix(3) == ["paused", "waits", "goes on"])
    }

    @Test func oneThatWontStartSaysSo() {
        let trial = Trial()
        trial.mic.refuses = true
        trial.capture.start()
        trial.run(10)
        #expect(trial.told == ["lost"] && trial.mic.openings.count == 1)
        // What played before plays on.
        #expect(!trial.mic.isOpen && trial.mic.isGivenBack)
    }

    @Test func stoppedNothingOpensItAgain() {
        let trial = Trial()
        trial.capture.start()
        trial.mic.onEvent(.taken)
        trial.mic.refuses = true
        trial.mic.onEvent(.free)
        trial.run(1)
        trial.capture.stop()
        trial.mic.refuses = false
        let tried = trial.mic.openings.count
        trial.mic.onEvent(.free)
        trial.capture.moved(toFront: true)
        trial.run(60)
        #expect(trial.mic.openings.count == tried && !trial.mic.isOpen && trial.mic.isGivenBack)
        #expect(trial.told == ["paused"])
    }

    @Test func theSystemsAudioStartingOverIsGotOver() {
        let trial = Trial()
        trial.capture.start()
        trial.run(2)
        trial.mic.onEvent(.reset)
        trial.run(2)
        #expect(trial.told == ["paused", "goes on"])
        #expect(trial.mic.openings == [.taking(inFront: true), .taking(inFront: true)])
    }
}

/// A microphone that does as the test says, and the time, which goes when it's told to.
@MainActor
private final class Trial {
    let mic = Mic()
    let capture: MicCapture
    private let time = Time()
    private let heard = Heard()

    var told: [String] { heard.told }

    init() {
        let time = time
        let heard = heard
        capture = MicCapture(source: mic, clock: .init(now: { time.now }, after: { time.steps.append((time.now + $0, $1)) })) { change in
            switch change {
            case .paused: heard.told.append("paused")
            case .goesOn: heard.told.append("goes on")
            case .tries: break
            case .waits: heard.told.append("waits")
            case .lost: heard.told.append("lost")
            }
        }
    }

    /// Lets `seconds` go by, a tenth at a time: what was to be done by then is, and sound comes.
    func run(_ seconds: Double) {
        for _ in 0..<Int((seconds * 10).rounded()) {
            time.now += 0.1
            let due = time.steps.filter { $0.0 <= time.now }
            time.steps.removeAll { $0.0 <= time.now }
            due.forEach { $0.1() }
            if mic.isOpen, !mic.isSilent { mic.onEvent(.sound) }
        }
    }

    private nonisolated final class Time: @unchecked Sendable {
        var now = 100.0
        var steps: [(Double, @Sendable () -> Void)] = []
    }

    private nonisolated final class Heard: @unchecked Sendable {
        var told: [String] = []
    }
}

private nonisolated final class Mic: MicSource, @unchecked Sendable {
    struct Refused: Error {}

    var onEvent: @Sendable (MicEvent) -> Void = { _ in }
    var refuses = false
    var isFree = true
    var isSilent = false
    private(set) var isOpen = false
    private(set) var isGivenBack = false
    private(set) var openings: [MicOpening] = []

    func open(_ opening: MicOpening) throws {
        openings.append(opening)
        if refuses { throw Refused() }
        isOpen = true
    }

    func close() { isOpen = false }

    func giveBack() { isGivenBack = true }
}
