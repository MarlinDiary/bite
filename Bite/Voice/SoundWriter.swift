import Foundation

/// Has a recording written down, all of it, whatever becomes of the network meanwhile: from the
/// sound that's kept, in one stream for as long as that lasts. Cut off, it goes on in another one
/// from the last word heard for good, once there's a network again, with what was said meanwhile
/// heard in streams of its own, a few at once: Soniox writes hardly faster than people speak
/// (2026-12-28), so a single one would lag behind for ten times as long as the network was gone.
/// Whichever hears them, the words come in the order they were said.
@MainActor
final class SoundWriter {
    /// Where streams and their keys come from: Soniox and Bite's relay, or a test's own.
    struct Source {
        var key: @MainActor () async throws -> VoiceRelay.Key
        /// One that hears the sound from here to there, or for as long as it goes on.
        var stream: @MainActor (_ sound: KeptSound, _ from: Double, _ to: Double?) -> any SoundStream
        /// Told how many seconds of the sound a key has been used for.
        var ran: @MainActor (_ session: String, _ seconds: Double) -> Void = { _, _ in }
        /// How long it waits to try again, after one failure, two, and so on.
        var waits: [Duration] = [.milliseconds(500), .seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(15), .seconds(30)]
    }

    let sound: KeptSound
    /// Words heard for good, in the order they were said, to go on the page after those before; and
    /// how the ones after them read, still being made out, in place of the last ones that were.
    var onWords: (_ words: [WrittenWord], _ unsure: String) -> Void = { _, _ in }
    /// It's over, and all of it is written.
    var onEnd: () -> Void = {}
    /// The day's hour is used, and more's back then. What isn't written yet waits for that.
    var onUsedUp: (Date) -> Void = { _ in }
    /// The relay turned it away, for a reason that asking again doesn't change.
    var onRefused: (String) -> Void = { _ in }
    /// Whether the page can't take words right now, an input method composing on it: those handed on
    /// meanwhile aren't on it yet.
    var isHeldBack: () -> Bool = { false }
    /// A try failed: how many have, one after another. It goes on trying, less and less often.
    var onFailure: (Int) -> Void = { _ in }

    /// How long the recording may go on, in seconds: what's left of the day's hour, as the relay said
    /// last.
    private(set) var limit = RecordingAttributes.longest
    /// When there's more, once that's used.
    private(set) var renewal: Date?
    /// Whether words are held up: the last try to have some written failed, and none has got through
    /// since.
    var isHeldUp: Bool { failures > 0 || sound.note.waitsTill != nil }
    /// Why the relay turned it away last, if it did.
    private(set) var refusal: String?

    /// A stretch of the sound, heard in one stream.
    private struct Stretch {
        let id = UUID()
        let from: Double
        /// Where the next one goes on: none, as long as it's the last and the recording goes on.
        var to: Double?
        /// Has it heard, while it's being: in a stream, once there's a key for one.
        var hearing: Task<Void, Never>?
        var stream: (any SoundStream)?
        /// The relay's name for its key, and since when it's been counted.
        var session: String?
        /// Words heard for good and not handed on yet, and those still being made out.
        var words: [HeardWord] = []
        var unsure: [HeardWord] = []
        /// How far into the recording its stream has heard for good: before `from` to begin with, in
        /// what it hears over.
        var heard = 0.0
        /// All of it is heard.
        var isHeard = false
        /// Its first words have been told from the ones before heard over again.
        var isJoined = false
        /// Words that were still being made out when it was cut off, shown till it's got as far again.
        var left: [HeardWord] = []

        init(from: Double, to: Double? = nil) {
            self.from = from
            self.to = to
        }

        /// How far it's been heard for good, of what's its own.
        var till: Double {
            isHeard ? to ?? heard : max(from, min(heard, to ?? .infinity))
        }

        /// Whether a word is this stretch's to write, not the next one's.
        func has(_ word: HeardWord) -> Bool {
            to.map { word.middle < $0 } ?? true
        }
    }

    private let source: Source
    private var stretches: [Stretch] = []
    /// The words written last, for the next stream's to be joined to.
    private var recent: [HeardWord]
    private var traditional: TraditionalChinese?
    private var spacing = WordSpacing()
    private var lastUnsure = ""
    /// The recording's over: no more sound is coming.
    private var isOver = false
    private var isCancelled = false
    private var failures = 0
    private var retry: Task<Void, Never>?
    /// Seconds each of this recording's keys has been used for, by the relay's name for it.
    private var counted: [String: Double] = [:]
    /// When words were handed on, for a few seconds, and how many: the page may not be saved with
    /// them yet.
    private var handed: [(time: ContinuousClock.Instant, count: Int)] = []
    /// When the page couldn't take words last.
    private var heldBack: ContinuousClock.Instant?

