import Foundation
import Testing
import BiteKit
@testable import Bite

/// What a recording leaves on its page as it's over (see `VoiceInput.leave`), and what the words heard
/// later make of that.
@MainActor
struct RecordingEndTests {
    /// Stopped with words still being made out: they stay, and those heard for good take their place.
    @Test func theLastWordsStayTillTheyreHeardForGood() {
        let trial = Trial("Notes")
        trial.hear("We meet at", unsure: " the stat")
        trial.leave()
        #expect(trial.page == "Notes\nWe meet at the stat")
        trial.hearLater(" the station", unsure: " tom")
        #expect(trial.page == "Notes\nWe meet at the station tom")
        trial.hearLater(" tomorrow")
        #expect(trial.page == "Notes\nWe meet at the station tomorrow")
    }

    /// Stopped while an input method composes on the page, which couldn't take the last words: they go on
    /// it once it's done, and nothing stays of how they were being made out before.
    @Test func stoppedWhileComposingNothingStaysOfWhatWasMadeOut() {
        let trial = Trial("Notes")
        trial.hear("We meet at", unsure: " the stat")
        trial.page.moveCaret(line: 0)
        trial.page.startComposing("ni")
        trial.hear(" the station", unsure: " tom")
        #expect(trial.page.controller.holdsBackWords)
        trial.leave()
        trial.hearLater(" tomorrow", unsure: " mor")
        trial.page.compose([], commit: "你")
        #expect(trial.page == "Notes你\nWe meet at the station tomorrow mor")
        trial.hearLater(" morning.")
        #expect(trial.page == "Notes你\nWe meet at the station tomorrow morning.")
    }

    /// The same with all of it heard by then.
    @Test func writtenToTheEndWhileComposingItsAllThere() {
        let trial = Trial("Notes")
        trial.hear("We meet at", unsure: " the stat")
        trial.page.moveCaret(line: 0)
        trial.page.startComposing("ni")
        trial.hear(" the station.", unsure: "")
        trial.leave(isWritten: true)
        trial.page.compose([], commit: "你")
        #expect(trial.page == "Notes你\nWe meet at the station.")
    }

    /// With no network, three dots stay for what's to come. Turned away after a word or two, nothing's to
    /// come, and they go.
    @Test(arguments: [false, true]) func dotsStayOnlyForWhatsToCome(isComposing: Bool) {
        for isNothing in [false, true] {
            let trial = Trial("Notes")
            trial.hear("", unsure: "…")
            if isComposing {
                trial.page.moveCaret(line: 0)
                trial.page.startComposing("ni")
            }
            trial.leave(isNothing: isNothing)
            if isComposing { trial.page.compose([], commit: "你") }
            let notes = isComposing ? "Notes你" : "Notes"
            #expect(trial.page.markdown.trimmingCharacters(in: .newlines) == (isNothing ? notes : notes + "\n…"))
            guard !isNothing else { continue }
            #expect(trial.sound.note.unsure == "…")
            trial.hearLater("Said on a train.")
            #expect(trial.page == notes + "\nSaid on a train.")
        }
    }
}

/// A recording on a page, its words told as the writer tells them.
@MainActor
private final class Trial {
    private let trial: PageTrial
    let sound: KeptSound
    private let folder = FileManager.default.temporaryDirectory.appending(path: "voice-\(UUID().uuidString)", directoryHint: .isDirectory)

    var page: EditorHarness { trial.editor }

    init(_ markdown: String) {
        trial = PageTrial(markdown)
        sound = KeptSound(page: 0, in: folder)
        page.controller.beginDictation()
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    private func note(_ words: String) {
        guard !words.isEmpty else { return }
        sound.note.last.append(WrittenWord(heard: HeardWord(text: words, start: 0, end: 1), text: words))
        sound.note.fresh += 1
    }

    /// While it's recorded.
    func hear(_ words: String, unsure: String) {
        note(words)
        page.controller.dictate(words, pending: unsure)
        // The page is saved with them, if it could take them.
        trial.store.reportPendingEdits()
        if !page.controller.holdsBackWords { sound.note.fresh = 0 }
    }

    func leave(isWritten: Bool = false, isNothing: Bool = false) {
        VoiceInput.leave(sound, in: page.controller, isWritten: isWritten, isNothing: isNothing, store: trial.store)
    }

    /// Once it's over.
    func hearLater(_ words: String, unsure: String = "") {
        note(words)
        Leftovers.write(sound, followedBy: unsure, to: trial.store)
    }
}

/// The page reads so, in its editor.
@MainActor
private func == (page: EditorHarness, markdown: String) -> Bool {
    page.markdown == markdown
}
