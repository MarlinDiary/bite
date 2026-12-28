#if DEBUG
import AVFoundation

/// Voice input where nobody can speak to it and nobody calls, as in the simulator: `-dictateFile
/// <path>` records a file of 16 kHz mono 16-bit samples instead of the microphone, at the pace it
/// was said, and silence after. `-voiceDrop 10-25,40-60` has no network from the 10th second of the
/// recording to the 25th, and so on, `-voiceInterrupt 12-20` a call that's taken then, and with
/// `-voiceRefuse 20-90` the microphone can't be had back till then, though it's said to be free.
nonisolated final class SpokenFile: MicSource, @unchecked Sendable {
    /// The file to record, if there is one.
    static let url: URL? = argument("-dictateFile").map { URL(fileURLWithPath: $0) }

    var onEvent: @Sendable (MicEvent) -> Void = { _ in }
    private let samples: Data
    private let onAudio: @Sendable (Data) -> Void
    private var start = 0
    private var playback: Task<Void, Never>?
    private var silence: AVAudioPlayer?
    private var calls: [Task<Void, Never>] = []
    private var isInCall = false
    private var opened: ContinuousClock.Instant?

    init(_ url: URL, onAudio: @escaping @Sendable (Data) -> Void) {
        samples = (try? Data(contentsOf: url)) ?? Data()
        self.onAudio = onAudio
    }

    var isFree: Bool { !isInCall }

    func open(_ opening: MicOpening) throws {
        let now = ContinuousClock.now
        opened = opened ?? now
        let time = (now - opened!) / .seconds(1)
        guard !isInCall, !VoiceTrial.spans("-voiceRefuse").contains(where: { $0.contains(time) }) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: AVAudioSession.ErrorCode.insufficientPriority.rawValue)
        }
        try playSilence()
        playback = Task.detached { [self] in
            // A tenth of a second at a time, as the microphone's are handed on, and then silence, as
            // a microphone goes on recording. By the clock, however busy the Mac is.
            var next = ContinuousClock.now
            while !Task.isCancelled {
                let sound = start < samples.count ? samples.subdata(in: start..<min(start + 3200, samples.count)) : Data(count: 3200)
                start += 3200
                onAudio(sound)
                tell(.sound)
                next += .milliseconds(100)
                try? await Task.sleep(until: next)
            }
        }
        guard calls.isEmpty else { return }
        for call in VoiceTrial.spans("-voiceInterrupt") {
            calls.append(Task { [weak self] in
                try? await Task.sleep(for: .seconds(call.lowerBound))
                self?.isInCall = true
                self?.tell(.taken)
                try? await Task.sleep(for: .seconds(call.upperBound - call.lowerBound))
                self?.isInCall = false
                self?.tell(.free)
            })
        }
    }

    func close() {
        playback?.cancel()
        playback = nil
    }

    func giveBack() {
        silence?.stop()
        calls.forEach { $0.cancel() }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func tell(_ event: MicEvent) {
        MicCapture.queue.async { [weak self] in self?.onEvent(event) }
    }

    /// A microphone being recorded keeps Bite running out of sight; with none, silence played does.
    private func playSilence() throws {
        guard silence == nil else { return }
        let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
        let url = FileManager.default.temporaryDirectory.appending(path: "silence.caf")
        let nothing = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16000)!
        nothing.frameLength = nothing.frameCapacity
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: nothing)
        try AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
        try AVAudioSession.sharedInstance().setActive(true)
        silence = try AVAudioPlayer(contentsOf: url)
        silence?.numberOfLoops = -1
        silence?.play()
    }

    fileprivate static func argument(_ name: String) -> String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }
}

/// The network that comes and goes as `-voiceDrop` says.
@MainActor
enum VoiceTrial {
    private(set) static var isOffline = false
    private static var streams: [Weak] = []
    private static var drops: [Task<Void, Never>] = []

    private struct Weak {
        weak var session: SonioxSession?
    }

    /// A recording starts: from now on the network's gone when it's to be.
    static func recordingStarted(onBack: @escaping @MainActor () -> Void) {
        drops.forEach { $0.cancel() }
        isOffline = false
        drops = spans("-voiceDrop").map { drop in
            if drop.lowerBound == 0 { isOffline = true }
            return Task {
                try? await Task.sleep(for: .seconds(drop.lowerBound))
                guard !Task.isCancelled else { return }
                isOffline = true
                for stream in streams { stream.session?.drop() }
                try? await Task.sleep(for: .seconds(drop.upperBound - drop.lowerBound))
                isOffline = false
                guard !Task.isCancelled else { return }
                onBack()
                Leftovers.shared.goOn()
            }
        }
    }

    static func follow(_ session: SonioxSession) {
        streams = streams.filter { $0.session != nil } + [Weak(session: session)]
    }

    nonisolated static func spans(_ name: String) -> [ClosedRange<Double>] {
        (SpokenFile.argument(name) ?? "").split(separator: ",").compactMap { span in
            let ends = span.split(separator: "-").compactMap { Double($0) }
            return ends.count == 2 && ends[0] <= ends[1] ? ends[0]...ends[1] : nil
        }
    }
}
#endif
