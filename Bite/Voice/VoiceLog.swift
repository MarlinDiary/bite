import Foundation
import OSLog

/// What happens to a recording on its way, for finding out why one didn't go on: the microphone
/// taken and had back, the network gone and there again. Never what's said.
nonisolated enum VoiceLog {
    private static let log = Logger(subsystem: "com.chenyeni.bite", category: "voice")

    static func note(_ text: String) {
        log.info("\(text, privacy: .public)")
    }

    /// An error by what the system calls it: its code, in the letters Core Audio writes them in.
    static func name(of error: any Error) -> String {
        let error = error as NSError
        let letters = withUnsafeBytes(of: UInt32(truncatingIfNeeded: error.code).bigEndian) { Array($0) }
        let isWritten = letters.allSatisfy { (32..<127).contains($0) }
        return "\(error.domain) \(isWritten ? "'\(String(decoding: letters, as: UTF8.self))'" : "\(error.code)")"
    }
}
