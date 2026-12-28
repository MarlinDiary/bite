import Foundation
import Testing
import BiteKit
@testable import Bite

/// What's left to write of recordings that are over (see `Leftovers`): it goes on the page where it
/// would have gone, once, and then its sound is gone.
@MainActor
struct LeftoversTests {
    /// Bite closed in the middle: the words heard last aren't on the page yet, and the rest hasn't been
    /// heard.
    @Test func closedInTheMiddleItsAllWritten() async {
        let trial = Trial("one two three four five six", page: "# Today\none two", seconds: 6)
        trial.leave(written: 3, fresh: 2)
        await trial.goOn()
        #expect(trial.page == "# Today\none two three four five six")
        #expect(trial.kept.isEmpty)
    }

    /// The page may have been saved with the last words after all.
    @Test func whatsOnThePageIsntWrittenAgain() async {
        let trial = Trial("one two three four five six", page: "one two three", seconds: 6)
        trial.leave(written: 3, fresh: 2)
        await trial.goOn()
        #expect(trial.page == "one two three four five six")
    }

    /// All of it heard before Bite was closed: there's nothing to ask the relay for.
    @Test func heardToTheEndItsJustPutOnThePage() async {
        let trial = Trial("one two three", page: "one two", seconds: 3)
        trial.leave(written: 3, fresh: 1)
        trial.leftovers.goOn()
        #expect(trial.page == "one two three")
        #expect(trial.kept.isEmpty && trial.spoken.asked == 0)
    }

    /// The page gone on with since: what's missing goes where it was said, before what was typed.
    @Test func typedOnSinceItGoesWhereItWasSaid() async {
        let trial = Trial("something for the spring and more", page: "something for the\nMilk\n- [ ] Eggs", seconds: 6)
        trial.leave(written: 3, fresh: 0)
        await trial.goOn()
        #expect(trial.page == "something for the spring and more\nMilk\n- [ ] Eggs")
    }

    /// With no network it's kept, and goes on once there's one.
    @Test func withNoNetworkItWaits() async {
        let trial = Trial("one two three four", page: "", seconds: 4)
        trial.spoken.isOffline = true
        trial.leftovers.goOn()
        await trial.spoken.wait { trial.spoken.asked > 3 }
        #expect(trial.page == "" && trial.kept.count == 1)
        trial.spoken.isOffline = false
        await trial.goOn()
        #expect(trial.page == "one two three four")
        #expect(trial.kept.isEmpty)
    }

    /// Several said on one page with no network, nothing on it of any yet but three dots each: the words
    /// of each come where its own are, whatever's been typed there since.
    @Test func severalOnAPageEachComeWhereTheyWereSaid() async {
        let trial = Trial("one two three", page: "So then …\n…\nMilk\n…\n- [ ] Eggs …\n…", seconds: 3, began: .now.addingTimeInterval(-300))
        trial.addAnother("four five", began: .now.addingTimeInterval(-200))
        trial.addAnother("six seven eight", began: .now.addingTimeInterval(-100))
        // On another page, it has no part in it.
        trial.addAnother("nine", page: 3, began: .now.addingTimeInterval(-50))
        trial.store.update(dot: 3, markdown: "…")
        #expect(trial.kept.count == 4)
        for sound in trial.kept { sound.note.unsure = "…" }
        await trial.goOn()
        #expect(trial.page == "So then …\none two three\nMilk\nfour five\n- [ ] Eggs …\nsix seven eight")
        #expect(trial.store.currentMarkdown(dot: 3).trimmingCharacters(in: .newlines) == "nine")
        #expect(trial.kept.isEmpty)
    }

    /// The hour's used: not asked for again till there's more.
    @Test func withTheHourUsedItWaitsForMore() async throws {
        let trial = Trial("one two three four", page: "one", seconds: 4)
        let renewal = VoiceAllowance.renewal
        defer { VoiceAllowance.renewal = renewal }
        trial.leave(written: 1, fresh: 0)
        trial.spoken.left = 0
        trial.leftovers.goOn()
        await trial.leftovers.done()
        #expect(trial.spoken.asked == 1)
        #expect(try #require(trial.kept.first?.note.waitsTill) > .now)
        trial.leftovers.goOn()
        await trial.spoken.settle()
        #expect(trial.spoken.asked == 1 && trial.page == "one")
        // An hour later.
        trial.spoken.sound.note.waitsTill = .now
        trial.spoken.left = 3600
        await trial.goOn()
        #expect(trial.page == "one two three four")
    }

    /// Voice Input turned off, no sound is kept; nor for ever, when nothing comes of it.
    @Test func turnedOffOrTooOldItsLetGoOf() {
        let trial = Trial("one two", page: "", seconds: 2)
        trial.leftovers.letGo()
        #expect(trial.kept.isEmpty)
        let old = Trial("one two", page: "", seconds: 2, began: .now.addingTimeInterval(-31 * 24 * 60 * 60))
        old.leftovers.goOn()
        #expect(old.kept.isEmpty && old.spoken.asked == 0)
    }

