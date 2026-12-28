import AVFoundation
import os
import UIKit

/// Voice input: what's said is written at the end of the page as it's said, the words still being
/// made out drawn lighter, and kept as heard once it's stopped (see `tidies`). Started and stopped
/// from the "…" menu, Record and Stop Recording, with no button of its own, the button's dots drawn
/// out into bars that go with the voice while it records (see `RecordingWave`). It belongs to the
/// page it started on, which it goes on writing to as other pages are looked at, and from any of
/// which it can be stopped, but not started again meanwhile. It goes on out of Bite too, shown in
/// the Dynamic Island and on the Lock Screen, and stopped from there (see `RecordingSign`).
///
/// It goes on whatever happens meanwhile (user, 2026-12-28). A call that's taken, Siri or an alarm
/// pauses it, and it goes on once they're done (see `MicCapture`). What's said is kept on the device
/// till it's written: with no network it's recorded all the same, and written once there's one
/// again (see `SoundWriter`), also after it's been stopped, or Bite closed (see `Leftovers`).
@MainActor @Observable
final class VoiceInput {
    static let shared = VoiceInput()

    enum Phase: Equatable {
        case idle
        /// Listening since `since`, writing on `page`.
        case listening(page: Int, since: Date)
        /// Stopped: the last words being heard, and the page tidied.
        case finishing(page: Int)
    }

    private(set) var phase = Phase.idle

    /// Whether it's paused, something else having the microphone: it goes on by itself.
    private(set) var isPaused = false

    /// Whether what was said is tidied by Claude once it's stopped, into what one person speaking
    /// meant to write, in the page's own kind of lines. Off for now, what's heard being what's
    /// written (user, 2026-11-01); the relay's tidy stays for when it's back, and Bite's question
    /// before recording names Claude only while it's on (see `VoiceConsentSheet`).
    static let tidies = false

    /// Whether it's recording: the "…" button's dots are bars that go with the voice meanwhile
    /// (see `RecordingWave`).
    var isRecording: Bool {
        if case .listening = phase { true } else { false }
    }

    /// What's been heard this last second, in `VoiceMeter`'s bands, a fiftieth of a second at a
    /// time, each when it was heard: read as the bars are drawn rather than watched, changing as
    /// often as it does.
    @ObservationIgnored private var heard: [(time: TimeInterval, levels: [Double])] = []

    /// Whether Bite has voice input: built with its relay, on a device that can show the relay
    /// it's Bite (see `RelayPass`).
    var isAvailable: Bool {
        VoiceRelay.shared != nil && RelayPass.isAvailable
    }

    /// One recording, from Record till its last words are on the page, or left to `Leftovers`.
    private final class Recording {
        let page: Int
        let sound: KeptSound
        let writer: SoundWriter
        let relay: VoiceRelay
        /// The page's editor in the window it was started in, or, that closed since, in another.
        weak var editor: EditorController?
        weak var window: PageWindow?
        var capture: MicCapture?
        var network: NetworkWatch?
        var pausedAt: Date?
        /// What there's to say once it's over.
        var notice: Notice?
        /// Voice Input's been turned off: nothing more is written, and its sound isn't kept.
        var isLetGo = false
        /// Waits for the last words.
        var lastWords: Task<Void, Never>?

        init(page: Int, sound: KeptSound, writer: SoundWriter, relay: VoiceRelay, editor: EditorController, window: PageWindow) {
            self.page = page
            self.sound = sound
            self.writer = writer
            self.relay = relay
            self.editor = editor
            self.window = window
        }
    }

    /// What's said once a recording's over that didn't just stop.
    private enum Notice {
        case usedUp(till: Date)
        case failed(String)
        case offline
    }

    @ObservationIgnored private var recording: Recording?
    @ObservationIgnored private let sign = RecordingSign()
    /// Out of sight: for the last words, once it's stopped, and to get the microphone back.
    @ObservationIgnored private let time = ExtraTime(for: "Last words")
    /// Those waiting for it to be over.
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []
    /// Saves the pages and sends them up, set as Bite starts: what's said while Bite is out of
    /// sight is saved as it's over, Bite maybe stopped any moment.
    @ObservationIgnored var saver: (() -> Void)?
    /// How long the last words have, once stopped, before the rest is left to be written meanwhile.
    private static let lastWordsWait: Duration = .seconds(5)

