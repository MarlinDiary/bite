import Foundation
import Testing
@testable import BiteKit

/// Words said into a page that come to it late (see `SaidWords`).
struct SaidWordsTests {
    private let said = ["We", " meet", " at", " the", " station", " at", " nine", ","]
    private let page = "# Venice\n\nWe meet at the station at nine,"

    /// Without the line break Markdown ends with.
    private func markdown(_ page: String, having words: [String], fresh: Int, inPlaceOf unsure: String = "", followedBy next: String = "") -> String {
        let markdown = SaidWords.markdown(page, having: words, fresh: fresh, inPlaceOf: unsure, followedBy: next)
        return markdown.last == "\n" ? String(markdown.dropLast()) : markdown
    }

    @Test func theyGoOnAfterTheWordsBeforeThem() {
        let words = said + [" then", " take", " the", " boat", "."]
        #expect(markdown(page, having: words, fresh: 5) == page + " then take the boat.")
        // On whatever the person's written since.
        let since = page + "\n- [ ] Tickets\n\nBring a hat."
        #expect(markdown(since, having: words, fresh: 5) == page + " then take the boat.\n- [ ] Tickets\n\nBring a hat.")
    }

    /// Bite closed before the page was saved with all of them, or after: it isn't known which.
    @Test func thoseThereAlreadyStayAsTheyAre() {
        let words = said + [" then", " take", " the", " boat", "."]
        let whole = page + " then take the boat."
        #expect(markdown(whole, having: words, fresh: 5) == whole)
        #expect(markdown(page + " then take", having: words, fresh: 5) == whole)
        #expect(markdown(page, having: words, fresh: 5) == whole)
        #expect(markdown(whole, having: words, fresh: 0) == whole)
        // Once more, it's still the same.
        #expect(markdown(markdown(page, having: words, fresh: 5), having: words, fresh: 5) == whole)
    }

    /// Left on the page as they were when the recording was stopped, they make way for the ones
    /// heard for good.
    @Test func theyTakeThePlaceOfWordsStillBeingMadeOut() {
        let words = said + [" then", " take", " the", " boat"]
        #expect(markdown(page + " then take the bow", having: words, fresh: 4, inPlaceOf: " then take the bow") == page + " then take the boat")
        #expect(markdown(page + " then … tomorrow. Bring a hat.", having: words, fresh: 4, inPlaceOf: " then … tomorrow.") == page + " then take the boat Bring a hat.")
        // Changed since, they stay.
        #expect(markdown(page + " then we'll see", having: words, fresh: 4, inPlaceOf: " then take the bow") == page + " then take the boat then we'll see")
    }

    @Test func withTheWordsBeforeGoneTheyGoAtTheEnd() {
        let words = said + [" then", " take", " the", " boat"]
        #expect(markdown("# Venice\n- Boat", having: words, fresh: 4) == "# Venice\n- Boat\n- then take the boat")
        #expect(markdown("", having: words, fresh: 12) == "We meet at the station at nine, then take the boat")
        #expect(markdown("Notes\n", having: ["Hello"], fresh: 1) == "Notes\nHello")
    }

    /// The first words of all, few and common: looked for at a line's end alone.
    @Test func aWordOrTwoAreOnlyFoundAtALinesEnd() {
        #expect(markdown("你好吗\n你好", having: ["你好", "，", "今天"], fresh: 2) == "你好吗\n你好，今天")
        #expect(markdown("你好吗", having: ["你好", "，", "今天"], fresh: 2) == "你好吗\n，今天")
        // Or where the words after them are.
        #expect(markdown("你好，今天\n你好吗", having: ["你好", "，", "今天", "下雨"], fresh: 3) == "你好，今天下雨\n你好吗")
        #expect(markdown("你好 明", having: ["你好", "，", "今天"], fresh: 2, inPlaceOf: " 明") == "你好，今天")
    }

    @Test func theLastPlaceTheyAreIsTheOne() {
        let line = "Call the plumber about the sink"
        let words = ["Call", " the", " plumber", " about", " the", " sink", " again"]
        #expect(markdown("\(line)\nMilk\n\(line)", having: words, fresh: 1) == "\(line)\nMilk\n\(line) again")
    }

