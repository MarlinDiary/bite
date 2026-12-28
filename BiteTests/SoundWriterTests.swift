import Foundation
import Testing
@testable import Bite

/// A recording written down whatever becomes of the network (see `SoundWriter`): what was said comes
/// whole, once and in order, however often the streams that hear it are cut off.
@MainActor
struct SoundWriterTests {
    @Test func oneStreamWritesItAsItsSaid() async {
        let trial = SpokenTrial("one two three four five six")
        await trial.record(3)
        #expect(trial.streams.count == 1)
        await trial.streams[0].hear(till: 3)
        #expect(trial.page == "one two" && trial.unsure == " three")
        await trial.record(3)
        trial.writer.finish()
        await trial.streams[0].hearAll()
        #expect(trial.page == "one two three four five six" && trial.unsure == "")
        #expect(trial.isDone)
        #expect(trial.sound.note.written == 6)
    }

    /// Cut off, it goes on from the last word heard for good, hearing some over again, which isn't
    /// written twice; the words still being made out stay till the new stream's got as far.
    @Test func cutOffItGoesOnFromTheLastWord() async {
        let trial = SpokenTrial("one two three four five six seven eight")
        await trial.record(4)
        await trial.streams[0].hear(till: 4)
        #expect(trial.page == "one two three" && trial.unsure == " four")
        await trial.streams[0].fail()
        #expect(trial.unsure == " four")
        #expect(trial.writer.isHeldUp)
        await trial.wait { trial.streams.count == 2 }
        #expect(trial.streams[1].from == 0)
        await trial.streams[1].hear(till: 2)
        #expect(trial.page == "one two three" && trial.unsure == " four")
        #expect(!trial.writer.isHeldUp)
        await trial.record(4)
        trial.writer.finish()
        await trial.streams[1].hearAll()
        #expect(trial.page == "one two three four five six seven eight")
        #expect(trial.isDone)
    }

    /// Gone for long, what was missed is heard in streams of its own beside what's said now, which
    /// shows at once, a mark where the rest is still to come.
    @Test func missedForLongItsHeardInPartsBesideWhatsSaidNow() async {
        let words = (1...100).map { "w\($0)" }.joined(separator: " ")
        let trial = SpokenTrial(words)
        await trial.record(10)
        await trial.streams[0].hear(till: 10)
        trial.isOffline = true
        await trial.streams[0].fail()
        await trial.record(60)
        #expect(trial.streams.count == 1)
        trial.isOffline = false
        trial.writer.tryNow()
        await trial.record(3)
        // From 9 seconds to 70 in three parts, and what's said since.
        await trial.wait { trial.streams.count == 5 }
        let live = trial.streams.first { $0.to == nil && $0 !== trial.streams[0] }!
        await live.hear(till: 73)
        #expect(trial.unsure.hasSuffix(" … w71 w72 w73"), "\(trial.unsure)")
        // The later parts first: they wait for the ones before.
        let parts = trial.streams.filter { $0.to != nil }.sorted { $0.from < $1.from }
        for part in parts.reversed() { await part.hearAll() }
        #expect(trial.page.hasSuffix(" w70 w71 w72"))
        await trial.record(27)
        trial.writer.finish()
        await live.hearAll()
        #expect(trial.page == words)
        #expect(trial.isDone)
    }

    /// Nothing gets through from the first word to the last: it's all written once something does.
    @Test func begunWithNoNetworkItsWrittenLater() async {
        let trial = SpokenTrial("one two three four")
        trial.isOffline = true
        await trial.record(4)
        trial.writer.finish()
        #expect(trial.writer.isHeldUp && !trial.isDone)
        trial.isOffline = false
        trial.writer.tryNow()
        await trial.wait { !trial.streams.isEmpty }
        await trial.streams[0].hearAll()
        #expect(trial.page == "one two three four" && trial.isDone)
    }

    /// A stream that ends while a call has the microphone, no sound coming, isn't the end: the next
    /// sound is heard in another.
    @Test func aPauseEndsTheStreamAndTheNextGoesOn() async {
        let trial = SpokenTrial("one two three four five six")
        await trial.record(3)
        await trial.streams[0].hearAll()
        #expect(trial.page == "one two three" && !trial.isDone)
        #expect(trial.streams.count == 1)
        await trial.record(3)
        #expect(trial.streams.count == 2)
        trial.writer.finish()
        await trial.streams[1].hearAll()
        #expect(trial.page == "one two three four five six" && trial.isDone)
    }

