import Foundation

/// Where one hearing of a recording goes on from the one before it. A stream taken up again hears
/// the last seconds over, so that it starts with something known, and says those words again. By
/// their times alone they can't be told from new ones, off by up to a fifth of a second from one
/// hearing to the next, as long as a character takes to say; so by what they say, near the time they
/// should be at. Of 84 places a recording was cut at, two seconds heard over or five, all came out
/// right, by time a third (2026-12-28).
nonisolated enum Seam {
    /// How much of what's been heard is heard over, in seconds.
    static let overlap = 3.0
    /// How far from where the last word ended it can be found, in seconds.
    static let reach = 1.0
    /// Where nothing was heard before it, a word that ended less than this before the seam, in seconds,
    /// is taken for a new one: it was being said just then.
    static let slack = 0.5

    /// How many of `new`'s words, from its first, are `old`'s last ones over again.
    static func repeated(in new: [HeardWord], after old: [HeardWord]) -> Int {
        guard let end = old.last?.end, let first = new.first else { return 0 }
        let before = Array(old.suffix(40).flatMap { letters($0.text) }.suffix(12).reversed())
        var said: [Character] = []
        var best: (score: Double, count: Int)?
        for count in 0...new.count {
            if count > 0 { said += letters(new[count - 1].text) }
            let off = abs((count > 0 ? new[count - 1].end : first.start) - end)
            guard off <= reach else { continue }
            let same = zip(before, said.reversed()).prefix { $0 == $1 }.count
            let score = Double(same) - 6 * off
            if score > best?.score ?? -.infinity { best = (score, count) }
        }
        guard var count = best?.count else { return new.prefix { $0.middle < end }.count }
        // A full stop said to be there by both.
        if old.last.map({ letters($0.text).isEmpty }) == true {
            while count < new.count, letters(new[count].text).isEmpty { count += 1 }
        }
        return count
    }

    /// What of a word two hearings of it agree on: not the commas, the spaces or the capitals.
    private static func letters(_ text: String) -> [Character] {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}
