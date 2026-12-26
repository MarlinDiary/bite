import Foundation

/// The words heard, with spaces only where their writing has them: Soniox puts one after every
/// sentence, also between Chinese or Japanese ones, which are written without (found 2026-12-26).
/// Beside anything else, English said among the Chinese, or Korean, the space stays.
nonisolated struct WordSpacing {
    /// The last character heard for good, and the spaces heard after it, which wait for what comes
    /// next to say whether they're written.
    private var last: Character?
    private var waiting = ""

    /// `final` and `pending`, heard one after the other, as they're written.
    mutating func written(final: String, pending: String) -> (final: String, pending: String) {
        let heard = Self.tidied(waiting + final, after: last)
        waiting = heard.spaces
        last = heard.text.last ?? last
        return (heard.text, Self.tidied(waiting + pending, after: last).text)
    }

    /// `text`, which follows `last`, without the spaces between two characters of a writing that
    /// has none, and apart from it the spaces it ends with.
    private static func tidied(_ text: String, after last: Character?) -> (text: String, spaces: String) {
        var tidied = ""
        var spaces = ""
        var last = last
        for character in text {
            if character.isWhitespace {
                spaces.append(character)
                continue
            }
            if !isUnspaced(last) || !isUnspaced(character) { tidied += spaces }
            spaces = ""
            tidied.append(character)
            last = character
        }
        return (tidied, spaces)
    }

    /// Whether `character` is Chinese or Japanese, their full-width punctuation included.
    private static func isUnspaced(_ character: Character?) -> Bool {
        guard let value = character?.unicodeScalars.first?.value else { return false }
        return switch value {
        case 0x2E80...0x30FF, 0x31F0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF,
             0xFF01...0xFF9F, 0x20000...0x3FFFF: true
        default: false
        }
    }
}
