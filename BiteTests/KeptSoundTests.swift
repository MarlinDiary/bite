import Foundation
import Testing
@testable import Bite

/// A recording's sound, kept till it's written (see `KeptSound`).
@MainActor
struct KeptSoundTests {
    /// Samples that say where they are, for a stretch read back to show it's the right one.
    private func sound(from start: Double, seconds: Double) -> Data {
        let first = Int(start * 16000)
        return (first..<first + Int(seconds * 16000)).reduce(into: Data()) { data, number in
            withUnsafeBytes(of: Int16(truncatingIfNeeded: number)) { data.append(contentsOf: $0) }
        }
    }

    @Test func whatsKeptIsThereAgainOnceBiteWasClosed() throws {
        let folder = Folder()
        let kept = KeptSound(page: 4, in: folder.url)
        for number in 0..<20 { kept.append(sound(from: Double(number) / 10, seconds: 0.1)) }
        #expect(kept.length == 2 && kept.left == 2)
        #expect(kept.sound(from: 0.5, to: 1.25) == sound(from: 0.5, seconds: 0.75))
        #expect(kept.sound(from: 1.9, to: 30) == sound(from: 1.9, seconds: 0.1))
        #expect(kept.sound(from: 3, to: 4).isEmpty)
        kept.note.written = 1.2
        kept.note.last = [WrittenWord(heard: HeardWord(text: "one", start: 0.2, end: 0.9), text: "one")]
        let again = try #require(KeptSound.all(in: folder.url).first)
        #expect(again.note == kept.note && again.note.page == 4)
        #expect(again.length == 2 && abs(again.left - 0.8) < 0.001)
        #expect(again.sound(from: 0.5, to: 1.25) == sound(from: 0.5, seconds: 0.75))
    }

    /// What comes from the microphone after it's stopped isn't part of it, and nothing's left of one
    /// that's let go of.
    @Test func overItTakesNoMoreAndGoneItLeavesNothing() throws {
        let folder = Folder()
        let kept = KeptSound(page: 0, in: folder.url)
        kept.append(sound(from: 0, seconds: 1))
        kept.close()
        kept.append(sound(from: 1, seconds: 1))
        #expect(kept.length == 1)
        kept.delete()
        kept.note.written = 1
        #expect(kept.length == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path(percentEncoded: false)).isEmpty)
    }

    /// After a call, what's said next isn't heard as going on from the word before it.
    @Test func aBreakHasASecondOfQuiet() {
        let folder = Folder()
        let kept = KeptSound(page: 0, in: folder.url)
        kept.append(sound(from: 1, seconds: 0.5))
        kept.append(sound(from: 1.5, seconds: 0.5), afterBreak: true)
        #expect(kept.length == 2)
        #expect(kept.sound(from: 0.5, to: 1.5) == Data(count: 32000))
        #expect(kept.sound(from: 1.5, to: 2) == sound(from: 1.5, seconds: 0.5))
    }

    /// The oldest first; and what's left of one that can't be read doesn't stay for ever.
    @Test func thereMayBeSeveral() throws {
        let folder = Folder()
        let first = KeptSound(page: 1, in: folder.url)
        let second = KeptSound(page: 2, in: folder.url)
        try Data(count: 10).write(to: folder.url.appending(path: "stray.pcm"))
        try Data("{".utf8).write(to: folder.url.appending(path: "broken.json"))
        #expect(KeptSound.all(in: folder.url).map(\.name) == [first.name, second.name])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path(percentEncoded: false)).count == 4)
        #expect(KeptSound.all(in: folder.url.appending(path: "none")).isEmpty)
    }

    /// Before the device is unlocked for the first time since it was started, nothing in it can be
    /// read: it's there again after.
    @Test func whatCantBeReadForNowStays() throws {
        let folder = Folder()
        let kept = KeptSound(page: 1, in: folder.url)
        kept.append(sound(from: 0, seconds: 1))
        for unreadable in ["json", "pcm"] {
            let file = folder.url.appending(path: "\(kept.name).\(unreadable)").path(percentEncoded: false)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file)
            #expect(KeptSound.all(in: folder.url).isEmpty)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file)
            #expect(KeptSound.all(in: folder.url).map(\.length) == [1])
        }
    }

    private final class Folder {
        let url = FileManager.default.temporaryDirectory.appending(path: "voice-\(UUID().uuidString)", directoryHint: .isDirectory)

        deinit {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
