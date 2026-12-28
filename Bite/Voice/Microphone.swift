import AVFoundation

/// The device's microphone, as Soniox takes it: 16 kHz mono 16-bit samples, handed on as they're
/// recorded, about a tenth of a second at a time. Used on `MicCapture.queue`.
nonisolated final class Microphone: MicSource, @unchecked Sendable {
    struct NoInput: LocalizedError {
        var errorDescription: String? { String(localized: "There's no microphone to record with.") }
    }

    var onEvent: @Sendable (MicEvent) -> Void = { _ in }
    private let onAudio: @Sendable (Data) -> Void
    private let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    /// A new one each time it's opened: after a call, one from before may not start again.
    private var engine: AVAudioEngine?
    private var converter: AVAudioConverter?
    private var configurationObserver: (any NSObjectProtocol)?
    private var sessionObservers: [any NSObjectProtocol] = []

    init(onAudio: @escaping @Sendable (Data) -> Void) {
        self.onAudio = onAudio
    }

    /// Whether it couldn't be had because something that goes before Bite has it, as a call does:
    /// rather than for there being none to record with.
    static func isTaken(_ error: any Error) -> Bool {
        let codes: [AVAudioSession.ErrorCode] = [.insufficientPriority, .cannotInterruptOthers, .cannotStartRecording, .siriIsRecording, .isBusy]
        return codes.contains { $0.rawValue == (error as NSError).code }
    }

    var isFree: Bool {
        !AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
    }

    func open(_ opening: MicOpening) throws {
        observeSession()
        let session = AVAudioSession.sharedInstance()
        if case .taking(let isInFront) = opening {
            // What's playing stops for it, not to be written down too. Then it lets others play: a
            // video started meanwhile, in another app, would end the recording.
            try session.setCategory(.playAndRecord, mode: .default, options: Self.options)
            // A call that rings leaves it the microphone, as long as calls ring in a banner: one
            // that's taken doesn't.
            try? session.setPrefersNoInterruptionsFromSystemAlerts(true)
            try session.setActive(true)
            // Out of sight, only one that plays alone may start to record.
            if isInFront { try? mix() }
            try startEngine()
            if !isInFront { try? mix() }
        } else {
            try startEngine()
        }
    }

    private static let options: AVAudioSession.CategoryOptions = [.allowBluetoothHFP, .defaultToSpeaker]

    private func mix() throws {
        try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: Self.options.union(.mixWithOthers))
    }

    private func startEngine() throws {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
              let converter = AVAudioConverter(from: inputFormat, to: format) else { throw NoInput() }
        converter.downmix = true
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(inputFormat.sampleRate / 10), format: inputFormat) { [weak self] buffer, _ in
            self?.convert(buffer, with: converter)
        }
        self.engine = engine
        self.converter = converter
        engine.prepare()
        try engine.start()
        VoiceLog.note("Recording with \(AVAudioSession.sharedInstance().currentRoute.inputs.map(\.portType.rawValue)), \(Int(inputFormat.sampleRate)) Hz")
        // A headset put on or taken off changes the input, and stops the engine.
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.tell(.changed)
        }
    }

    func close() {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil
        guard let engine else { return }
        self.engine = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    func giveBack() {
        sessionObservers.forEach(NotificationCenter.default.removeObserver)
        sessionObservers = []
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func tell(_ event: MicEvent) {
        MicCapture.queue.async { [weak self] in self?.onEvent(event) }
    }

    /// Hears from the system that something else takes the microphone, and that it's free again: as
    /// it's said up to iOS 26, and as from iOS 27, whichever comes.
    private func observeSession() {
        guard sessionObservers.isEmpty else { return }
        observe(AVAudioSession.interruptionNotification) { [weak self] note in
            let type = (note[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            VoiceLog.note("Interruption \(type == .began ? "began" : "ended"), reason \(note[AVAudioSessionInterruptionReasonKey] ?? "-"), option \(note[AVAudioSessionInterruptionOptionKey] ?? "-")")
            self?.tell(type == .began ? .taken : .free)
        }
        observe(AVAudioSession.mediaServicesWereResetNotification) { [weak self] _ in self?.tell(.reset) }
        if #available(iOS 27.0, *) {
            observe(AVAudioSession.didBecomeInactiveNotification) { [weak self] note in
                let context = note[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext
                VoiceLog.note("Session inactive, by \(context?.source == .app ? "Bite" : "the system"), reason \(context?.interruptionContext.map { "\($0.reason.rawValue)" } ?? "-")")
                if context?.source != .app { self?.tell(.taken) }
            }
            observe(AVAudioSession.resumptionRecommendationNotification) { [weak self] note in
                let context = note[AVAudioSession.resumptionContextKey] as? AVAudioSession.ResumptionContext
                VoiceLog.note("Resuming \(context?.recommendation == .shouldResume ? "recommended" : "not recommended")")
                self?.tell(.free)
            }
        }
    }

    private func observe(_ name: Notification.Name, _ hear: @escaping @Sendable ([AnyHashable: Any]) -> Void) {
        sessionObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { hear($0.userInfo ?? [:]) })
    }

    private func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter) {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        // The buffer's handed over once; the converter keeps what it hasn't used for the next.
        var isGiven = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if isGiven {
                inputStatus.pointee = .noDataNow
                return nil
            }
            isGiven = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, output.frameLength > 0, let samples = output.int16ChannelData else { return }
        tell(.sound)
        onAudio(Data(bytes: samples[0], count: Int(output.frameLength) * MemoryLayout<Int16>.size))
    }
}
