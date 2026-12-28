#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import Testing
import BiteKit
@testable import Bite

/// A page changed on another device, taken in while it's open here.
@MainActor
struct RemoteChangeTests {
    @Test func onlyTheChangedLineIsReplacedAndTheCaretStaysOnItsText() {
        let editor = EditorHarness("first\nsecond\nthird")
        editor.moveCaret(line: 2, column: 3)
        let caret = editor.caret
        editor.controller.applyRemote(markdown: "first\nsecond, changed elsewhere\nthird")
        #expect(editor.markdown == "first\nsecond, changed elsewhere\nthird")
        #expect(editor.caret == caret + (", changed elsewhere" as NSString).length)
        #expect(EditorFuzzTests.problems(in: editor).isEmpty)
    }

    /// A page changed elsewhere while an input method composes here waits till it's done: the
    /// letters spelled so far stay the input method's, and what's chosen stays, merged with what
    /// came, which goes back to the store with it.
    @Test func aChangeWaitsForWhatsBeingComposed() async throws {
        let editor = EditorHarness("first\nsecond\nthird")
        var reported: [String] = []
        editor.controller.onChange = { reported.append($0) }
        editor.moveCaret(line: 0)
        editor.startComposing("ni")
        editor.controller.applyRemote(markdown: "first\nsecond, changed elsewhere\nthird\n")
        #expect(editor.textView.isComposing)
        #expect(editor.markdown == "firstni\nsecond\nthird")
        editor.compose([], commit: "你")
        #expect(!editor.textView.isComposing)
        #expect(editor.markdown == "first你\nsecond, changed elsewhere\nthird")
        #expect(reported.last == "first你\nsecond, changed elsewhere\nthird\n")
        #expect(EditorFuzzTests.problems(in: editor).isEmpty)
        // Taken in once: nothing waits any more.
        try await Task.sleep(for: .milliseconds(400))
        #expect(editor.markdown == "first你\nsecond, changed elsewhere\nthird")
    }

    /// The page's been reported with letters still being spelled on it, as it is before anything's
    /// added to it from outside: they aren't left on it beside what's chosen for them.
    @Test func lettersReportedWhileTheyreSpelledDontStay() {
        let trial = PageTrial("first\nsecond")
        trial.editor.moveCaret(line: 0)
        trial.editor.compose(["ni"], commit: "你")
        trial.editor.startComposing("shij")
        trial.store.add("one", asToDo: false, to: 0)
        #expect(trial.editor.textView.isComposing)
        // More, while it's still being spelled.
        trial.editor.startComposing("shijie")
        trial.store.add("two", asToDo: false, to: 0)
        trial.editor.compose([], commit: "世界")
        #expect(trial.editor.markdown == "first你世界\nsecond\none\ntwo")
        #expect(trial.store.currentMarkdown(dot: 0) == "first你世界\nsecond\none\ntwo\n")
        #expect(EditorFuzzTests.problems(in: trial.editor).isEmpty)
    }

    /// What's been typed and not reported yet isn't on the page that comes in: it stays all the same,
    /// and is told of.
    @Test func whatsNotReportedYetStays() {
        let trial = PageTrial("first\nsecond")
        trial.editor.moveCaret(line: 0)
        trial.editor.type(" typed")
        trial.store.applyRemote(dot: 0, markdown: "first\nsecond, changed\nthird\n")
        #expect(trial.editor.markdown == "first typed\nsecond, changed\nthird")
        #expect(trial.editor.caret == 11)
        #expect(trial.store.markdown[0] == "first typed\nsecond, changed\nthird\n")
    }

    /// Words said come late to a line that's being typed on, after them: there's one line still.
    @Test func wordsComeToTheLineBeingTypedOn() {
        let trial = PageTrial("We meet at …")
        trial.editor.moveCaret(line: 0)
        trial.editor.compose(["ni"], commit: "，你")
        trial.editor.startComposing("shij")
        trial.store.takeSaid(["We", " meet", " at", " the", " station"], fresh: 2, inPlaceOf: " …", followedBy: " to", on: 0)
        #expect(trial.editor.textView.isComposing)
        trial.editor.compose([], commit: "世界")
        #expect(trial.editor.markdown == "We meet at the station to，你世界")
        #expect(trial.editor.caret == (trial.editor.markdown as NSString).length)
        #expect(trial.store.currentMarkdown(dot: 0) == "We meet at the station to，你世界\n")
    }

