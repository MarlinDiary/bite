#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import Testing
import BiteKit
@testable import Bite

/// A page's text at the person's text size, asked for by a reader who has trouble seeing: the
/// system's on a phone and an iPad, Bite's own on a Mac. At the usual size the page is as it was.
@MainActor
struct TextSizeTests {
    /// The size of the text at the start of line `line`.
    private func size(_ editor: EditorHarness, line: Int) throws -> CGFloat {
        let lines = editor.storage.string.components(separatedBy: "\n")
        let start = lines.prefix(line).reduce(0) { $0 + ($1 as NSString).length + 1 }
        let font = try #require(editor.storage.attribute(.font, at: start, effectiveRange: nil) as? PlatformFont)
        return font.pointSize
    }

    private func expectSize(_ editor: EditorHarness, line: Int, _ size: CGFloat, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let actual = try self.size(editor, line: line)
        #expect(abs(actual - size * EditorTheme.platformScale) < 0.01, "line \(line): \(actual)", sourceLocation: sourceLocation)
    }

    /// At the usual text size, every size is the one Bite was drawn at.
    @Test func theUsualSizeIsAsItWas() {
        let theme = EditorTheme(accent: .systemRed, sizes: .standard)
        let platform = EditorTheme.platformScale
        #expect(theme.scale == platform)
        #expect(theme.bodyFont.pointSize == 17 * platform)
        #expect(theme.heading1Font.pointSize == 28 * platform)
        #expect(theme.heading2Font.pointSize == 22 * platform)
        #expect(theme.heading3Font.pointSize == 19 * platform)
        #expect(theme.codeFont.pointSize == 14.5 * platform)
        #expect(theme.numberFont.pointSize == 16 * platform)
        #expect(theme.markerWidth == 28 * platform)
        #expect(theme.indentStep == 24 * platform)
        #expect(theme.codePadding == 9 * platform)
        #expect(theme.codeCornerRadius == 10 * platform)
        #expect(theme.deepestShownIndent == EditorTheme.deepestIndent)
    }

    /// A new text size sets every line again at it. What the page says and where the caret is
    /// stay as they were, and what's typed and undone afterwards is at the new size too.
    @Test func aNewSizeSetsTheWholePageAtIt() throws {
        let page = "# Title\n## Section\n### Sub\nText with **bold**\n- item\n```\ncode\n```"
        let editor = EditorHarness(page)
        editor.moveCaret(line: 3, column: 4)
        let caret = editor.caret
        editor.controller.setTextSizes(TextSizes(scaledBy: 1.5))
        #expect(editor.markdown == page)
        #expect(editor.caret == caret)
        try expectSize(editor, line: 0, 28 * 1.5)
        try expectSize(editor, line: 1, 22 * 1.5)
        try expectSize(editor, line: 2, 19 * 1.5)
        try expectSize(editor, line: 3, 17 * 1.5)
        try expectSize(editor, line: 4, 17 * 1.5)
        try expectSize(editor, line: 5, 14.5 * 1.5)
        editor.type("!")
        let typed = try #require(editor.storage.attribute(.font, at: caret, effectiveRange: nil) as? PlatformFont)
        #expect(abs(typed.pointSize - 17 * 1.5 * EditorTheme.platformScale) < 0.01)
        editor.undo()
        #expect(editor.markdown == page)
        try expectSize(editor, line: 3, 17 * 1.5)
        editor.controller.setTextSizes(.standard)
        try expectSize(editor, line: 0, 28)
        try expectSize(editor, line: 3, 17)
    }

    /// At the biggest sizes, deep list items stop stepping in, so their text keeps some of the
    /// line; at the usual size every level steps in.
    @Test func deepListsStopSteppingInAtTheBiggestSizes() {
        let usual = EditorTheme(accent: .systemRed)
        #expect(usual.listTextX(indent: 6) > usual.listTextX(indent: 5))
        let big = EditorTheme(accent: .systemRed, sizes: TextSizes(scaledBy: 3))
        #expect(big.deepestShownIndent == 2)
        #expect(big.listTextX(indent: 6) == big.listTextX(indent: 2))
        #expect(big.listTextX(indent: 2) > big.listTextX(indent: 1))
    }

    #if canImport(UIKit)
    static let categories: [UIContentSizeCategory] = [
        .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
        .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge, .accessibilityExtraExtraLarge,
        .accessibilityExtraExtraExtraLarge,
    ]

