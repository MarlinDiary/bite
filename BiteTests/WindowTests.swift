import Testing
import UIKit
import BiteKit
@testable import Bite

/// Bite's windows on an iPad, several at once, each with a page of its own, on one store.
@MainActor @Suite(.serialized)
struct WindowTests {
    private struct OpenWindow {
        let model: PageWindow
        let pager: DotPagerCoordinator
        let window: UIWindow

        var page: EditorController { pager.controllers[model.page] }
    }

    private func store() -> DotStore {
        DotStore(folder: FileManager.default.temporaryDirectory.appending(path: "BiteWindowTests-\(UUID().uuidString)"))
    }

    /// A window of Bite's on `page`, its pages on `store`, as a window's pager is made.
    private func open(on page: Int, _ store: DotStore) -> OpenWindow {
        let frame = CGRect(x: 0, y: 0, width: 1032, height: 1376)
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
        } else {
            window = UIWindow(frame: frame)
        }
        window.frame = frame
        window.traitOverrides.userInterfaceIdiom = .pad
        let model = PageWindow(page: page)
        let pager = DotPagerCoordinator()
        pager.container.frame = window.bounds
        window.addSubview(pager.container)
        EditorHarness.show(window)
        pager.connect(to: store, in: model)
        pager.container.layoutIfNeeded()
        return OpenWindow(model: model, pager: pager, window: window)
    }

    /// Types at the end of `page`'s first line, as the keys do.
    private func type(_ text: String, on page: EditorController) {
        let textView = page.textView
        textView.selectedRange = NSRange(location: (textView.text as NSString).range(of: "\n").location, length: 0)
        for character in text {
            if page.textView(textView, shouldChangeTextIn: textView.selectedRange, replacementText: String(character)) {
                textView.insertText(String(character))
            }
        }
    }

    /// The same page in two windows shows the same: what's typed in one comes up in the other as
    /// it's reported, as another device's typing does.
    @Test func typingShowsInAnotherWindowOnThePage() {
        let store = store()
        store.update(dot: 0, markdown: "Hello\n")
        let one = open(on: 0, store)
        let two = open(on: 0, store)
        type(" there", on: one.page)
        one.page.reportPendingChange()
        #expect(store.markdown[0] == "Hello there\n")
        #expect(two.page.markdownForTesting == "Hello there")
        // And back.
        type("!", on: two.page)
        two.page.reportPendingChange()
        #expect(one.page.markdownForTesting == "Hello there!")
        one.window.isHidden = true
        two.window.isHidden = true
    }

    /// Typing not reported yet goes to the other windows as another one's put to use: it would be
    /// left out of what's typed there.
    @Test func typingGoesOverAsAnotherWindowIsUsed() {
        let store = store()
        store.update(dot: 0, markdown: "Hello\n")
        let one = open(on: 0, store)
        let two = open(on: 0, store)
        PageWindows.shared.makeCurrent(one.model)
        type(" there", on: one.page)
        #expect(two.page.markdownForTesting == "Hello")
        PageWindows.shared.pagerWasUsed(two.pager)
        #expect(two.page.markdownForTesting == "Hello there")
        one.window.isHidden = true
        two.window.isHidden = true
    }

    /// Something new in two windows at once, as what's said is written in one while the other's typed in:
    /// what comes from there goes on the page along with what's new on it, not reported yet.
    @Test func whatsNewInTwoWindowsAtOnceStays() {
        let store = store()
        store.update(dot: 0, markdown: "Hello\n")
        let one = open(on: 0, store)
        let two = open(on: 0, store)
        one.page.beginDictation()
        one.page.dictate("Said", pending: " as")
        type(" there", on: two.page)
        one.page.reportPendingChange()
        #expect(two.page.markdownForTesting == "Hello there\nSaid")
        #expect(one.page.markdownForTesting == "Hello there\nSaid as")
        one.page.dictate(" as well", pending: " as")
        type("!", on: two.page)
        two.page.reportPendingChange()
        #expect(two.page.markdownForTesting == "Hello there!\nSaid as well")
        #expect(one.page.markdownForTesting == "Hello there!\nSaid as well as")
        #expect(store.markdown[0] == "Hello there!\nSaid as well\n")
        one.window.isHidden = true
        two.window.isHidden = true
    }

    /// The same with three of them, changes from elsewhere too, and any of it reported at any moment: all
    /// of them end up with the same page, with everything on it.
    @Test(arguments: 0..<12) func threeWindowsEndUpWithTheSamePage(seed: UInt64) async throws {
        var random = SeededRandom(seed: seed + 7)
        let store = store()
        store.update(dot: 0, markdown: "Typed\nMilk\n")
        let windows = (0..<3).map { _ in open(on: 0, store) }
        let speaker = windows[Int.random(in: 0..<3, using: &random)].page
        speaker.beginDictation()
        var typed = "Typed", said = "", added = ""
        for step in 0..<80 {
            let window = windows[Int.random(in: 0..<3, using: &random)]
            switch Int.random(in: 0..<8, using: &random) {
            case 0, 1:
                // One's typed in at a time.
                PageWindows.shared.pagerWasUsed(window.pager)
                typed += "\(step % 10)"
                type("\(step % 10)", on: window.page)
            case 2, 3, 4:
                let word = (said.isEmpty ? "" : " ") + "word\(step)"
                said += word
                speaker.dictate(word, pending: Bool.random(using: &random) ? " and" : "")
            case 5, 6: window.page.reportPendingChange()
            default:
                added += "Added \(step)\n"
                store.applyRemote(dot: 0, markdown: store.currentMarkdown(dot: 0).replacing("\nMilk\n", with: "\nAdded \(step)\nMilk\n"))
            }
            if Int.random(in: 0..<20, using: &random) == 0 { try await Task.sleep(for: .milliseconds(300)) }
        }
        speaker.dictate("", pending: "")
        #expect(store.currentMarkdown(dot: 0) == "\(typed)\n\(added)Milk\n\(said)\n")
        for window in windows {
            #expect(window.page.markdownForTesting + "\n" == store.markdown[0])
            window.window.isHidden = true
        }
    }

    /// Each window shows a page of its own. A page opened from elsewhere, as from a widget or
    /// Siri, opens in the window in front, which is the page Bite's on.
    @Test func eachWindowHasAPageOfItsOwn() {
        let store = store()
        let one = open(on: 0, store)
        let two = open(on: 0, store)
        two.model.page = 2
        #expect(one.model.page == 0)
        PageWindows.shared.makeCurrent(two.model)
        #expect(store.selection == 2)
        store.open(dot: 4)
        #expect(two.model.page == 4)
        #expect(one.model.page == 0)
        PageWindows.shared.makeCurrent(one.model)
        #expect(store.selection == 0)
        one.window.isHidden = true
        two.window.isHidden = true
    }

    /// ⌘F finds on the page on screen, typed in or not, in the system's find bar.
    @Test func findWorksOnThePageOnScreen() {
        let store = store()
        store.update(dot: 1, markdown: "Some words to find\n")
        let one = open(on: 1, store)
        #expect(one.page.textView.isFindInteractionEnabled)
        // Use Selection for Find took ⌘E, which is Code's.
        #expect(!one.page.textView.canPerformAction(#selector(UIResponderStandardEditActions.useSelectionForFind(_:)), withSender: nil))
        one.model.find()
        #expect(one.page.textView.findInteraction?.isFindNavigatorVisible == true)
        one.page.textView.findInteraction?.dismissFindNavigator()
        one.window.isHidden = true
    }
}