    /// The same at any moment, and typed any way: the words said go on one after another, those still
    /// being made out replaced, and what's typed after them stays after them.
    @Test(arguments: 0..<20) func wordsComeWhileTheirLineIsTypedOn(seed: Int) async throws {
        var random = Random(seed: UInt64(seed) + 90)
        let trial = PageTrial("notes\nWe meet at")
        trial.editor.moveCaret(line: 1)
        trial.editor.type(";")
        let spelled = ["n", "ni", "ni h", "ni hao"]
        var said = ["We meet at"], unsure = "", typed = ";"
        var step = 0
        func choose() {
            guard step > 0 else { return }
            step = 0
            typed += "好"
            trial.editor.compose([], commit: "好")
        }
        for _ in 0..<60 {
            switch random.next(upTo: 9) {
            case 0..<4:
                step = min(step + 1, spelled.count)
                trial.editor.startComposing(spelled[step - 1])
            case 4, 5: choose()
            case 6 where step == 0:
                typed += "a"
                trial.editor.type("a")
            case 7: trial.editor.controller.reportPendingChange()
            default:
                said.append(" word\(said.count)")
                let next = random.next(upTo: 2) == 0 ? "" : " unsure"
                trial.store.takeSaid(said, fresh: 1, inPlaceOf: unsure, followedBy: next, on: 0)
                unsure = next
            }
            if random.next(upTo: 15) == 0 { try await Task.sleep(for: .milliseconds(300)) }
        }
        choose()
        let page = "notes\n" + said.joined() + unsure + typed
        #expect(trial.store.currentMarkdown(dot: 0) == page + "\n")
        #expect(trial.editor.markdown == page)
        #expect(trial.editor.caret == (page as NSString).length)
        #expect(EditorFuzzTests.problems(in: trial.editor).isEmpty)
    }

    /// The page reported while another waits for an input method to be done: what's come with that
    /// one isn't taken off it again.
    @Test func whatWaitsIsntTakenOffThePageAgain() {
        let trial = PageTrial("first\nsecond")
        trial.editor.moveCaret(line: 0)
        trial.editor.compose(["ni"], commit: "你")
        trial.editor.startComposing("shij")
        // From another window, which doesn't ask this one first.
        trial.store.applyRemote(dot: 0, markdown: "first\nsecond\nsaid there\n")
        #expect(trial.store.currentMarkdown(dot: 0) == "first你shij\nsecond\nsaid there\n")
        trial.editor.compose([], commit: "世界")
        #expect(trial.editor.markdown == "first你世界\nsecond\nsaid there")
        #expect(trial.store.currentMarkdown(dot: 0) == "first你世界\nsecond\nsaid there\n")
    }

    /// Typed on with an input method while lines come from outside, the page reported at any moment:
    /// every line comes once, in order, and what's typed is there once.
    @Test(arguments: 0..<25) func howeverItsTypedAllOfItComesOnce(seed: Int) async throws {
        var random = Random(seed: UInt64(seed) + 40)
        let trial = PageTrial("typed:\nmilk\neggs")
        trial.editor.moveCaret(line: 0)
        let spelled = ["n", "ni", "ni h", "ni hao"]
        var typed = ""
        var added: [String] = []
        var step = 0
        for _ in 0..<60 {
            switch random.next(upTo: 9) {
            case 0..<4:
                step = min(step + 1, spelled.count)
                trial.editor.startComposing(spelled[step - 1])
            case 4, 5:
                guard step > 0 else { break }
                step = 0
                typed += "好"
                trial.editor.compose([], commit: "好")
            case 6:
                guard step == 0 else { break }
                typed += "a"
                trial.editor.type("a")
            case 7: trial.editor.controller.reportPendingChange()
            default:
                added.append("line \(added.count)")
                trial.store.add(added.last!, asToDo: false, to: 0)
            }
            if random.next(upTo: 12) == 0 { try await Task.sleep(for: .milliseconds(300)) }
        }
        if step > 0 {
            typed += "好"
            trial.editor.compose([], commit: "好")
        }
        let page = (["typed:" + typed, "milk", "eggs"] + added).joined(separator: "\n")
        #expect(trial.store.currentMarkdown(dot: 0) == page + "\n")
        #expect(trial.editor.markdown == page)
        #expect(EditorFuzzTests.problems(in: trial.editor).isEmpty)
    }

