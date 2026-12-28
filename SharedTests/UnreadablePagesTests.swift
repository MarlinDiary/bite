import Foundation
import Testing
@testable import Bite

/// Pages that can't be read aren't taken for empty ones: nothing can be read before a device has been
/// unlocked for the first time since it was started, and Bite may be launched in the background by then.
@MainActor
struct UnreadablePagesTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "BiteUnreadableTests-\(UUID().uuidString)")

    private func file(_ dot: Int) -> String {
        DotStore.fileURL(for: dot, in: folder).path(percentEncoded: false)
    }

    @Test func aPageThatCantBeReadIsToldFromAnEmptyOne() throws {
        let store = DotStore(folder: folder)
        #expect(!store.isUnreadable)
        store.update(dot: 2, markdown: "What was written")
        store.saveNow()

        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file(2))
        #expect(DotStore(folder: folder).isUnreadable)

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file(2))
        let again = DotStore(folder: folder)
        #expect(!again.isUnreadable)
        #expect(again.markdown[2] == "What was written")
    }

    /// Nothing to wait for: Bite opens, with an empty page there.
    @Test func aPageThatsGoneIsAnEmptyOne() throws {
        _ = DotStore(folder: folder)
        try FileManager.default.removeItem(atPath: file(4))
        let store = DotStore(folder: folder)
        #expect(!store.isUnreadable)
        #expect(store.isEmpty[4])
    }
}