    private init() {}

    /// Starts listening on `page`, or stops, from whichever page's menu.
    func toggle(page: Int, in window: PageWindow) {
        switch phase {
        case .idle: start(page: page, in: window)
        case .listening: stop()
        case .finishing: break
        }
    }

    /// Turned off in Settings: a recording stops, and what's been written of it stays. Nothing more
    /// is sent, and no sound is kept.
    func turnedOff() {
        if let recording {
            recording.isLetGo = true
            if isRecording { stop() } else { over(recording, isWritten: false) }
        }
        Leftovers.shared.letGo()
    }

    /// Stopped from the Dynamic Island or the Lock Screen: returns once the last words are on the
    /// page and saved.
    func stopFromOutside() async {
        if case .listening = phase { stop() }
        if phase != .idle { await withCheckedContinuation { waiting.append($0) } }
        // A sign left by a recording Bite was closed in, and what it left to write.
        await sign.tidyUp()?.value
        Leftovers.shared.goOn()
    }

    /// Told to go on from the Dynamic Island or the Lock Screen, not having got the microphone back
    /// by itself: returns once it has, or couldn't this time either.
    func goOnFromOutside() async {
        guard case .listening = phase, let recording, let capture = recording.capture else {
            // Bite was closed meanwhile, and the recording's over.
            await sign.tidyUp(sayingSo: true)?.value
            Leftovers.shared.goOn()
            return
        }
        // Whoever asks has it in mind, however long it's been.
        if isPaused { recording.pausedAt = .now }
        MicCapture.queue.async { capture.goOn() }
        for _ in 0..<30 where isPaused { try? await Task.sleep(for: .milliseconds(100)) }
    }

    /// Bite is in front: a word left on the Lock Screen, that a recording stopped, has been seen. A
    /// paused one goes on, if it can now, and what's left of those before is written.
    func cameToFront() {
        sign.tidyUp()
        guard let recording, let capture = recording.capture else {
            Leftovers.shared.goOn()
            return
        }
        guard !hasBeenLeft(recording) else {
            stop(.left)
            return
        }
        MicCapture.queue.async { capture.moved(toFront: true) }
    }

    /// Bite's out of sight, where it may take the microphone back only in some ways.
    func wentOutOfSight() {
        guard let capture = recording?.capture else { return }
        MicCapture.queue.async { capture.moved(toFront: false) }
    }

    /// Voice input just allowed: the key the relay knows Bite by is attested now, so the first
    /// recording doesn't wait for Apple.
    func prepare() {
        guard let relay = VoiceRelay.shared else { return }
        Task { await RelayPass.shared.prepare(relay: relay) }
    }

    private func start(page: Int, in window: PageWindow) {
        // Nothing goes to Soniox or Claude till that's allowed.
        guard Preferences.allowsVoiceInput else {
            window.recordingAsked = RecordingAsked(page: page)
            return
        }
        guard let relay = VoiceRelay.shared, let pager = window.pager, pager.controllers.indices.contains(page) else { return }
        // The hour's used, as the relay said last.
        if let renewal = VoiceAllowance.renewal {
            guard renewal <= .now else {
                showUsedUp(till: renewal, in: window)
                return
            }
            VoiceAllowance.renewal = nil
        }
        switch AVAudioApplication.shared.recordPermission {
        case .undetermined:
            Task {
                if await AVAudioApplication.requestRecordPermission() {
                    if phase == .idle { start(page: page, in: window) }
                } else {
                    showMicrophoneOff(in: window)
                }
            }
            return
        case .denied:
            showMicrophoneOff(in: window)
            return
        default:
            break
        }
        // What's left of a recording before waits for this one.
        Leftovers.shared.rest()
        let editor = pager.controllers[page]
        let sound = KeptSound(page: page)
        let readsTraditional = TraditionalChinese.isRead()
        let writer = SoundWriter(sound: sound, writesTraditional: readsTraditional,
                                 source: .soniox(relay, tellsLanguages: readsTraditional) { [weak editor] in editor?.text(limit: 2000) ?? "" })
        let recording = Recording(page: page, sound: sound, writer: writer, relay: relay, editor: editor, window: window)
        self.recording = recording
        follow(writer, of: recording)
        recording.network = NetworkWatch { [weak writer] in writer?.tryNow() }
        #if DEBUG
        VoiceTrial.recordingStarted { [weak writer] in writer?.tryNow() }
        #endif
        let capture = MicCapture(source: microphone(for: recording)) { [weak self, weak recording] change in
            Task { @MainActor in
                if let recording { self?.changed(change, in: recording) }
            }
        }
        recording.capture = capture
        // On the microphone's queue, after the last recording's stopped if it's still stopping,
        // the screen going on meanwhile: starting takes a few tenths of a second, which held the
        // "…" menu still as it closed (user, 2026-12-16). The relay's asked for a key meanwhile.
        MicCapture.queue.async { capture.start() }
        editor.beginDictation()
        let now = Date.now
        phase = .listening(page: page, since: now)
        sign.begin(page: page, name: PageWindows.shared.title(of: page), start: now)
        writer.getReady()
    }