    /// Behind by more than this, in seconds, what was missed is heard in stretches of its own, none
    /// longer than `longest`, with `most` of them heard at once beside the one that goes on.
    private static let behind = 5.0
    private static let longest = 25.0
    private static let most = 3
    /// How much of what comes after a stretch is heard with it.
    private static let after = 1.0
    /// Less sound than this, in seconds, has no word in it.
    private static let breath = 0.05
    /// How long after words are written the page is sure to be saved with them.
    private static let savingTime: Duration = .seconds(5)

    /// Goes on from where `sound` is written to. `writesTraditional`, Chinese comes in traditional
    /// characters.
    init(sound: KeptSound, writesTraditional: Bool, source: Source) {
        self.sound = sound
        self.source = source
        traditional = writesTraditional ? TraditionalChinese() : nil
        let last = sound.note.last
        recent = last.map(\.heard)
        // As they left off.
        _ = written(recent, unsure: [])
    }

    /// The recording's starting: a stream is got ready before there's any sound, its key taking a
    /// moment to come.
    func getReady() {
        guard stretches.isEmpty, !isOver, !isCancelled else { return }
        stretches.append(Stretch(from: sound.length))
        begin()
    }

    /// There's more of the sound, or something's changed that streams may do better in now.
    func goOn() {
        guard !isCancelled else { return }
        plan()
        begin()
        for stretch in stretches { stretch.stream?.more() }
    }

    /// The recording's over: what's left is written, and then it's done.
    func finish() {
        guard !isOver else { return }
        isOver = true
        goOn()
        write()
    }

    /// There's a network again, or the hour's back: tries at once.
    func tryNow() {
        guard !isCancelled, retry != nil || sound.note.waitsTill != nil else { return }
        retry?.cancel()
        retry = nil
        goOn()
    }

    /// The page is saved with all that's been handed on.
    func saved() {
        handed = []
        if sound.note.fresh > 0 { sound.note.fresh = 0 }
    }

    /// Stops writing it.
    func cancel() {
        isCancelled = true
        retry?.cancel()
        for index in stretches.indices {
            // A key still on its way is let come, to be counted (see `hear`).
            guard let stream = stretches[index].stream else { continue }
            stream.cancel()
            stretches[index].hearing?.cancel()
            stretches[index].hearing = nil
            count(index)
        }
        stretches = []
    }

    // MARK: Stretches

    /// Lays out what's to be heard: a stretch that goes on with the recording, or, that far behind,
    /// what was missed in stretches of its own, the one that goes on coming with the next sound.
    /// Stretches at the end that aren't being heard yet are laid out anew, there being more to hear.
    private func plan() {
        let length = sound.length
        var from: Double?
        var left: [HeardWord] = []
        while let last = stretches.last, last.hearing == nil, !last.isHeard {
            from = last.from
            left = last.left + left
            stretches.removeLast()
        }
        if let last = stretches.last, last.to == nil {
            guard isOver else { return }
            stretches[stretches.count - 1].to = length
            last.stream?.finish(at: length)
            return
        }
        let start = from ?? stretches.last?.to ?? sound.note.written
        let missing = length - start
        guard missing > Self.breath else { return }
        if missing <= Self.behind {
            var stretch = Stretch(from: start, to: isOver ? length : nil)
            stretch.left = left
            stretches.append(stretch)
        } else {
            let count = Int((missing / Self.longest).rounded(.up))
            for number in 0..<count {
                var stretch = Stretch(from: start + missing * Double(number) / Double(count),
                                      to: number == count - 1 ? length : start + missing * Double(number + 1) / Double(count))
                stretch.left = left.filter { ($0.middle >= stretch.from || number == 0) && stretch.has($0) }
                stretches.append(stretch)
            }
        }
    }

    /// Has stretches heard that aren't yet: the one that goes on, and the first of the others.
    private func begin() {
        guard retry == nil else { return }
        if let time = sound.note.waitsTill {
            guard time <= .now else { return }
            sound.note.waitsTill = nil
        }
        let waiting = stretches.indices.filter { !stretches[$0].isHeard && stretches[$0].hearing == nil }
        let room = Self.most - stretches.count { $0.hearing != nil && $0.to != nil }
        for index in waiting.filter({ stretches[$0].to == nil }) + waiting.filter({ stretches[$0].to != nil }).prefix(max(0, room)) {
            let id = stretches[index].id
            stretches[index].hearing = Task { [weak self] in await self?.hear(id) }
        }
    }

