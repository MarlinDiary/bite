import AVFoundation
import UIKit

/// Voice input: what's said is written at the end of the page as it's said, the words still being
/// made out drawn lighter, and kept as heard once it's stopped (see `tidies`). Started and stopped
/// from the "…" menu, Record and Stop Recording, with no button of its own, the button's dots drawn
/// out into bars that go with the voice while it records (see `RecordingWave`). It belongs to the
/// page it started on, which it goes on writing to as other pages are looked at, and from any of
/// which it can be stopped, but not started again meanwhile. It goes on out of Bite too, shown in
/// the Dynamic Island and on the Lock Screen, and stopped from there (see `RecordingSign`).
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

    @ObservationIgnored private weak var editor: EditorController?
    @ObservationIgnored private weak var window: PageWindow?
    @ObservationIgnored private var capture: MicCapture?
    @ObservationIgnored private var session: SonioxSession?
    @ObservationIgnored private var interruptions: (any NSObjectProtocol)?
    @ObservationIgnored private let sign = RecordingSign()
    /// The recording, till its last words are on the page.
    @ObservationIgnored private var listening: Task<Void, Never>?
    /// Saves the pages and sends them up, set as Bite starts: what's said while Bite is out of
    /// sight is saved as it's over, Bite maybe stopped any moment.
    @ObservationIgnored var saver: (() -> Void)?
    /// The time asked of the system for the last words, out of sight.
    @ObservationIgnored private var lastWordsTime = UIBackgroundTaskIdentifier.invalid
    /// The relay's key for this recording: how long it may run of the device's hour.
    @ObservationIgnored private var key: VoiceRelay.Key?
    /// Seconds of audio recorded, and as many as were last noted for the relay.
    @ObservationIgnored private var recorded = 0.0
    @ObservationIgnored private var noted = 0.0
    /// Why the microphone wouldn't start for this recording, if it wouldn't: said once it's over.
    @ObservationIgnored private var microphoneFailure: String?
    /// How long the last words have, once stopped, before what's been heard is all there is.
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

    /// Turned off in Settings while it records: it stops, and what was heard stays as it was heard,
    /// not sent to be tidied.
    func turnedOff() {
        if case .listening = phase { stop() }
    }

    /// Stopped from the Dynamic Island or the Lock Screen: returns once the last words are on the
    /// page and saved.
    func stopFromOutside() async {
        if case .listening = phase { stop() }
        await listening?.value
        // A sign left by a recording Bite crashed in.
        await sign.tidyUp()?.value
    }

    /// Bite is in front: a word left on the Lock Screen, that a recording stopped, has been seen.
    func cameToFront() {
        sign.tidyUp()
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
        let editor = pager.controllers[page]
        let readsTraditional = TraditionalChinese.isRead()
        let session = SonioxSession(configuration: Self.configuration(heardAgainst: editor.text(limit: 2000), tellsLanguages: readsTraditional),
                                    writesTraditional: readsTraditional)
        let meter = VoiceMeter()
        let capture = MicCapture { [weak self] audio in
            session.send(audio)
            let levels = meter.levels(of: audio)
            let time = Date.timeIntervalSinceReferenceDate
            let seconds = Double(audio.count) / Self.bytesPerSecond
            Task { @MainActor in self?.heard(levels, seconds: seconds, till: time) }
        }
        self.editor = editor
        self.window = window
        self.capture = capture
        self.session = session
        key = nil
        recorded = 0
        noted = 0
        microphoneFailure = nil
        // On the microphone's queue, after the last recording's stopped if it's still stopping,
        // the screen going on meanwhile: starting takes a few tenths of a second, which held the
        // "…" menu still as it closed (user, 2026-12-16). The relay's asked for a key meanwhile.
        MicCapture.queue.async {
            do {
                let audio = AVAudioSession.sharedInstance()
                try audio.setCategory(.record, mode: .default, options: [.allowBluetoothHFP])
                try audio.setActive(true)
                try capture.start()
            } catch {
                let message = error.localizedDescription
                Task { @MainActor in self.couldNotRecord(with: capture, because: message) }
            }
        }
        editor.beginDictation()
        let now = Date.now
        phase = .listening(page: page, since: now)
        sign.begin(page: page, name: PageWindows.shared.title(of: page), start: now)
        // A call or Siri taking the microphone stops it, as a tap would.
        interruptions = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init) == .began
            MainActor.assumeIsolated {
                if began { self?.stop(.interrupted) }
            }
        }
        listening = Task { await listen(to: session, with: relay) }
    }

    /// The microphone wouldn't start for `capture`'s recording: it's over there and then, saying
    /// why once it is, unless it's been stopped meanwhile.
    private func couldNotRecord(with capture: MicCapture, because message: String) {
        guard capture === self.capture, case .listening(let page, _) = phase else { return }
        microphoneFailure = message
        phase = .finishing(page: page)
        stopRecording(.stopped)
        session?.cancel()
    }

    /// Stops listening: the last words come, and then what was said is tidied.
    private func stop(_ end: RecordingSign.End = .stopped) {
        guard case .listening(let page, _) = phase else { return }
        phase = .finishing(page: page)
        stopRecording(end)
        session?.finish()
        let session = session
        Task {
            try? await Task.sleep(for: Self.lastWordsWait)
            session?.cancel()
        }
    }

    private func stopRecording(_ end: RecordingSign.End) {
        // Out of sight, the system stops Bite soon after the microphone: time for the last words.
        if lastWordsTime == .invalid {
            lastWordsTime = UIApplication.shared.beginBackgroundTask(withName: "Last words") { [weak self] in
                MainActor.assumeIsolated { self?.endLastWordsTime() }
            }
        }
        sign.end(end)
        let capture = capture
        self.capture = nil
        heard = []
        if let interruptions { NotificationCenter.default.removeObserver(interruptions) }
        interruptions = nil
        // Off the main thread, as it takes a while; music stopped for it plays on.
        MicCapture.queue.async {
            capture?.stop()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func endLastWordsTime() {
        guard lastWordsTime != .invalid else { return }
        UIApplication.shared.endBackgroundTask(lastWordsTime)
        lastWordsTime = .invalid
    }

    private func listen(to session: SonioxSession, with relay: VoiceRelay) async {
        var failure: String?
        var renewal: Date?
        let reports = VoiceAllowance.reports
        do {
            let key = try await relay.sonioxKey(reports: reports)
            VoiceAllowance.heard(reports)
            self.key = key
            session.connect(key: key.apiKey)
            stopIfUsedUp()
        } catch let error as VoiceRelay.UsedUp {
            VoiceAllowance.heard(reports)
            renewal = error.renewal
            session.cancel()
        } catch {
            failure = error.localizedDescription
            session.cancel()
        }
        for await event in session.events {
            switch event {
            case .words(let final, let pending):
                editor?.dictate(final, pending: pending)
            case .finished:
                break
            case .failed(let message):
                // Once stopped, the words were coming to an end anyway.
                if case .listening = phase { failure = message }
            }
        }
        // Cut short while listening, what was heard is tidied as when stopped.
        if case .listening(let page, _) = phase {
            phase = .finishing(page: page)
            stopRecording(.cutShort)
        }
        // How long it ran, for the relay to count against the device's hour.
        if let session = key?.session {
            VoiceAllowance.ran(session, seconds: recorded)
            report(with: relay)
        }
        key = nil
        await tidy(with: relay)
        self.session = nil
        phase = .idle
        if UIApplication.shared.applicationState != .active { saver?() }
        endLastWordsTime()
        if let renewal, let window {
            VoiceAllowance.renewal = renewal
            showUsedUp(till: renewal, in: window)
        } else if let failure = microphoneFailure ?? failure, let window {
            show(message: failure, in: window)
        }
    }

    /// Sends the relay what it hasn't heard of how long recordings ran; what doesn't reach it goes
    /// with the next recording's key.
    private func report(with relay: VoiceRelay) {
        let reports = VoiceAllowance.reports
        guard !reports.isEmpty else { return }
        Task {
            guard (try? await relay.report(reports)) != nil else { return }
            VoiceAllowance.heard(reports)
        }
    }

    /// Stops a recording that's run all the relay gave it, the device's hour used, saying when
    /// it's back.
    private func stopIfUsedUp() {
        guard case .listening = phase, let key, recorded >= Double(key.seconds) - 1 else { return }
        let renewal = key.renewal ?? .now.addingTimeInterval(24 * 60 * 60)
        VoiceAllowance.renewal = renewal
        stop(.cutShort)
        if let window { showUsedUp(till: renewal, in: window) }
    }

    /// Puts what was said, tidied, in its place. Not tidied, it stays as it was heard.
    private func tidy(with relay: VoiceRelay) async {
        guard let editor else { return }
        editor.settleDictation()
        guard Self.tidies, Preferences.allowsVoiceInput, let said = editor.dictatedMarkdown else {
            editor.endDictation()
            return
        }
        let page = editor.markdownBeforeDictation(limit: 4000)
        let tidied = try? await relay.tidy(said, after: page, speakers: 1)
        editor.endDictation(replacingWith: tidied, ifStill: said)
    }

    /// Levels just heard, the last of them at `time`, a fiftieth of a second apart, in `seconds`
    /// of audio.
    private func heard(_ levels: [[Double]], seconds: Double, till time: TimeInterval) {
        guard isRecording else { return }
        for (index, block) in levels.enumerated() {
            heard.append((time - Double(levels.count - 1 - index) * VoiceMeter.blockDuration, block))
        }
        heard.removeAll { time - $0.time > 1 }
        recorded += seconds
        // Noted as it goes, for the relay to hear even if Bite's closed before it's stopped.
        if let session = key?.session, recorded - noted >= 5 {
            noted = recorded
            VoiceAllowance.ran(session, seconds: recorded)
        }
        stopIfUsedUp()
    }

    /// 16 kHz mono 16-bit samples, as `MicCapture` hands them on.
    private nonisolated static let bytesPerSecond = 32000.0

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

    /// What Soniox is told first: the model, the audio's format, the languages to expect, and
    /// `text`, the page, for names and words on it to be heard as written there. `tellsLanguages`,
    /// each word comes with the language it was said in.
    private static func configuration(heardAgainst text: String, tellsLanguages: Bool) -> [String: Any] {
        var configuration: [String: Any] = [
            "model": "stt-rt-v5",
            "audio_format": "pcm_s16le",
            "sample_rate": 16000,
            "num_channels": 1,
            "language_hints": languageHints,
            // Words go final as soon as the speaker pauses, rather than waiting on what comes
            // next: less of the end of what's said is still being made out.
            "enable_endpoint_detection": true,
        ]
        if tellsLanguages { configuration["enable_language_identification"] = true }
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            configuration["context"] = ["text": text]
        }
        return configuration
    }

    /// The languages the person reads, as Soniox names them, English among them: Chinese is
    /// spoken with English words in it (user, 2026-11-01).
    private static var languageHints: [String] {
        var hints: [String] = []
        for language in Locale.preferredLanguages {
            guard let code = Locale(identifier: language).language.languageCode?.identifier, !hints.contains(code) else { continue }
            hints.append(code)
        }
        if !hints.contains("en") { hints.append("en") }
        return Array(hints.prefix(4))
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
