import Foundation

/// A stretch of a recording being written down, in one go (see `SoundWriter`): Soniox's, or a
/// test's own.
nonisolated protocol SoundStream: AnyObject, Sendable {
    var events: AsyncStream<SoundStreamEvent> { get }
    /// Starts, with a key from the relay.
    func begin(key: String)
    /// There's more of the recording than there was.
    func more()
    /// There won't be more of it past `end`, in seconds from its start.
    func finish(at end: Double)
    /// Ends it now, with nothing more heard.
    func cancel()
}

nonisolated enum SoundStreamEvent: Equatable, Sendable {
    /// Words heard for good since the last ones, and after them those still being made out, which
    /// the next words heard replace; and how far into the recording all has been heard for good.
    case heard([HeardWord], unsure: [HeardWord], till: Double)
    /// All of it has been heard, up to `end`: where it was to end, or as far as there was any, no
    /// more having come for a while.
    case finished(end: Double)
    /// It was cut short, by the network or by Soniox.
    case failed(String)
}

/// One live transcription by Soniox, over a WebSocket: a stretch of a recording in, read from where
/// it's kept as fast as it's taken, and words out as they're heard, Chinese and English mixed as
/// they're said.
nonisolated final class SonioxSession: NSObject, SoundStream, URLSessionWebSocketDelegate, @unchecked Sendable {
    let events: AsyncStream<SoundStreamEvent>
    private let continuation: AsyncStream<SoundStreamEvent>.Continuation
    /// Everything happens on this queue: the socket's callbacks, and what's sent to it.
    private let queue = DispatchQueue(label: "com.chenyeni.bite.soniox")
    private let configuration: String
    private let sound: KeptSound
    /// Where it starts in the recording, how far it's been sent, and where it ends, once that's known,
    /// in seconds.
    private let start: Double
    private var sent: Double
    private var end: Double?
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var isOpen = false
    private var isFinishing = false
    private var isOver = false
    /// Pieces of sound handed to the socket that haven't gone out yet.
    private var underway = 0
    private var clock: (any DispatchSourceTimer)?
    /// Since when it's been opening, since when Soniox owes a word about sound it was sent, and since
    /// when there's been no more sound to send.
    private var opening: ContinuousClock.Instant?
    private var unanswered: ContinuousClock.Instant?
    private var idle: ContinuousClock.Instant?
    private var lastUnsure: [HeardWord] = []
    private var lastTill = 0.0

    /// How long it may take to open, and how long Soniox may take to say anything, before the
    /// connection is taken for lost: it says how far it's heard at least every second and a third,
    /// also while nobody speaks (2026-12-28). The system itself takes a minute or more to notice.
    private static let openingTime: Duration = .seconds(8)
    private static let answerTime: Duration = .seconds(6)
    /// How long it waits for more sound before it takes what there is as all there is, for the last
    /// words to be heard for good: a call has the microphone.
    private static let idleTime: Duration = .seconds(3)
    /// The most sound sent at once, in seconds, and how many pieces may be on their way.
    private static let piece = 1.0
    private static let mostUnderway = 6

    /// `configuration` is Soniox's, the first thing sent: the model, the audio's format, the
    /// languages to expect, and what to hear the words against. It hears `sound` from `start` to
    /// `end`, or for as long as it goes on.
    init(configuration: [String: Any], sound: KeptSound, from start: Double, to end: Double?) {
        let data = (try? JSONSerialization.data(withJSONObject: configuration)) ?? Data()
        self.configuration = String(decoding: data, as: UTF8.self)
        self.sound = sound
        self.start = start
        self.end = end
        sent = start
        (events, continuation) = AsyncStream.makeStream(of: SoundStreamEvent.self)
        super.init()
    }

    func begin(key: String) {
        queue.async { [self] in
            guard !isOver, let url = URL(string: "wss://stt-rt.soniox.com/transcribe-websocket") else { return }
            let delegateQueue = OperationQueue()
            delegateQueue.underlyingQueue = queue
            delegateQueue.maxConcurrentOperationCount = 1
            let session = URLSession(configuration: .default, delegate: self, delegateQueue: delegateQueue)
            var request = URLRequest(url: url)
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            let task = session.webSocketTask(with: request)
            self.session = session
            self.task = task
            opening = .now
            let clock = DispatchSource.makeTimerSource(queue: queue)
            clock.schedule(deadline: .now() + 0.5, repeating: 0.5, leeway: .milliseconds(100))
            clock.setEventHandler { [weak self] in self?.tick() }
            clock.resume()
            self.clock = clock
            task.resume()
            receive()
        }
    }

    func more() {
        queue.async { [self] in send() }
    }

    func finish(at end: Double) {
        queue.async { [self] in
            guard !isOver, !isFinishing else { return }
            self.end = end
            send()
        }
    }

    func cancel() {
        queue.async { [self] in close(with: nil) }
    }

    #if DEBUG
    /// The network goes away, in a trial of that (see `VoiceTrial`).
    func drop() {
        queue.async { [self] in close(with: .failed("The network's gone, for a trial.")) }
    }
    #endif

    /// Sends what there is of the sound, a piece at a time, as fast as the pieces go out.
    private func send() {
        guard isOpen, !isOver, !isFinishing else { return }
        while underway < Self.mostUnderway {
            let piece = sound.sound(from: sent, to: min(sent + Self.piece, end ?? .infinity))
            guard !piece.isEmpty else { break }
            sent += Double(piece.count) / Double(KeptSound.bytesPerSecond)
            idle = nil
            unanswered = unanswered ?? .now
            underway += 1
            task?.send(.data(piece)) { [weak self] _ in
                guard let self else { return }
                queue.async {
                    self.underway -= 1
                    self.send()
                }
            }
        }
        // A sample's length off is there.
        if let end, sent >= end - 0.001 { finishSending() }
    }

    /// Says the sound's all sent: the last words come, and then that it's finished.
    private func finishSending() {
        guard !isFinishing else { return }
        isFinishing = true
        unanswered = .now
        task?.send(.string("")) { _ in }
    }

    /// Twice a second: whether it's opened and answered in time, and whether more sound is coming.
    private func tick() {
        guard !isOver else { return }
        let now = ContinuousClock.now
        guard isOpen else {
            if let opening, now - opening > Self.openingTime { close(with: .failed("Soniox didn't open in time.")) }
            return
        }
        if let unanswered, now - unanswered > Self.answerTime {
            close(with: .failed("Soniox didn't answer in time."))
            return
        }
        guard !isFinishing else { return }
        send()
        if underway == 0, sent >= sound.length - 0.001 {
            let since = idle ?? now
            idle = since
            if now - since > Self.idleTime { finishSending() }
        }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        guard !isOver else { return }
        isOpen = true
        webSocketTask.send(.string(configuration)) { _ in }
        send()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        close(with: .failed(error?.localizedDescription ?? "The connection closed."))
    }

    private func receive() {
        task?.receive { [weak self] result in
            guard let self else { return }
            queue.async { self.handle(result) }
        }
    }

    private func handle(_ result: Result<URLSessionWebSocketTask.Message, any Error>) {
        guard !isOver else { return }
        switch result {
        case .failure(let error):
            close(with: .failed(error.localizedDescription))
        case .success(.string(let text)):
            read(Data(text.utf8))
        case .success(.data(let data)):
            read(data)
        case .success:
            break
        }
        if !isOver { receive() }
    }

    private nonisolated struct Response: Decodable {
        nonisolated struct Token: Decodable {
            let text: String
            let is_final: Bool
            let language: String?
            let start_ms: Double?
            let end_ms: Double?
        }

        let tokens: [Token]?
        let final_audio_proc_ms: Double?
        let finished: Bool?
        let error_type: String?
        let error_message: String?
    }

    private func read(_ data: Data) {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return }
        if let error = response.error_message ?? response.error_type {
            close(with: .failed(error))
            return
        }
        unanswered = nil
        var words: [HeardWord] = []
        var unsure: [HeardWord] = []
        var last = lastTill
        // `<end>` marks where the speaker paused, `<fin>` where the words were made final on
        // request: neither is a word.
        for token in response.tokens ?? [] where token.text != "<end>" && token.text != "<fin>" {
            let from = token.start_ms.map { start + $0 / 1000 } ?? last
            let till = token.end_ms.map { start + $0 / 1000 } ?? from
            last = max(last, till)
            let word = HeardWord(text: token.text, language: token.language, start: from, end: till)
            if token.is_final { words.append(word) } else { unsure.append(word) }
        }
        let till = max(lastTill, response.final_audio_proc_ms.map { start + $0 / 1000 } ?? 0, words.last?.end ?? 0)
        if !words.isEmpty || unsure != lastUnsure || till > lastTill {
            lastUnsure = unsure
            lastTill = till
            continuation.yield(.heard(words, unsure: unsure, till: till))
        }
        if response.finished == true { close(with: .finished(end: sent)) }
    }

    private func close(with event: SoundStreamEvent?) {
        guard !isOver else { return }
        isOver = true
        clock?.cancel()
        clock = nil
        if let event { continuation.yield(event) }
        continuation.finish()
        task?.cancel(with: .normalClosure, reason: nil)
        session?.invalidateAndCancel()
    }
}