    /// What it's recorded with: the device's microphone, its sound kept, measured for the bars, and
    /// told of, as it comes.
    private func microphone(for recording: Recording) -> any MicSource {
        let sound = recording.sound
        let meter = VoiceMeter()
        let last = OSAllocatedUnfairLock(initialState: TimeInterval.infinity)
        let hear: @Sendable (Data) -> Void = { [weak self, weak recording] audio in
            let time = Date.timeIntervalSinceReferenceDate
            let isAfterBreak = last.withLock { last in
                defer { last = time }
                return time - last > 1
            }
            sound.append(audio, afterBreak: isAfterBreak)
            let levels = meter.levels(of: audio)
            Task { @MainActor in
                if let recording { self?.heard(levels, till: time, in: recording) }
            }
        }
        #if DEBUG
        if let file = SpokenFile.url { return SpokenFile(file, onAudio: hear) }
        #endif
        return Microphone(onAudio: hear)
    }

    /// Levels just heard, the last of them at `time`, a fiftieth of a second apart.
    private func heard(_ levels: [[Double]], till time: TimeInterval, in recording: Recording) {
        guard recording === self.recording, isRecording else { return }
        // The last of it, come after it was paused, would leave the bars as they were just then.
        if !isPaused {
            for (index, block) in levels.enumerated() {
                heard.append((time - Double(levels.count - 1 - index) * VoiceMeter.blockDuration, block))
            }
            heard.removeAll { time - $0.time > 1 }
        }
        recording.writer.goOn()
        stopIfUsedUp()
    }

    /// Something's become of the microphone.
    private func changed(_ change: MicCapture.Change, in recording: Recording) {
        guard recording === self.recording, isRecording else { return }
        switch change {
        case .paused:
            isPaused = true
            heard = []
            recording.pausedAt = .now
            // For the last words before it, and for what's over soon, as Siri is.
            time.begin { [weak self] in self?.saver?() }
            sign.pause(after: recording.sound.length)
        case .tries:
            time.begin { [weak self] in self?.saver?() }
        case .goesOn:
            let isLeft = hasBeenLeft(recording)
            isPaused = false
            recording.pausedAt = nil
            time.end()
            if isLeft {
                stop(.left)
            } else {
                sign.goOn(after: recording.sound.length)
            }
        case .waits(let error):
            if UIApplication.shared.applicationState == .background {
                sign.pause(after: recording.sound.length, sayingSo: true)
                saver?()
            } else if !Microphone.isTaken(error) {
                stop(.cutShort, because: .failed(error.localizedDescription))
            }
            time.end()
        case .lost(let error):
            stop(.cutShort, because: .failed(error.localizedDescription))
        }
    }

    /// Whether it's been paused for so long that it's over: nobody has it in mind any more.
    private func hasBeenLeft(_ recording: Recording) -> Bool {
        recording.pausedAt.map { -$0.timeIntervalSinceNow > RecordingSign.longestPause } ?? false
    }

    // MARK: Writing

    private func follow(_ writer: SoundWriter, of recording: Recording) {
        writer.onWords = { [weak self, weak recording] words, unsure in
            if let recording { self?.write(words, unsure: unsure, of: recording) }
        }
        writer.isHeldBack = { [weak recording] in recording?.editor?.holdsBackWords ?? false }
        writer.onEnd = { [weak self, weak recording] in
            if let recording { self?.over(recording, isWritten: true) }
        }
        writer.onUsedUp = { [weak self, weak recording] renewal in
            VoiceAllowance.renewal = renewal
            if let recording { self?.cutShort(recording, because: .usedUp(till: renewal)) }
        }
        writer.onRefused = { [weak self, weak recording] message in
            if let recording { self?.cutShort(recording, because: .failed(message)) }
        }
        writer.onFailure = { [weak self, weak recording] _ in
            // Recording, it goes on, and is written later; stopped, there's nothing to wait for.
            if let recording, self?.isRecording == false { self?.over(recording, isWritten: false) }
        }
    }