    /// Ended by itself, no sound coming, just as the recording's last bit came and it was stopped: that
    /// bit is heard too.
    @Test func whatComesAsAStreamEndsIsHeardInAnother() async {
        let trial = SpokenTrial("one two three four")
        await trial.record(3)
        let first = trial.streams[0]
        first.hearAllUnseen()
        trial.sound.append(Data(count: 32000))
        trial.writer.finish()
        await trial.settle()
        #expect(trial.page == "one two three" && !trial.isDone)
        await trial.wait { trial.streams.count == 2 }
        await trial.streams[1].hearAll()
        #expect(trial.page == "one two three four" && trial.isDone)
    }

    /// Bite closed in the middle: written on from what was noted, as if it never had been.
    @Test func anotherGoesOnFromWhatWasNoted() async {
        let trial = SpokenTrial("one two three four five six")
        await trial.record(6)
        await trial.streams[0].hear(till: 4)
        #expect(trial.page == "one two three")
        trial.writer.cancel()
        let kept = KeptSound.all(in: trial.folder)
        #expect(kept.count == 1 && kept[0].length == 6)
        #expect(kept[0].note.last.map(\.text).joined() == "one two three")
        #expect(kept[0].note.fresh == 3)
        let after = SpokenTrial("one two three four five six", sound: kept[0])
        after.writer.finish()
        await after.wait { !after.streams.isEmpty }
        await after.streams[0].hearAll()
        #expect(after.page == " four five six" && after.isDone)
    }

    /// Each key is counted for the sound it was used for, none of it twice, and says how much longer
    /// the recording can go on.
    @Test func theHourIsCountedOverSeveralKeys() async {
        let trial = SpokenTrial((1...60).map { "w\($0)" }.joined(separator: " "))
        trial.left = 100
        await trial.record(20)
        await trial.streams[0].hear(till: 20)
        #expect(trial.writer.limit == 100)
        #expect(trial.ran == ["key 1": 19])
        await trial.streams[0].fail()
        await trial.wait { trial.streams.count == 2 }
        trial.writer.finish()
        await trial.streams[1].hearAll()
        #expect(trial.isDone)
        #expect(trial.ran == ["key 1": 19, "key 2": 1])
        #expect(trial.writer.limit == 100)
    }

    /// Every key is counted from when it comes, let go of at once or in the middle: one the relay never
    /// hears of again counts as used for all it was given, the rest of the day's hour.
    @Test func aKeyLetGoOfIsCountedAsFarAsItWasUsed() async {
        let trial = SpokenTrial("one two three four five six seven eight")
        trial.writer.getReady()
        await trial.wait { trial.streams.count == 1 }
        #expect(trial.ran == ["key 1": 0])
        await trial.record(8)
        await trial.streams[0].hear(till: 4)
        trial.writer.cancel()
        #expect(trial.ran == ["key 1": 3])
    }

    /// Stopped before its key's come, which it does all the same: that's not left untold either.
    @Test func aKeyThatComesTooLateIsCountedAsUnused() async {
        let trial = SpokenTrial("one two three")
        trial.isSlow = true
        trial.writer.getReady()
        await trial.wait { trial.asked == 1 }
        trial.writer.cancel()
        await trial.settle()
        #expect(trial.ran.isEmpty)
        trial.isSlow = false
        await trial.wait { !trial.ran.isEmpty }
        #expect(trial.ran == ["key 1": 0] && trial.streams.isEmpty)
    }

    /// The hour's used: it says when there's more, and waits for that with what isn't written.
    @Test func theHourUsedItWaitsTillTheresMore() async {
        let trial = SpokenTrial("one two three")
        trial.left = 0
        await trial.record(3)
        await trial.wait { trial.renewal != nil }
        #expect(trial.sound.note.waitsTill == trial.renewal)
        let asked = trial.asked
        trial.writer.finish()
        await trial.settle()
        #expect(trial.asked == asked && !trial.isDone && trial.writer.isHeldUp)
        var note = trial.sound.note
        note.waitsTill = .now
        trial.sound.note = note
        trial.left = 100
        trial.writer.goOn()
        await trial.wait { !trial.streams.isEmpty }
        await trial.streams[0].hearAll()
        #expect(trial.page == "one two three" && trial.isDone)
        #expect(trial.sound.note.waitsTill == nil)
    }

