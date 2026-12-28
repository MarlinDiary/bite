import Foundation
import Testing
@testable import Bite

/// A recording of words said one a second, and the streams that hear it, each as far as it's told to.
@MainActor
final class SpokenTrial {
    let folder: URL
    let sound: KeptSound
    private(set) var writer: SoundWriter!
    private(set) var streams: [SpokenStream] = []
    private(set) var page = ""
    private(set) var unsure = ""
    private(set) var isDone = false
    private(set) var renewal: Date?
    private(set) var refusals: [String] = []
    private(set) var ran: [String: Double] = [:]
    private(set) var asked = 0
    var isOffline = false
    var isTurnedAway = false
    /// Keys take their time to come, as long as this.
    var isSlow = false
    /// Seconds left of the hour, when it was first asked for.
    var left = 3600
    private var random: SeededRandom
    let said: [HeardWord]

    /// One of several, kept in the same `folder`, or by itself.
    init(_ words: String, sound: KeptSound? = nil, page dot: Int = 2, began: Date = .now, in folder: URL? = nil, seed: UInt64 = 1) {
        self.folder = folder ?? FileManager.default.temporaryDirectory.appending(path: "voice-\(UUID().uuidString)", directoryHint: .isDirectory)
        random = SeededRandom(seed: seed &* 31)
        self.sound = sound ?? KeptSound(page: dot, began: began, in: self.folder)
        said = words.split(separator: " ").enumerated().map { number, word in
            HeardWord(text: (number == 0 ? "" : " ") + word, start: Double(number) + 0.2, end: Double(number) + 0.9)
        }
        writer = SoundWriter(sound: self.sound, writesTraditional: false, source: source)
        writer.onWords = { [unowned self] words, unsure in
            page += words.map(\.text).joined()
            self.unsure = unsure
        }
        writer.onEnd = { [unowned self] in isDone = true }
        writer.onUsedUp = { [unowned self] in renewal = $0 }
        writer.onRefused = { [unowned self] in refusals.append($0) }
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Streams that hear what's said, for a writer to have it written with.
    var source: SoundWriter.Source {
        SoundWriter.Source(
            key: { [unowned self] in
                asked += 1
                let number = asked
                while isSlow { try await Task.sleep(for: .milliseconds(1)) }
                if isOffline { throw URLError(.notConnectedToInternet) }
                if isTurnedAway { throw VoiceRelay.TurnedAway() }
                let rest = left - Int(ran.values.reduce(0, +))
                guard rest > 0 else { throw VoiceRelay.UsedUp(renewal: .now.addingTimeInterval(3600)) }
                return VoiceRelay.Key(apiKey: "", session: "key \(number)", seconds: rest, renewal: nil)
            },
            stream: { [unowned self] sound, from, to in
                let stream = SpokenStream(said: said, off: .random(in: -0.1...0.1, using: &random), sound: sound, from: from, to: to) { [unowned self] in await settle() }
                streams.append(stream)
                return stream
            },
            ran: { [unowned self] session, seconds in ran[session] = seconds },
            waits: [.milliseconds(1)])
    }

    var running: [SpokenStream] {
        streams.filter { !$0.isOver }
    }

    /// Records for `seconds`, a tenth of a second at a time, or in a few bits that are longer.
    func record(_ seconds: Double) async {
        var left = Int((seconds * 10).rounded())
        while left > 0 {
            let bit = min(left, 5)
            left -= bit
            sound.append(Data(count: bit * 3200))
            writer.goOn()
            await settle()
        }
    }

    /// Lets what's under way get to where it waits for the test.
    func settle() async {
        for _ in 0..<12 { await Task.yield() }
    }

    func wait(until isSo: () -> Bool) async {
        for _ in 0..<2000 where !isSo() { try? await Task.sleep(for: .milliseconds(1)) }
        #expect(isSo())
    }
}

/// A stream that hears what a test has it hear. What it says of the times is a little off, as Soniox
/// is from one stream to the next, and the last word it's heard is still being made out.
@MainActor
final class SpokenStream: SoundStream {
    nonisolated let events: AsyncStream<SoundStreamEvent>
    private nonisolated let continuation: AsyncStream<SoundStreamEvent>.Continuation
    private let said: [HeardWord]
    private let sound: KeptSound
    let from: Double
    private(set) var to: Double?
    private let settle: () async -> Void
    private(set) var isOver = false
    private(set) var heard: Double
    private var final: Double
    private let off: Double

    init(said: [HeardWord], off: Double, sound: KeptSound, from: Double, to: Double?, settle: @escaping () async -> Void) {
        self.said = said
        self.off = off
        self.sound = sound
        self.from = from
        self.to = to
        self.settle = settle
        heard = from
        final = from
        (events, continuation) = AsyncStream.makeStream(of: SoundStreamEvent.self)
    }

    nonisolated func begin(key: String) {}

    nonisolated func more() {}

    nonisolated func finish(at end: Double) {
        MainActor.assumeIsolated { to = end }
    }

    nonisolated func cancel() {
        MainActor.assumeIsolated { isOver = true }
        continuation.finish()
    }

    private func words(from start: Double, to end: Double) -> [HeardWord] {
        said.filter { $0.start >= start && $0.end <= end }.map { HeardWord(text: $0.text, start: $0.start + off, end: $0.end + off) }
    }

    /// Hears on till `time`, as far as there's sound: the last second of it not for good yet.
    func hear(till time: Double) async {
        guard !isOver else { return }
        heard = max(heard, min(time, sound.length, to ?? .infinity))
        let sure = max(final, heard - 1)
        continuation.yield(.heard(words(from: final, to: sure), unsure: words(from: sure, to: heard), till: sure))
        // A word that's half heard for good is heard on in the next.
        final = said.last { $0.start < sure && $0.end > sure }.map(\.start) ?? sure
        await settle()
    }

    /// Hears all there is, and is finished.
    func hearAll() async {
        hearAllUnseen()
        await settle()
    }

    /// The same, before anyone's been told of it.
    func hearAllUnseen() {
        guard !isOver else { return }
        isOver = true
        let end = min(sound.length, to ?? .infinity)
        continuation.yield(.heard(words(from: final, to: end), unsure: [], till: end))
        continuation.yield(.finished(end: end))
        continuation.finish()
    }

    /// Cut off.
    func fail() async {
        guard !isOver else { return }
        isOver = true
        continuation.yield(.failed("The connection closed."))
        continuation.finish()
        await settle()
    }
}

/// The same numbers each time, for a test that fails to fail again.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed &* 0x9E37_79B9_7F4A_7C15
    }

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 29)
    }
}