    /// Writes words on the page, in its editor. Its window closed since, they go on it as they do
    /// from outside, and then in another window's editor, if there's one.
    private func write(_ words: [WrittenWord], unsure: String, of recording: Recording) {
        guard recording === self.recording else { return }
        if let editor = recording.editor {
            editor.dictate(words.map(\.text).joined(), pending: unsure)
            return
        }
        guard let store = Leftovers.shared.store else { return }
        Leftovers.write(recording.sound, to: store)
        guard let editor = PageWindows.shared.editor(of: recording.page) else { return }
        recording.editor = editor
        editor.beginDictation(after: recording.sound.note.last.map(\.text).joined())
        editor.dictate("", pending: unsure)
    }

    /// Stops a recording that's run all the relay gave it, the device's hour used, saying when
    /// it's back.
    private func stopIfUsedUp() {
        guard case .listening = phase, let recording, recording.sound.length >= recording.writer.limit - 1 else { return }
        let renewal = recording.writer.renewal ?? .now.addingTimeInterval(24 * 60 * 60)
        VoiceAllowance.renewal = renewal
        stop(.cutShort, because: .usedUp(till: renewal))
    }

    /// No more can be written for now.
    private func cutShort(_ recording: Recording, because notice: Notice) {
        guard recording === self.recording else { return }
        if isRecording {
            stop(.cutShort, because: notice)
        } else {
            recording.notice = notice
            over(recording, isWritten: false)
        }
    }

    // MARK: Stopping

    /// Stops listening: the last words come, and then what was said is tidied.
    private func stop(_ end: RecordingSign.End = .stopped, because notice: Notice? = nil) {
        guard case .listening(let page, _) = phase, let recording else { return }
        phase = .finishing(page: page)
        isPaused = false
        heard = []
        recording.notice = notice
        // Out of sight, the system stops Bite soon after the microphone: time for the last words.
        time.begin()
        sign.end(end)
        recording.sound.close()
        VoiceLog.note("Stopped after \(Int(recording.sound.length)) seconds, \(Int(recording.sound.left)) of them still to write")
        // Off the main thread, as it takes a while; music stopped for it plays on.
        let capture = recording.capture
        recording.capture = nil
        MicCapture.queue.async { capture?.stop() }
        // All of it's written, or there's nothing, the microphone not having started.
        guard recording.sound.left > 0 else {
            over(recording, isWritten: true)
            return
        }
        if !recording.isLetGo { recording.writer.finish() }
        guard self.recording === recording else { return }
        guard !recording.isLetGo, !recording.writer.isHeldUp else {
            over(recording, isWritten: false)
            return
        }
        recording.lastWords = Task { [weak self] in
            try? await Task.sleep(for: Self.lastWordsWait)
            guard !Task.isCancelled else { return }
            self?.over(recording, isWritten: false)
        }
    }

    /// It's over: all of it is written, or it's left to be, as soon as it can (see `Leftovers`).
    private func over(_ recording: Recording, isWritten: Bool) {
        guard recording === self.recording else { return }
        self.recording = nil
        recording.lastWords?.cancel()
        recording.network = nil
        if isWritten, Self.tidies, Preferences.allowsVoiceInput, let editor = recording.editor, let said = editor.dictatedMarkdown {
            Task {
                let page = editor.markdownBeforeDictation(limit: 4000)
                let tidied = try? await recording.relay.tidy(said, after: page, speakers: 1)
                editor.endDictation(replacingWith: tidied, ifStill: said)
                close(recording, isWritten: true)
            }
            return
        }
        Self.leave(recording.sound, in: recording.editor, isWritten: isWritten, isNothing: isNothing(recording), store: Leftovers.shared.store)
        close(recording, isWritten: isWritten)
    }