    /// Marks that would be Markdown are the person's words, and styles on the line stay as they are.
    @Test func theyreTextInAStyledLine() {
        #expect(markdown("- [x] We **meet** at the station", having: ["We", " meet", " at", " the", " station", " *", "nine"], fresh: 2)
            == "- [x] We **meet** at the station \\*nine")
        #expect(markdown("We meet at the **station**, later", having: ["We", " meet", " at", " the", " station", " today"], fresh: 1)
            == "We meet at the **station** today, later")
    }

    /// A space at the end of a line isn't lost with it, nor doubled.
    @Test func spacesComeOnce() {
        let words = ["今天下午三点开会", "。", " ", "OK"]
        #expect(markdown("今天下午三点开会。", having: words, fresh: 1) == "今天下午三点开会。 OK")
        #expect(markdown("今天下午三点开会。 Later", having: words, fresh: 1) == "今天下午三点开会。 OKLater")
    }

    /// The same said again, word for word: what's to come next was there the first time, which
    /// doesn't mean that it's there now.
    @Test func whatsSaidTwiceIsWrittenTwice() {
        let once = "Then take the boat to the island. Bring a hat."
        let words = ["Then", " take", " the", " boat", " to", " the", " island", ".", " Bring", " a", " hat", "."]
        #expect(markdown(once + " Then take the boat to the island.", having: words, fresh: 4) == once + " " + once)
        #expect(markdown(once + " Then take the boat to the island. … Bring a hat.", having: words, fresh: 4, inPlaceOf: " … Bring a hat.", followedBy: " … a hat.")
            == once + " Then take the boat to the island. Bring a hat. … a hat.")
        // On two lines, one of them the person's own.
        #expect(markdown("- Bring a hat.\n- take the boat to the island.", having: words, fresh: 4) == "- Bring a hat.\n- take the boat to the island. Bring a hat.")
    }

    /// Heard for good a few at a time, they leave the ones after them as they're made out by then.
    @Test func theyreHeardForGoodAFewAtATime() {
        let words = said + [" then"]
        let left = markdown(page + " then take the bow tomorrow", having: words, fresh: 1, inPlaceOf: " then take the bow tomorrow", followedBy: " take the bow tomorrow")
        #expect(left == page + " then take the bow tomorrow")
        let more = markdown(left, having: words + [" take", " the", " boat"], fresh: 3, inPlaceOf: " take the bow tomorrow", followedBy: " tomorrow")
        #expect(more == page + " then take the boat tomorrow")
        // Some of them there already, before those that were being made out.
        #expect(markdown(page + " then take the bow", having: words + [" take", " the", " boat"], fresh: 4, inPlaceOf: " the bow") == page + " then take the boat")
        #expect(markdown(page + " then the bow, or not", having: words + [" take", " the", " boat"], fresh: 4, inPlaceOf: " the bow", followedBy: " to")
            == page + " then take the boat to, or not")
        // Not a word after all: a cough.
        #expect(markdown(more, having: words + [" take", " the", " boat"], fresh: 0, inPlaceOf: " tomorrow") == page + " then take the boat")
        // Nothing's changed.
        #expect(markdown(more, having: words + [" take", " the", " boat"], fresh: 0, inPlaceOf: " tomorrow", followedBy: " tomorrow") == more)
    }

    /// The first ones of all were still being made out as the network went.
    @Test func theFirstOnesTakeThePlaceOfWhatWasMadeOut() {
        #expect(markdown("Notes\nHello wor", having: ["Hello", " world"], fresh: 2, inPlaceOf: "Hello wor") == "Notes\nHello world")
        #expect(markdown("Notes\nHello wor\nMilk", having: ["Hello"], fresh: 1, inPlaceOf: "Hello wor", followedBy: " world") == "Notes\nHello world\nMilk")
        // Changed since.
        #expect(markdown("Notes\nHello, you", having: ["Hello", " world"], fresh: 2, inPlaceOf: "Hello wor") == "Notes\nHello, you\nHello world")
        // The words before them changed, but not they.
        #expect(markdown("We meet at ten, then take the bow", having: said + [" then", " take", " the", " boat"], fresh: 4, inPlaceOf: " then take the bow")
            == "We meet at ten, then take the boat")
    }

    /// Said with no network, all there is of them is three dots on a line of their own: not the ones a
    /// line of the person's ends with, further down as it may be.
    @Test func theFirstOnesTakeThePlaceOfDotsOfTheirOwn() {
        #expect(markdown("Notes\n…\nThen, who knows …", having: ["Hello", " world"], fresh: 2, inPlaceOf: "…") == "Notes\nHello world\nThen, who knows …")
        #expect(markdown("- [ ] …\nMilk …", having: ["Eggs"], fresh: 1, inPlaceOf: "…") == "- [ ] Eggs\nMilk …")
        // Something written before them since, on their line.
        #expect(markdown("Notes\nSaid: …\nMilk", having: ["Hello", " world"], fresh: 2, inPlaceOf: "…") == "Notes\nSaid: Hello world\nMilk")
        // Those that come after others, changed since, aren't on a line of their own.
        #expect(markdown("We'll meet at ten, …\n…", having: said + [" then", " take"], fresh: 2, inPlaceOf: " …") == "We'll meet at ten, then take\n…")
        // Typed on after since, unless there are others that weren't.
        #expect(markdown("Notes\n…, and a hat", having: ["Hello", " world"], fresh: 2, inPlaceOf: "…") == "Notes\nHello world, and a hat")
        #expect(markdown("Notes\n…\n…so what", having: ["Hello", " world"], fresh: 2, inPlaceOf: "…") == "Notes\nHello world\n…so what")
    }

    /// Several recordings of the kind on a page: the dots of those made later come after.
    @Test func dotsOfLaterOnesAreLeftToThem() {
        func markdown(_ page: String, before later: Int) -> String {
            SaidWords.markdown(page, having: ["Hello", " world"], fresh: 2, inPlaceOf: "…", before: later).trimmingCharacters(in: .newlines)
        }
        #expect(markdown("…\nNotes\n…\nMilk\n…\n…", before: 2) == "…\nNotes\nHello world\nMilk\n…\n…")
        #expect(markdown("…\nNotes\n…\nMilk\n…\n…", before: 0) == "…\nNotes\n…\nMilk\n…\nHello world")
        // One of them's been typed on after.
        #expect(markdown("…, he said\n…", before: 1) == "Hello world, he said\n…")
        #expect(markdown("…\n…, he said", before: 1) == "Hello world\n…, he said")
        // One of them's been deleted.
        #expect(markdown("Notes\n…\n…", before: 2) == "Notes\nHello world\n…")
        #expect(markdown("Notes", before: 2) == "Notes\nHello world")
    }
}