    /// Where each line is laid out, from the top, the whole page laid out first.
    private func lineTops(_ editor: EditorHarness) -> [CGFloat] {
        #if canImport(UIKit)
        editor.textView.layoutIfNeeded()
        #else
        editor.textView.layoutSubtreeIfNeeded()
        #endif
        guard let manager = editor.textView.textLayoutManager else { return [] }
        manager.ensureLayout(for: manager.documentRange)
        var tops: [CGFloat] = []
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
            tops.append(fragment.layoutFragmentFrame.minY)
            return true
        }
        return tops
    }

    /// Lines added at the end go as far below the last as lines loaded so do: the line that had
    /// been last, laid out as the page's end, kept no room below it. The page to match is laid out
    /// before the other is made, which with keys up takes them from it.
    @Test func linesAddedAtTheEndAreSpacedAsIfLoaded() {
        let loaded = lineTops(EditorHarness("Shopping\n- [ ] eggs\n- [ ] milk"))
        let editor = EditorHarness("Shopping\n- [ ] eggs")
        _ = lineTops(editor)
        editor.controller.applyRemote(markdown: "Shopping\n- [ ] eggs\n- [ ] milk\n")
        #expect(lineTops(editor) == loaded)
    }

    @Test func aCaretAboveTheChangeStaysPut() {
        let editor = EditorHarness("first\nsecond\nthird")
        editor.moveCaret(line: 0, column: 2)
        editor.controller.applyRemote(markdown: "first\nsecond\nthird, and more")
        #expect(editor.caret == 2)
    }

    /// The caret in a line that changed stays in it, as far along as it fits.
    @Test func aCaretInAChangedLineStaysInIt() {
        let editor = EditorHarness("first\nsecond line\nthird")
        editor.moveCaret(line: 1, column: 9)
        editor.controller.applyRemote(markdown: "first\nnew\nthird")
        let text = editor.textView.text as NSString
        #expect(NSLocationInRange(editor.caret, NSRange(location: 6, length: 4)))
        #expect(text.substring(with: NSRange(location: 6, length: 3)) == "new")
    }

    @Test func aListIsNumberedAgain() {
        let editor = EditorHarness("1. one\n2. two\n3. three")
        editor.controller.applyRemote(markdown: "1. one\n2. inserted\n3. two\n4. three")
        #expect(editor.markdown == "1. one\n2. inserted\n3. two\n4. three")
        let last = (editor.textView.text as NSString).range(of: "three")
        #expect(editor.storage.attribute(.biteOrdinal, at: last.location, effectiveRange: nil) as? Int == 4)
        #expect(EditorFuzzTests.problems(in: editor).isEmpty)
    }

    /// What came in is already the page's: it isn't reported back to go out again.
    @Test func nothingIsReportedBack() {
        let editor = EditorHarness("a")
        var reported: [String] = []
        editor.controller.onChange = { reported.append($0) }
        editor.controller.applyRemote(markdown: "a\nb")
        editor.controller.reportPendingChange()
        #expect(reported.isEmpty)
    }

    @Test func aPageEmptiedElsewhereSaysSo() {
        let editor = EditorHarness("a")
        var empty: [Bool] = []
        editor.controller.onEmptyChange = { empty.append($0) }
        editor.controller.applyRemote(markdown: "")
        #expect(empty == [true])
        #expect(editor.markdown == "")
    }

    /// The system's undo for typing knows only where text was, and would take out whatever moved
    /// there since.
    @Test func undoStartsOver() {
        let editor = EditorHarness("a\nb")
        editor.moveCaret(line: 1)
        editor.type("x")
        editor.controller.reportPendingChange()
        editor.controller.applyRemote(markdown: "A longer first line\nbx")
        #expect(editor.textView.undoManager?.canUndo == false)
        #expect(editor.markdown == "A longer first line\nbx")
    }

    /// Random pages changed in random ways elsewhere come in as if loaded afresh, and sound.
    @Test func randomChangesComeInAsIfLoaded() {
        let kinds = ["plain", "- item", "1. numbered", "## heading", "> quote", "- [ ] task", "- [x] done", "---",
                     "```", "code", "**bold** and `code`", "", "    - nested"]
        var random = Random(seed: 11)
        for _ in 0..<150 {
            var lines = (0..<random.next(upTo: 12)).map { _ in kinds[random.next(upTo: kinds.count)] + " \(random.next(upTo: 9))" }
            let old = lines.joined(separator: "\n")
            for _ in 0..<random.next(upTo: 4) + 1 {
                let line = kinds[random.next(upTo: kinds.count)] + " \(random.next(upTo: 9))"
                switch random.next(upTo: 3) {
                case 0: lines.insert(line, at: random.next(upTo: lines.count + 1))
                case 1 where !lines.isEmpty: lines.remove(at: random.next(upTo: lines.count))
                default: if !lines.isEmpty { lines[random.next(upTo: lines.count)] = line }
                }
            }
            let new = lines.joined(separator: "\n")
            let editor = EditorHarness(old)
            editor.moveCaret(line: random.next(upTo: max(1, old.components(separatedBy: "\n").count)))
            editor.controller.applyRemote(markdown: new)
            #expect(editor.markdown == EditorHarness(new).markdown, "\(old.debugDescription) to \(new.debugDescription)")
            let problems = EditorFuzzTests.problems(in: editor)
            #expect(problems.isEmpty, "\(problems) after \(old.debugDescription) to \(new.debugDescription)")
        }
    }
}

private struct Random {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next(upTo bound: Int) -> Int {
        guard bound > 0 else { return 0 }
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Int((state >> 33) % UInt64(bound))
    }
}