    /// Turned away, as for a clock far off, it says so once; the network failing, it doesn't.
    @Test func beingTurnedAwayIsSaidOnce() async {
        let trial = SpokenTrial("one two three")
        trial.isOffline = true
        await trial.record(1)
        #expect(trial.refusals.isEmpty)
        trial.isOffline = false
        trial.isTurnedAway = true
        for _ in 0..<3 {
            trial.writer.tryNow()
            await trial.settle()
        }
        #expect(trial.refusals.count == 1)
        #expect(trial.writer.refusal == trial.refusals.first)
    }

    /// With no network for a while, three dots say there's more to come, and make way for it.
    @Test func whatsMissingShowsAsMoreToCome() async {
        let trial = SpokenTrial((1...40).map { "w\($0)" }.joined(separator: " "))
        await trial.record(4)
        await trial.streams[0].hear(till: 4)
        #expect(trial.page == "w1 w2 w3" && trial.unsure == " w4")
        trial.isOffline = true
        await trial.streams[0].fail()
        await trial.record(3)
        #expect(trial.unsure == " w4")
        await trial.record(4)
        await trial.wait { trial.unsure == " w4 …" }
        trial.isOffline = false
        trial.writer.tryNow()
        await trial.wait { trial.running.count == 1 }
        await trial.record(1)
        await trial.wait { trial.running.count == 2 }
        // What's said now shows after them, and what was missed takes their place.
        await trial.streams[2].hear(till: 12)
        #expect(trial.unsure == " w4 … w12")
        await trial.streams[1].hear(till: 8)
        #expect(trial.page == "w1 w2 w3 w4 w5 w6 w7" && trial.unsure == " w8 … w12")
        await trial.streams[1].hearAll()
        #expect(trial.page == (1...11).map { "w\($0)" }.joined(separator: " ") && trial.unsure == " w12")
    }

    /// Stopped with no network, there's less to wait for before it says so: nothing's to follow.
    @Test func stoppedWithNoNetworkItSaysMoreIsToCome() async {
        let trial = SpokenTrial("今天 下午 三点 开会")
        trial.isOffline = true
        await trial.record(4)
        #expect(trial.unsure == "")
        trial.writer.finish()
        #expect(trial.unsure == "…")
        trial.isOffline = false
        trial.writer.tryNow()
        await trial.wait { trial.running.count == 1 }
        await trial.streams[0].hearAll()
        #expect(trial.unsure == "" && trial.isDone)
    }

    /// However it's cut up, at whatever moments, all of it comes, once and in order.
    @Test(arguments: 0..<40) func nothingIsLostOrSaidTwice(seed: Int) async {
        var random = SeededRandom(seed: UInt64(seed) + 1)
        let count = 80
        let words = (1...count).map { "w\($0)" }.joined(separator: " ")
        let trial = SpokenTrial(words, seed: UInt64(seed) + 1)
        var recorded = 0.0
        while recorded < Double(count) || !trial.isDone {
            switch Int.random(in: 0..<10, using: &random) {
            case 0..<4 where recorded < Double(count):
                let seconds = min(Double(count) - recorded, [0.1, 0.7, 3, 9][Int.random(in: 0..<4, using: &random)])
                recorded += seconds
                await trial.record(seconds)
                if recorded >= Double(count) - 0.001 { trial.writer.finish() }
            case 4..<7:
                if let stream = trial.running.randomElement(using: &random) {
                    await stream.hear(till: stream.heard + Double.random(in: 0.2...12, using: &random))
                }
            case 7:
                if let stream = trial.running.randomElement(using: &random) { await stream.hearAll() }
            case 8:
                if let stream = trial.running.randomElement(using: &random) { await stream.fail() }
            default:
                trial.isOffline.toggle()
                trial.writer.tryNow()
                await trial.settle()
            }
        }
        #expect(trial.page == words, "\(trial.page)")
    }
}