    private func hear(_ id: UUID) async {
        let before = counted.values.reduce(0, +)
        let key: VoiceRelay.Key
        do {
            key = try await source.key()
        } catch {
            guard !isCancelled, let index = stretches.firstIndex(where: { $0.id == id }) else { return }
            stretches[index].hearing = nil
            couldNotBegin(error)
            return
        }
        // Counted from now on, wanted or not any more: one the relay isn't told of counts as used for
        // all it was given, which is the rest of the day's hour.
        if let session = key.session {
            counted[session] = 0
            source.ran(session, 0)
        }
        guard !isCancelled, let index = stretches.firstIndex(where: { $0.id == id }) else { return }
        limit = min(RecordingAttributes.longest, before + Double(key.seconds))
        renewal = key.renewal
        let stretch = stretches[index]
        // With a little of what comes after it, if there is any, for its last word to be heard whole.
        let isLast = isOver && index == stretches.count - 1
        let stream = source.stream(sound, max(0, stretch.from - Seam.overlap), stretch.to.map { isLast ? $0 : $0 + Self.after })
        VoiceLog.note("Hearing it from \(Int(stretch.from)) s \(stretch.to.map { "to \(Int($0)) s" } ?? "on")")
        stretches[index].stream = stream
        stretches[index].session = key.session
        stream.begin(key: key.apiKey)
        for await event in stream.events {
            guard !isCancelled, let index = stretches.firstIndex(where: { $0.id == id }) else { return }
            switch event {
            case .heard(let words, let unsure, let till):
                gotThrough()
                stretches[index].words += words
                stretches[index].unsure = unsure
                stretches[index].heard = max(stretches[index].heard, till)
                count(index)
                write()
            case .finished(let end):
                gotThrough()
                // It may have ended by itself, no more sound coming, before it was told where to.
                let to = stretches[index].to
                let reached = min(max(end, stretches[index].from), to ?? .infinity)
                stretches[index].to = reached
                stretches[index].isHeard = true
                stretches[index].hearing = nil
                stretches[index].stream = nil
                count(index)
                if let to, to - reached > Self.breath { stretches.insert(Stretch(from: reached, to: to), at: index + 1) }
                write()
                goOn()
            case .failed(let reason):
                VoiceLog.note("Cut off at \(Int(stretches[index].till)) s: \(reason)")
                cutOff(index)
            }
        }
    }

    private func gotThrough() {
        failures = 0
        refusal = nil
    }

    /// A key didn't come.
    private func couldNotBegin(_ error: any Error) {
        if let error = error as? VoiceRelay.UsedUp {
            guard sound.note.waitsTill == nil else { return }
            sound.note.waitsTill = error.renewal
            onUsedUp(error.renewal)
            return
        }
        VoiceLog.note("No key: \(VoiceLog.name(of: error))")
        let message = VoiceRelay.isRefusal(error) ? error.localizedDescription : nil
        let isNews = message != nil && refusal == nil
        refusal = message
        tryLater()
        if isNews, let message { onRefused(message) }
    }

    /// A stream was cut short: what it heard for good stands, and another goes on from there.
    private func cutOff(_ index: Int) {
        stretches[index].hearing = nil
        stretches[index].stream = nil
        count(index)
        var stretch = stretches[index]
        let reached = stretch.till
        var rest = Stretch(from: reached, to: stretch.to)
        let shown = stretch.unsure.last.map(\.end) ?? reached
        rest.left = stretch.unsure.filter { $0.middle >= reached } + stretch.left.filter { $0.middle >= max(shown, reached) }
        stretch.to = reached
        stretch.isHeard = true
        stretch.unsure = []
        stretch.left = []
        stretches[index] = stretch
        if rest.to.map({ $0 - reached > Self.breath }) ?? true { stretches.insert(rest, at: index + 1) }
        write()
        tryLater()
    }