    /// Stopped at any moment, some of it still being made out, and then written however it goes: the
    /// network coming and going, Bite closed and opened again, the person going on with the page. All
    /// of it comes, once and in order, and nothing of theirs is touched. The same is said over and
    /// over, as people do.
    @Test(arguments: 0..<30) func howeverItGoesAllOfItComes(seed: Int) async {
        var random = SeededRandom(seed: UInt64(seed) + 700)
        let said = (0..<5).map { _ in "we meet at the old station tomorrow morning then take a boat out to some island" }.joined(separator: " ")
        let count = Int.random(in: 3...75, using: &random)
        let trial = Trial(said, page: "", seconds: 0)
        let spoken = trial.spoken
        // While it's recorded.
        for _ in 0..<count {
            await spoken.record(1)
            switch Int.random(in: 0..<8, using: &random) {
            case 0..<4: for stream in spoken.running { await stream.hear(till: stream.heard + Double.random(in: 0.5...6, using: &random)) }
            case 4: await spoken.running.first?.fail()
            case 5:
                spoken.isOffline.toggle()
                spoken.writer.tryNow()
                await spoken.settle()
            default: break
            }
        }
        // Stopped: what's being made out stays on the page as it is.
        trial.store.update(dot: 2, markdown: "Top\n" + spoken.page + spoken.unsure)
        spoken.sound.note.unsure = spoken.unsure
        spoken.writer.saved()
        trial.leftovers.take(spoken.writer)
        var typed = 0
        for _ in 0..<3000 where !trial.kept.isEmpty {
            switch Int.random(in: 0..<20, using: &random) {
            case 0..<10:
                if let stream = spoken.running.randomElement(using: &random) { await stream.hear(till: stream.heard + Double.random(in: 0.2...6, using: &random)) }
            case 10..<13: await spoken.running.randomElement(using: &random)?.hearAll()
            case 13: await spoken.running.randomElement(using: &random)?.fail()
            case 14..<17:
                spoken.isOffline.toggle()
                trial.leftovers.goOn()
            case 17: trial.openAgain()
            default:
                guard typed < 6 else { break }
                typed += 1
                trial.store.update(dot: 2, markdown: typed.isMultiple(of: 2) ? trial.page + "\n- Typed \(typed)" : "Typed \(typed)\n" + trial.page)
            }
            await spoken.settle()
        }
        let lines = trial.page.split(separator: "\n").filter { !$0.contains("Typed") && $0 != "Top" }
        let words = said.split(separator: " ").prefix(count).joined(separator: " ")
        #expect(lines.map(String.init) == [words], "\(count) words")
        #expect(trial.page.split(separator: "\n").count { $0.contains("Typed") } == typed)
    }
}

/// A recording that's been left, or several, on a page of a store of its own.
@MainActor
private final class Trial {
    let spoken: SpokenTrial
    private var others: [SpokenTrial] = []
    private(set) var store: DotStore
    private(set) var leftovers: Leftovers
    private let pages = FileManager.default.temporaryDirectory.appending(path: "pages-\(UUID().uuidString)", directoryHint: .isDirectory)

    var page: String { store.currentMarkdown(dot: 2).trimmingCharacters(in: .newlines) }
    /// The sounds still kept.
    var kept: [KeptSound] { KeptSound.all(in: spoken.folder) }

    init(_ words: String, page: String, seconds: Double, began: Date = .now) {
        let spoken = SpokenTrial(words, began: began)
        self.spoken = spoken
        spoken.sound.append(Data(count: Int(seconds * 32000)))
        store = DotStore(folder: pages)
        store.update(dot: 2, markdown: page)
        leftovers = Leftovers(folder: spoken.folder) { _, _ in spoken.source }
        leftovers.store = store
    }

    /// Another one left, said later, a word a second.
    func addAnother(_ words: String, page: Int = 2, began: Date) {
        let other = SpokenTrial(words, page: page, began: began, in: spoken.folder)
        other.sound.append(Data(count: other.said.count * 32000))
        others.append(other)
        leftovers = Leftovers(folder: spoken.folder) { [spoken, others] sound, _ in
            (others.first { $0.sound.name == sound.name } ?? spoken).source
        }
        leftovers.store = store
    }

    deinit {
        try? FileManager.default.removeItem(at: pages)
    }

    /// As it was left: heard for good till `written`, a word a second, of which the last `fresh` may
    /// not be on the page.
    func leave(written: Int, fresh: Int) {
        spoken.sound.note.written = Double(written)
        spoken.sound.note.last = spoken.said.prefix(written).map { WrittenWord(heard: $0, text: $0.text) }
        spoken.sound.note.fresh = fresh
    }

    /// Bite closed, and opened again: all there is is what was saved.
    func openAgain() {
        leftovers.rest()
        store.saveNow()
        store = DotStore(folder: pages)
        leftovers = Leftovers(folder: spoken.folder) { [spoken] _, _ in spoken.source }
        leftovers.store = store
        leftovers.goOn()
    }

    /// Writes what's left, to the end.
    func goOn() async {
        leftovers.goOn()
        for _ in 0..<200 where !kept.isEmpty {
            await spoken.settle()
            for stream in spoken.running + others.flatMap(\.running) { await stream.hearAll() }
            try? await Task.sleep(for: .milliseconds(2))
        }
    }
}