    /// The system's text sizes: the body text is the system's own body text, and it and the
    /// headings grow from one size to the next, the headings never under the body text.
    @Test func theSystemsTextSizes() {
        #expect(TextSizes(.large) == .standard)
        #expect(TextSizes(.unspecified) == .standard)
        let sizes = Self.categories.map(TextSizes.init)
        for (category, size) in zip(Self.categories, sizes) {
            let traits = UITraitCollection(preferredContentSizeCategory: category)
            let body = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits).pointSize
            #expect(abs(size.body - body) < 0.01, "\(category.rawValue)")
            #expect(size.heading1 >= size.heading2 && size.heading2 >= size.heading3 && size.heading3 >= size.body, "\(category.rawValue)")
        }
        for (smaller, bigger) in zip(sizes, sizes.dropFirst()) {
            #expect(bigger.body > smaller.body)
            #expect(bigger.heading1 > smaller.heading1)
        }
    }

    /// The page follows the system's text size as it changes, as Control Center's Text Size for
    /// Bite alone changes it, and back.
    @Test func thePageFollowsTheSystemsTextSize() throws {
        let editor = EditorHarness("# Title\nText")
        editor.textView.traitOverrides.preferredContentSizeCategory = .accessibilityLarge
        editor.textView.layoutIfNeeded()
        let sizes = TextSizes(.accessibilityLarge)
        #expect(editor.controller.textSizes == sizes)
        try expectSize(editor, line: 0, sizes.heading1)
        try expectSize(editor, line: 1, sizes.body)
        editor.textView.traitOverrides.preferredContentSizeCategory = .large
        editor.textView.layoutIfNeeded()
        #expect(editor.controller.textSizes == .standard)
        try expectSize(editor, line: 1, 17)
    }

    /// Bold Text turned on or off makes the page's fonts again, which the system makes bolder by
    /// itself: made before, they stayed as they were.
    @Test func thePageFollowsBoldText() {
        let editor = EditorHarness("# Title\nText")
        editor.textView.traitOverrides.legibilityWeight = .bold
        editor.textView.layoutIfNeeded()
        #expect(editor.controller.textSizes.isBold)
        #expect(editor.controller.textSizes.body == TextSizes.standard.body)
        editor.textView.traitOverrides.legibilityWeight = .regular
        editor.textView.layoutIfNeeded()
        #expect(editor.controller.textSizes == .standard)
    }

    /// Scrolled down a long page, the line at the top stays at the top as the text grows, and
    /// as it shrinks again.
    @Test func aLongPageKeepsItsPlace() throws {
        let page = (0..<200).map { "Line \($0) of a page long enough to scroll a good way down" }.joined(separator: "\n")
        let editor = EditorHarness(page)
        editor.endEditing()
        let view = editor.textView
        view.layoutIfNeeded()
        view.contentOffset.y = 2000
        view.layoutIfNeeded()
        func lineAtTop() throws -> Int {
            let top = try #require(view.closestPosition(to: CGPoint(x: view.textContainerInset.left, y: view.contentOffset.y + view.contentInset.top + 1)))
            let location = view.offset(from: view.beginningOfDocument, to: top)
            return (editor.storage.string as NSString).substring(to: location).components(separatedBy: "\n").count - 1
        }
        let before = try lineAtTop()
        #expect(before > 20)
        editor.controller.setTextSizes(TextSizes(.accessibilityExtraLarge))
        view.layoutIfNeeded()
        #expect(abs(try lineAtTop() - before) <= 1)
        editor.controller.setTextSizes(.standard)
        view.layoutIfNeeded()
        #expect(abs(try lineAtTop() - before) <= 1)
    }
    #else
    /// A Mac's text size is Bite's own, from Settings or ⌘+ and ⌘−: a step at a time, no further
    /// than either end, every page following it.
    @Test func aMacsTextSizeIsBitesOwn() throws {
        EditorHarness.privatePreferences
        defer { Preferences.textSize = 0 }
        #expect(TextSizes(step: 0) == .standard)
        #expect(TextSizes(step: 100) == TextSizes(step: TextSizes.offsets.upperBound))
        #expect(TextSizes(step: -100) == TextSizes(step: TextSizes.offsets.lowerBound))
        let editor = EditorHarness("# Title\nText")
        Preferences.textSize = 2
        #expect(editor.controller.textSizes == TextSizes(step: 2))
        try expectSize(editor, line: 1, 21)
        try expectSize(editor, line: 0, 28 * 21 / 17)
        Preferences.textSize = 0
        #expect(editor.controller.textSizes == .standard)
        try expectSize(editor, line: 1, 17)
    }

    /// ⌘+ and ⌘− step the text size, as far as it goes, and ⌘0 puts it back.
    @Test func theViewMenuStepsTheTextSize() throws {
        EditorHarness.privatePreferences
        defer { Preferences.textSize = 0 }
        let app = try #require(NSApp.delegate as? AppDelegate)
        let menu = MainMenu.make()
        func item(_ action: Selector) throws -> NSMenuItem {
            let items = menu.items.compactMap(\.submenu).flatMap(\.items)
            return try #require(items.first { $0.action == action && !$0.isHidden })
        }
        let bigger = try item(#selector(AppDelegate.makeTextBigger(_:)))
        let smaller = try item(#selector(AppDelegate.makeTextSmaller(_:)))
        let actual = try item(#selector(AppDelegate.makeTextActualSize(_:)))
        #expect(bigger.keyEquivalent == "+" && smaller.keyEquivalent == "-" && actual.keyEquivalent == "0")
        #expect(!app.validateMenuItem(actual))
        app.makeTextBigger(nil)
        app.makeTextBigger(nil)
        #expect(Preferences.textSize == 2)
        #expect(app.validateMenuItem(actual))
        for _ in 0..<20 { app.makeTextBigger(nil) }
        #expect(Preferences.textSize == TextSizes.offsets.upperBound)
        #expect(!app.validateMenuItem(bigger))
        app.makeTextActualSize(nil)
        #expect(Preferences.textSize == 0)
        for _ in 0..<20 { app.makeTextSmaller(nil) }
        #expect(Preferences.textSize == TextSizes.offsets.lowerBound)
        #expect(!app.validateMenuItem(smaller))
    }
    #endif
}
