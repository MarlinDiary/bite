import Foundation

/// Chinese in the characters the person reads: Soniox writes all of it in simplified ones,
/// whatever it's told to expect (found 2026-12-25), so what's said by someone who reads
/// traditional ones is written in those. What a character becomes depends on the ones around it,
/// 后 in 后面 and in 皇后, so each is told with the words before it and those still being made out
/// after it.
nonisolated struct TraditionalChinese {
    nonisolated struct Word {
        let text: String
        /// Whether it's heard for good, rather than still being made out.
        let isFinal: Bool
        /// The language it was said in, if Soniox says: Japanese keeps its own characters.
        let language: String?
    }

    /// Everyday words the system's conversion gets wrong, as it writes them and as they're written.
    private static let mistaken = [
        "重復": "重複", "松了": "鬆了", "松一": "鬆一", "寬松": "寬鬆", "松餅": "鬆餅", "衝澡": "沖澡", "衝泡": "沖泡", "衝咖": "沖咖", "衝一杯": "沖一杯",
        "系鞋帶": "繫鞋帶", "系領帶": "繫領帶", "系安全帶": "繫安全帶", "系好安全帶": "繫好安全帶", "余下": "餘下", "牙簽": "牙籤", "書簽": "書籤",
        "乾嘛": "幹嘛", "贊美": "讚美", "傢具": "家具",
    ]

    /// The end of what's been heard for good, as heard, for the next words to be told with.
    private var before = ""

    /// Whether the first Chinese among `languages` is one written in traditional characters.
    static func isRead(in languages: [String] = Locale.preferredLanguages) -> Bool {
        languages.lazy.map { Locale.Language(identifier: $0) }
            .first { ["zh", "yue"].contains($0.languageCode?.identifier) }?.script == .hanTraditional
    }

    /// The texts of `words`, heard one after another, as the person reads them.
    mutating func written(_ words: [Word]) -> [String] {
        let heard = before + words.map(\.text).joined()
        var rest = heard.unicodeScalars[...]
        // One character for each: should that ever not be so, they stay as heard.
        if var traditional = heard.applyingTransform(StringTransform("Hans-Hant"), reverse: false) {
            for (mistake, word) in Self.mistaken { traditional = traditional.replacingOccurrences(of: mistake, with: word) }
            if traditional.unicodeScalars.count == rest.count { rest = traditional.unicodeScalars[...] }
        }
        rest = rest.dropFirst(before.unicodeScalars.count)
        before = String((before + words.filter(\.isFinal).map(\.text).joined()).suffix(20))
        return words.map { word in
            let count = word.text.unicodeScalars.count
            defer { rest = rest.dropFirst(count) }
            guard word.language != "ja" else { return word.text }
            return String(String.UnicodeScalarView(rest.prefix(count)))
        }
    }
}
