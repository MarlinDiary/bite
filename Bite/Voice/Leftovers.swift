import UIKit
import BiteKit

/// Recordings that are over and not all written yet: stopped with no network, or Bite closed in the
/// middle of one (user, 2026-12-28). They're written as soon as they can be, the first one first:
/// with a network again, as Bite is opened, and for as long as the system lets it run out of sight.
/// Their words go on the page where they'd have gone, whatever's been typed there since (see
/// `SaidWords`), and then their sound is deleted.
@MainActor
final class Leftovers {
    static let shared = Leftovers()

    /// The pages, set as Bite starts.
    weak var store: DotStore?
    private let folder: URL
    /// Where streams come from for a recording: none, while Voice Input is off.
    private let source: @MainActor (KeptSound, DotStore) -> SoundWriter.Source?
    /// The one being written.
    private var writer: SoundWriter?
    private var network: NetworkWatch?
    private let time = ExtraTime(for: "What was said")
    /// Those waiting for it to have done what it can for now.
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// How many tries may fail one after another, out of sight, before it waits for a network, or for
    /// Bite to be opened: Bite isn't kept running for nothing. In front, it goes on trying.
    private static let mostFailures = 5
    /// A recording nothing's come of in as long, in seconds, is let go of.
    private static let longestKept: TimeInterval = 30 * 24 * 60 * 60

    /// Those kept in `folder`: another than Bite's own, and another `source` than Soniox, in tests.
    init(folder: URL = KeptSound.defaultFolder, source: @escaping @MainActor (KeptSound, DotStore) -> SoundWriter.Source? = Leftovers.soniox) {
        self.folder = folder
        self.source = source
    }

    private static func soniox(_ sound: KeptSound, for store: DotStore) -> SoundWriter.Source? {
        guard Preferences.allowsVoiceInput, let relay = VoiceRelay.shared else { return nil }
        let page = sound.note.page
        return .soniox(relay, tellsLanguages: TraditionalChinese.isRead()) { [weak store] in
            String((store?.currentPlainText(dot: page) ?? "").suffix(2000))
        }
    }

    /// Takes over a recording that's over, on its way to being written: its last words, still being
    /// made out, are on the page as they were heard.
    func take(_ writer: SoundWriter) {
        rest()
        guard writer.sound.note.waitsTill == nil, writer.refusal == nil else {
            writer.cancel()
            return
        }
        write(with: writer)
    }

    /// Writes what's left, if anything is, unless there's a recording going on.
    func goOn() {
        guard VoiceInput.shared.phase == .idle, let store else { return }
        if let writer {
            writer.tryNow()
            return
        }
        let sounds = KeptSound.all(in: folder)
        for sound in sounds {
            if sound.note.began.timeIntervalSinceNow < -Self.longestKept {
                sound.delete()
                continue
            }
            // Bite closed in the middle, the page may be without the last words written.
            if sound.note.fresh > 0 { Self.write(sound, to: store) }
            guard sound.left > 0 else {
                sound.delete()
                continue
            }
            if let time = sound.note.waitsTill, time > .now { continue }
            guard let source = source(sound, store) else { return }
            VoiceLog.note("\(Int(sound.left)) seconds are left to write of a recording")
            // Those after it on its page with nothing there yet but the same three dots.
            let later = sounds.map(\.note).count {
                $0.page == sound.note.page && $0.began > sound.note.began && $0.last.isEmpty && $0.unsure == sound.note.unsure
            }
            write(with: SoundWriter(sound: sound, writesTraditional: TraditionalChinese.isRead(), source: source), before: later)
            return
        }
    }

    /// Returns once it's done what it can for now.
    func done() async {
        guard writer != nil else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    /// Leaves it for now: a recording's starting, Bite's time is up, or nothing gets through. How far
    /// it's got is noted.
    func rest() {
        writer?.cancel()
        writer = nil
        time.end()
        waiting.forEach { $0.resume() }
        waiting = []
    }

    /// Voice Input is turned off: nothing's sent any more, and no sound is kept.
    func letGo() {
        rest()
        network = nil
        for sound in KeptSound.all(in: folder) { sound.delete() }
    }

    /// `later`, as `SaidWords` has it.
    private func write(with writer: SoundWriter, before later: Int = 0) {
        self.writer = writer
        let sound = writer.sound
        writer.onWords = { [weak self] words, unsure in
            // Not for every word that's made out anew: the page is saved, and sent up, each time.
            guard !words.isEmpty, let store = self?.store else { return }
            Self.write(sound, followedBy: unsure, before: later, to: store)
            self?.writer?.saved()
        }
        writer.isHeldBack = { false }
        writer.onEnd = { [weak self] in
            VoiceLog.note("All of a recording is written")
            // What was still being made out, and was no word after all.
            if let store = self?.store { Self.write(sound, before: later, to: store) }
            sound.delete()
            self?.finish()
        }
        writer.onUsedUp = { [weak self] renewal in
            VoiceAllowance.renewal = renewal
            self?.finish()
        }
        writer.onRefused = { [weak self] _ in self?.rest() }
        writer.onFailure = { [weak self] count in
            if count >= Self.mostFailures, UIApplication.shared.applicationState == .background { self?.rest() }
        }
        // It's told at once whether there's one, and then of every one there is again.
        if network == nil { network = NetworkWatch { [weak self] in self?.goOn() } }
        time.begin { [weak self] in self?.rest() }
        writer.finish()
    }

    /// Done with one, for now or for good: sends its words up, tells the relay how long it took, and
    /// goes on with the next.
    private func finish() {
        writer?.cancel()
        writer = nil
        PageIntents.sendIfOffScreen()
        if let relay = VoiceRelay.shared { VoiceAllowance.report(with: relay) }
        goOn()
        guard writer == nil else { return }
        network = nil
        rest()
    }

    /// Has the page have all the words of `sound` heard for good so far, and after them `unsure`,
    /// those being made out, in place of the ones that were. Done again, it changes nothing.
    static func write(_ sound: KeptSound, followedBy unsure: String = "", before later: Int = 0, to store: DotStore) {
        let note = sound.note
        guard note.fresh > 0 || note.unsure != unsure else { return }
        store.takeSaid(note.last.map(\.text), fresh: note.fresh, inPlaceOf: note.unsure, followedBy: unsure, before: later, on: note.page)
        var written = sound.note
        written.fresh = 0
        written.unsure = unsure
        sound.note = written
    }
}