    /// Leaves on its page what's been written of a recording that's over: with the words still being
    /// made out, as they were heard last, whose place those heard for good take later (see
    /// `Leftovers`), or, `isNothing`, without the dots that say there's more to come.
    static func leave(_ sound: KeptSound, in editor: EditorController?, isWritten: Bool, isNothing: Bool, store: DotStore?) {
        if isNothing { editor?.dictate("", pending: "") }
        if let editor, !editor.holdsBackWords {
            if !isWritten { sound.note.unsure = editor.wordsBeingMadeOut }
            editor.settleDictation()
            editor.endDictation()
            return
        }
        // Words the page can't take yet, an input method composing on it, go on it from outside, which
        // waits for that, in place of those being made out that are there. So do the last ones of a
        // window that's closed.
        var unsure = ""
        if let editor {
            if !isWritten { unsure = editor.wordsHeardLast }
            sound.note.unsure = editor.wordsBeingMadeOut
            editor.endDictation()
        }
        if let store { Leftovers.write(sound, followedBy: unsure, to: store) }
    }

    /// Whether nothing much was said, and it can't be written before long: it's let go of.
    private func isNothing(_ recording: Recording) -> Bool {
        let sound = recording.sound
        return sound.note.last.isEmpty && sound.length < 5 && (recording.writer.refusal != nil || sound.note.waitsTill != nil)
    }

    private func close(_ recording: Recording, isWritten: Bool) {
        saver?()
        let writer = recording.writer
        writer.saved()
        VoiceAllowance.report(with: recording.relay)
        phase = .idle
        if isWritten || recording.isLetGo || isNothing(recording) {
            writer.cancel()
            recording.sound.delete()
            // One from before had to wait for this one.
            Leftovers.shared.goOn()
        } else {
            Leftovers.shared.take(writer)
        }
        time.end()
        waiting.forEach { $0.resume() }
        waiting = []
        let isOffline = !isWritten && !recording.isLetGo && writer.isHeldUp && UIApplication.shared.applicationState != .background
        guard let notice = recording.notice ?? (isOffline ? .offline : nil),
              let window = recording.window ?? PageWindows.shared.front else { return }
        switch notice {
        case .usedUp(let renewal): showUsedUp(till: renewal, in: window)
        case .failed(let message): show(message: message, in: window)
        case .offline: showOffline(in: window)
        }
    }

    /// How loud each of `VoiceMeter`'s bands was at `time`, from 0 to 1, between the fiftieths of a
    /// second heard either side of it: none, nothing heard yet.
    func levels(at time: TimeInterval) -> [Double]? {
        guard let first = heard.first, let last = heard.last else { return nil }
        guard let next = heard.firstIndex(where: { $0.time > time }) else { return last.levels }
        guard next > 0 else { return first.levels }
        let before = heard[next - 1]
        let after = heard[next]
        let along = (time - before.time) / (after.time - before.time)
        return zip(before.levels, after.levels).map { $0 + ($1 - $0) * along }
    }

    // MARK: Alerts

    private func showMicrophoneOff(in window: PageWindow) {
        let alert = UIAlertController(title: String(localized: "Microphone Off"),
                                      message: String(localized: "To write what you say, allow Bite to use the microphone in Settings."),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Settings"), style: .default) { _ in
            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
            UIApplication.shared.open(url)
        })
        present(alert, in: window)
    }

    /// The device's hour of voice input is used: a minute's back at `renewal`.
    private func showUsedUp(till renewal: Date, in window: PageWindow) {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        let when = formatter.localizedString(for: max(renewal, .now.addingTimeInterval(60)), relativeTo: .now)
        let alert = UIAlertController(title: String(localized: "Daily Limit Reached"),
                                      message: String(localized: "Bite records up to an hour a day. You can record again \(when)."),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, in: window)
    }

    /// Stopped with no network: some of what was said isn't on the page yet, and will be.
    private func showOffline(in window: PageWindow) {
        let alert = UIAlertController(title: String(localized: "You're Offline"),
                                      message: String(localized: "What you said is kept on this device, and written on the page once you're online again."),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, in: window)
    }

    private func show(message: String, in window: PageWindow) {
        let alert = UIAlertController(title: String(localized: "Recording Stopped"), message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, in: window)
    }

    private func present(_ alert: UIAlertController, in window: PageWindow) {
        var shown = window.window?.rootViewController
        while let presented = shown?.presentedViewController, !presented.isBeingDismissed {
            shown = presented
        }
        shown?.present(alert, animated: true)
    }
}
