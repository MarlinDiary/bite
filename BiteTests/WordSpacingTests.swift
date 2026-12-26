import Testing
@testable import Bite

/// Sentences said one after another have a space between them only where their writing has one.
struct WordSpacingTests {
    /// What stands on the page after each of `steps`: the words heard for good, and those still
    /// being made out.
    private func page(_ steps: [(final: String, pending: String)]) -> [String] {
        var spacing = WordSpacing()
        var heard = ""
        return steps.map { step in
            let words = spacing.written(final: step.final, pending: step.pending)
            heard += words.final
            return heard + words.pending
        }
    }

    /// Whether the space comes with the word after it, on its own or with the sentence before.
    @Test func chineseAndJapaneseHaveNone() {
        #expect(page([("", "那家。"), ("", "那家。 早"), ("那家。", " 早点去"), (" 早点去，", "杏仁")])
            == ["那家。", "那家。早", "那家。早点去", "那家。早点去，杏仁"])
        #expect(page([("那家。", ""), (" ", ""), ("早点去！", " 杏仁可颂")]) == ["那家。", "那家。", "那家。早点去！杏仁可颂"])
        #expect(page([("青いドアの店。 ", ""), ("早めに", "行く。 アーモンド")]) == ["青いドアの店。", "青いドアの店。早めに行く。アーモンド"])
    }

    @Test func otherWritingsKeepTheirs() {
        #expect(page([("The blue door. ", ""), ("Go", " early"), ("", " early, or")])
            == ["The blue door.", "The blue door. Go early", "The blue door. Go early, or"])
        #expect(page([("파란 문 있는 집.", " 일찍"), (" 일찍 가기", "")]) == ["파란 문 있는 집. 일찍", "파란 문 있는 집. 일찍 가기"])
    }

    /// English said among the Chinese stands as Soniox writes it.
    @Test func mixedStaysAsHeard() {
        #expect(page([("我用 iPhone 写。", " OK"), (" OK", " 好")]) == ["我用 iPhone 写。 OK", "我用 iPhone 写。 OK 好"])
    }
}
