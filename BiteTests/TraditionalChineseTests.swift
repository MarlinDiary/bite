import Foundation
import Testing
@testable import Bite

/// What's said in Chinese, written in traditional characters for someone who reads those: Soniox
/// only writes simplified ones.
struct TraditionalChineseTests {
    private func word(_ text: String, final: Bool = true, _ language: String? = "zh") -> TraditionalChinese.Word {
        .init(text: text, isFinal: final, language: language)
    }

    /// The first Chinese among the person's languages says which characters they read.
    @Test func whoReadsThem() {
        for languages in [["zh-Hant-TW", "en-US"], ["en-US", "zh-HK"], ["zh-TW"], ["ja-JP", "yue-Hant-HK"], ["zh-Hant-TW", "zh-Hans-CN"]] {
            #expect(TraditionalChinese.isRead(in: languages), "\(languages)")
        }
        for languages in [["zh-Hans-CN", "en-US"], ["zh-CN"], ["zh-Hans-CN", "zh-Hant-TW"], ["ja-JP", "en-US"], ["ko-KR"], []] {
            #expect(!TraditionalChinese.isRead(in: languages), "\(languages)")
        }
    }

    /// Words come in pieces of a character or two: each is told by the ones either side, those
    /// heard before it and those still being made out after it.
    @Test func eachCharacterIsToldByThoseAroundIt() {
        var chinese = TraditionalChinese()
        #expect(chinese.written([word("早餐去桥"), word("后", final: false)]) == ["早餐去橋", "後"])
        #expect(chinese.written([word("后"), word("面那间小", final: false), word("面", final: false), word("包店", final: false)])
            == ["後", "面那間小", "麵", "包店"])
        var queen = TraditionalChinese()
        #expect(queen.written([word("皇")]) == ["皇"])
        #expect(queen.written([word("后来了")]) == ["后來了"])
        var hair = TraditionalChinese()
        #expect(hair.written([word("我们去剪头"), word("发", final: false)]) == ["我們去剪頭", "髮"])
        #expect(hair.written([word("，再出"), word("发", final: false)]) == ["，再出", "發"])
    }

    /// Words the system's own conversion gets wrong come right, also when they come in pieces.
    @Test func everydayWordsTheSystemGetsWrong() {
        var chinese = TraditionalChinese()
        #expect(chinese.written([word("重"), word("复三次，系好安全带，松了一口气，冲咖啡")]) == ["重", "複三次，繫好安全帶，鬆了一口氣，沖咖啡"])
        #expect(chinese.written([word("，中文系上课，松树")]) == ["，中文系上課，松樹"])
    }

    /// English and Japanese said among it stay as heard.
    @Test func otherLanguagesStayAsHeard() {
        var chinese = TraditionalChinese()
        #expect(chinese.written([word("去"), word(" gelato", "en"), word("店，"), word("国会", "ja"), word("见", nil)])
            == ["去", " gelato", "店，", "国会", "見"])
    }
}
