import Foundation

/// A word as Soniox heard it, or a part of one, and when it was said, in seconds from the
/// recording's start.
nonisolated struct HeardWord: Codable, Equatable, Sendable {
    let text: String
    /// The language it was said in, if Soniox says.
    var language: String?
    let start: Double
    let end: Double

    var middle: Double { (start + end) / 2 }
}

/// A word on the page: as it was heard, and as it's written there (see `WordSpacing` and
/// `TraditionalChinese`).
nonisolated struct WrittenWord: Codable, Equatable, Sendable {
    let heard: HeardWord
    let text: String
}

/// A recording's sound, kept on the device till its words are on the page: the network can be gone
/// for a while, or Bite closed before it's stopped, and nothing that was said is lost (user,
/// 2026-12-28). Written as it's recorded, on the microphone's thread, and read by the streams that
/// have it written down (see `SoundWriter`). Deleted once all of it is, and at once when Voice Input
/// is turned off (see `Leftovers`).
nonisolated final class KeptSound: @unchecked Sendable {
    /// 16 kHz mono 16-bit samples, as `MicCapture` hands them on.
    static let bytesPerSecond = 32000

    /// How far the recording's written, kept beside its sound: what it takes to go on from there,
    /// should Bite be closed meanwhile.
    struct Note: Codable, Equatable, Sendable {
        /// The page it's written on, counted from 0.
        let page: Int
        let began: Date
        /// How much of it, in seconds, has been heard for good and written.
        var written = 0.0
        /// The last words written, and how many of them, at the end, may not be on the page yet as
        /// it's saved: a page is saved a moment after it changes.
        var last: [WrittenWord] = []
        var fresh = 0
        /// Words still being made out when the recording was stopped, left on the page as they were:
        /// those heard for good take their place.
        var unsure = ""
        /// Not gone on with before then: the day's hour is used.
        var waitsTill: Date?
    }

    /// Where recordings are kept.
    static let defaultFolder = URL.applicationSupportDirectory.appending(path: "Voice", directoryHint: .isDirectory)

    private let file: URL
    private let noteFile: URL
    private let lock = NSLock()
    private var handle: FileHandle?
    /// How much of the sound is in the file, in bytes, and what came after: sound the file wouldn't
    /// take, the device being full, is held on to here.
    private var filed = 0
    private var unfiled = Data()
    private var keptNote: Note
    private var isClosed = false
    private var isGone = false

    /// Starts keeping a recording that's written on `page`.
    init(page: Int, began: Date = .now, in folder: URL = KeptSound.defaultFolder) {
        var folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Kept for a moment, on this device alone.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        let name = UUID().uuidString
        file = folder.appending(path: name + ".pcm")
        noteFile = folder.appending(path: name + ".json")
        keptNote = Note(page: page, began: began)
        // Recording goes on with the device locked.
        FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: nil,
                                       attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        handle = try? FileHandle(forUpdating: file)
        saveNote()
    }

    /// A recording Bite was closed in, or that waits to be written, as it was left.
    private init?(noteFile: URL, note: Note) {
        self.noteFile = noteFile
        file = noteFile.deletingPathExtension().appendingPathExtension("pcm")
        keptNote = note
        guard let handle = try? FileHandle(forUpdating: file), let end = try? handle.seekToEnd() else { return nil }
        self.handle = handle
        filed = Int(end) / 2 * 2
    }

    /// Those kept in `folder`, the oldest first. What's left of others is deleted: sound without a
    /// note, or with one that says nothing. Not what can't be read for now: nothing can, before the
    /// device has been unlocked for the first time since it was started.
    static func all(in folder: URL = KeptSound.defaultFolder) -> [KeptSound] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var sounds: [KeptSound] = []
        for files in Dictionary(grouping: files, by: { $0.deletingPathExtension().lastPathComponent }).values {
            if files.count == 2, let noteFile = files.first(where: { $0.pathExtension == "json" }) {
                guard let data = try? Data(contentsOf: noteFile) else { continue }
                if let note = try? JSONDecoder().decode(Note.self, from: data) {
                    if let sound = KeptSound(noteFile: noteFile, note: note) { sounds.append(sound) }
                    continue
                }
            }
            for file in files { try? FileManager.default.removeItem(at: file) }
        }
        return sounds.sorted { $0.note.began < $1.note.began }
    }

    var name: String {
        noteFile.deletingPathExtension().lastPathComponent
    }

    var note: Note {
        get { lock.withLock { keptNote } }
        set {
            lock.withLock {
                guard newValue != keptNote else { return }
                keptNote = newValue
                saveNote()
            }
        }
    }

    /// At once, before the words it's about are on the page: Bite may be closed any moment.
    private func saveNote() {
        guard !isGone, let data = try? JSONEncoder().encode(keptNote) else { return }
        try? data.write(to: noteFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// How much there is, in seconds.
    var length: Double {
        lock.withLock { Double(filed + unfiled.count) / Double(Self.bytesPerSecond) }
    }

    /// How much of it isn't written yet, in seconds: none, less than a word takes to say.
    var left: Double {
        let left = length - note.written
        return left < 0.1 ? 0 : left
    }

    /// Adds `sound` at the end: `afterBreak`, as when a call had the microphone, with a second of
    /// quiet before it, for what's said next not to be heard as going on from the word before. Not
    /// any more once it's closed.
    func append(_ sound: Data, afterBreak: Bool = false) {
        lock.withLock {
            guard !isClosed else { return }
            let sound = afterBreak ? Data(count: Self.bytesPerSecond) + sound : sound
            if unfiled.isEmpty, let handle,
               (try? handle.seek(toOffset: UInt64(filed))) != nil, (try? handle.write(contentsOf: sound)) != nil {
                filed += sound.count
            } else {
                unfiled.append(sound)
            }
        }
    }

    /// The recording's over: what's still on its way from the microphone isn't part of it.
    func close() {
        lock.withLock { isClosed = true }
    }

    /// The sound from `start` to `end`, in seconds, as far as there is any.
    func sound(from start: Double, to end: Double) -> Data {
        lock.withLock {
            let start = max(0, Self.byte(at: start))
            let end = min(filed + unfiled.count, Self.byte(at: end))
            guard start < end else { return Data() }
            var sound = Data()
            if start < filed, let handle, (try? handle.seek(toOffset: UInt64(start))) != nil {
                sound = (try? handle.read(upToCount: min(end, filed) - start)) ?? Data()
            }
            if end > filed {
                sound += unfiled.dropFirst(max(0, start - filed)).prefix(end - max(start, filed))
            }
            return sound
        }
    }

    /// Where the sound at `time` is: at the start of a sample.
    private static func byte(at time: Double) -> Int {
        Int((time * Double(bytesPerSecond / 2)).rounded()) * 2
    }

    /// Lets go of it.
    func delete() {
        lock.withLock {
            isGone = true
            try? handle?.close()
            handle = nil
            filed = 0
            unfiled = Data()
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: noteFile)
        }
    }
}