    private func tryLater() {
        guard retry == nil else { return }
        failures += 1
        let wait = source.waits[min(failures, source.waits.count) - 1]
        retry = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            self?.retry = nil
            self?.goOn()
        }
        // What's missing by now shows.
        write()
        onFailure(failures)
    }

    /// Notes how much of the sound a stretch's key has been used for: not what's heard over again.
    private func count(_ index: Int) {
        let stretch = stretches[index]
        guard let session = stretch.session else { return }
        let seconds = stretch.till - stretch.from
        // Not for every word: what's noted is kept, should Bite be closed.
        guard stretch.hearing == nil || seconds - (counted[session] ?? 0) >= 5 else { return }
        guard seconds != counted[session] else { return }
        counted[session] = seconds
        source.ran(session, seconds)
    }

    // MARK: Words

    /// Hands on the words there are, in the order they were said: up to the first stretch that isn't
    /// all heard yet.
    private func write() {
        var words: [HeardWord] = []
        var reached = sound.note.written
        while let stretch = stretches.first, join() {
            let own = stretches[0].words.filter(stretch.has)
            stretches[0].words = []
            words += own
            recent = Array((recent + own).suffix(60))
            reached = max(reached, stretch.till)
            guard stretch.isHeard else { break }
            stretches.removeFirst()
        }
        let (written, unsure) = written(words, unsure: unsureWords)
        if !written.isEmpty || reached != sound.note.written { note(written, till: reached) }
        if !written.isEmpty || unsure != lastUnsure {
            lastUnsure = unsure
            onWords(written, unsure)
        }
        if isOver, stretches.isEmpty, !isCancelled {
            isCancelled = true
            onEnd()
        }
    }

    /// Tells the first stretch's words from the ones before, heard over again: once it's been heard
    /// past those. False till then.
    private func join() -> Bool {
        guard !stretches[0].isJoined else { return true }
        let stretch = stretches[0]
        if let end = recent.last?.end, end > stretch.from - Seam.overlap {
            guard stretch.isHeard || stretch.heard >= end + Seam.reach else { return false }
            stretches[0].words.removeFirst(Seam.repeated(in: stretch.words, after: recent))
        } else {
            // Nobody spoke just before it, or no word was heard whole.
            guard stretch.isHeard || stretch.heard >= stretch.from + 0.2 else { return false }
            stretches[0].words.removeAll { $0.end <= stretch.from - Seam.slack }
        }
        stretches[0].isJoined = true
        return true
    }

    /// The words after those handed on, as well as they're known: those of the first stretch, and
    /// after what's missing yet, the last ones said. What's missing is three dots: more's to come
    /// there.
    private var unsureWords: [HeardWord] {
        guard let first = stretches.first else { return [] }
        var words = first.words + first.unsure
        if !first.isJoined { words.removeFirst(Seam.repeated(in: words, after: recent)) }
        words = words.filter { first.has($0) && $0.end > first.from - Seam.slack }
        let reached = words.last?.end ?? first.from
        words += first.left.filter { $0.middle >= reached }
        let later = stretches.dropFirst().flatMap { stretch in
            (stretch.words + stretch.unsure).filter { $0.middle >= stretch.from && stretch.has($0) }
        }
        let shown = later.suffix(60)
        if let next = shown.first?.start ?? (isLeftBehind ? sound.length : nil) {
            // A space before them in writing that has some.
            let before = (words.last ?? recent.last)?.text.last
            let isSpaced = shown.first?.text.hasPrefix(" ") ?? (before != nil && !WordSpacing.isUnspaced(before))
            words.append(HeardWord(text: isSpaced ? " …" : "…", start: next, end: next))
            words += shown
        }
        return words
    }

    /// Whether what's been said lately isn't heard at all, there being no network, or more to catch
    /// up on than that: not for a moment's delay.
    private var isLeftBehind: Bool {
        guard isHeldUp || stretches.count > 1 else { return false }
        let reached = stretches.map { max($0.till, $0.unsure.last?.end ?? 0, $0.left.last?.end ?? 0) }.max() ?? sound.note.written
        return sound.length - reached > (isOver ? 1 : Self.behind)
    }

    /// Words as they're written: Chinese in the characters the person reads, and spaces where they
    /// go.
    private func written(_ words: [HeardWord], unsure: [HeardWord]) -> ([WrittenWord], String) {
        let all = words + unsure
        let isFinal = Array(repeating: true, count: words.count) + Array(repeating: false, count: unsure.count)
        let texts = traditional?.written(zip(all, isFinal).map { .init(text: $0.text, isFinal: $1, language: $0.language) }) ?? all.map(\.text)
        let written = zip(words, texts).map { word, text in
            WrittenWord(heard: word, text: spacing.written(final: text, pending: "").final)
        }
        return (written, spacing.written(final: "", pending: texts.dropFirst(words.count).joined()).pending)
    }

    /// Notes how far it's written, before the words are on the page: closed in between, Bite finds
    /// out they're missing there (see `Leftovers`).
    private func note(_ words: [WrittenWord], till reached: Double) {
        let now = ContinuousClock.now
        if isHeldBack() { heldBack = now }
        handed.removeAll { now - max($0.time, heldBack ?? $0.time) > Self.savingTime }
        if !words.isEmpty { handed.append((now, words.count)) }
        var note = sound.note
        let fresh = handed.reduce(0) { $0 + $1.count }
        note.written = reached
        note.last = Array((note.last + words).suffix(fresh + 40))
        note.fresh = fresh
        sound.note = note
    }
}
