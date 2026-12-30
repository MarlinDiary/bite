import BiteKit
import SwiftUI
import Testing
import UIKit
@testable import Bite

/// The link Bite's event on the App Store opens it with, which leads to Record (see `RecordLink`).
@MainActor @Suite(.serialized)
struct RecordLinkTests {
    /// Written as App Store Connect has it, and none of the links that open a page.
    @Test func itsALinkOfItsOwn() {
        #expect(RecordLink.url.absoluteString == "com.chenyeni.bite://record")
        #expect(RecordLink.isOne(RecordLink.url))
        #expect(PageTurns.page(openedBy: RecordLink.url) == nil)
        #expect(!RecordLink.isOne(PageTurns.link(to: 0)))
        #expect(!RecordLink.isOne(URL(string: "https://record")!))
    }

    /// It opens the "…" menu, as a tap on the button does: not the format bar's, which has a menu
    /// too. Nothing's recorded, and nothing's asked.
    @Test func itOpensTheMenuRecordIsIn() async throws {
        let bite = try whole()
        defer { bite.window.isHidden = true }
        let button = try #require(Self.menuButtons(in: bite.window).first { !$0.isDescendant(of: bite.page.pager!.container) })
        #expect(Self.shownMenu(of: button) == nil)
        bite.page.openMenu()
        var titles: [String]?
        for _ in 0..<60 where titles == nil {
            try await Task.sleep(for: .milliseconds(50))
            titles = Self.shownMenu(of: button)
        }
        #expect(titles?.contains(String(localized: "Settings", bundle: .main)) == true)
        #expect(bite.page.recordingAsked == nil)
        #expect(VoiceInput.shared.phase == .idle)
        button.contextMenuInteraction?.dismissMenu()
    }

    /// With a sheet over the pages, the menu stays closed: it would come up over the sheet, or not
    /// at all.
    @Test func itStaysClosedUnderASheet() async throws {
        let bite = try whole()
        defer { bite.window.isHidden = true }
        let button = try #require(Self.menuButtons(in: bite.window).first { !$0.isDescendant(of: bite.page.pager!.container) })
        let sheet = UIViewController()
        bite.window.rootViewController?.present(sheet, animated: false)
        #expect(sheet.presentingViewController != nil)
        bite.page.openMenu()
        try await Task.sleep(for: .milliseconds(400))
        #expect(Self.shownMenu(of: button) == nil)
        sheet.dismiss(animated: false)
    }

    /// So it does with the button out of sight, as while typing on a phone on its side: it would
    /// come up out of nothing.
    @Test func itStaysClosedWithTheButtonOutOfSight() async throws {
        let bite = try whole()
        defer { bite.window.isHidden = true }
        let button = try #require(Self.menuButtons(in: bite.window).first { !$0.isDescendant(of: bite.page.pager!.container) })
        button.superview?.alpha = 0
        bite.page.openMenu()
        try await Task.sleep(for: .milliseconds(400))
        #expect(Self.shownMenu(of: button) == nil)
    }

    /// Bite as it opens, in a window of its own, on pages of its own.
    private func whole() throws -> (window: UIWindow, page: PageWindow) {
        EditorHarness.privatePreferences
        let store = DotStore(folder: FileManager.default.temporaryDirectory.appending(path: "BiteRecordLinkTests-\(UUID().uuidString)"))
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: RootView().environment(store))
        EditorHarness.show(window)
        window.layoutIfNeeded()
        let page = try #require(PageWindows.shared.all.first { $0.window === window })
        return (window, page)
    }

    /// The controls with a menu a tap opens, front to back as they're laid out.
    private static func menuButtons(in view: UIView) -> [UIControl] {
        let own = (view as? UIControl).map { $0.showsMenuAsPrimaryAction ? [$0] : [] } ?? []
        return own + view.subviews.flatMap(menuButtons)
    }

    /// What's in `button`'s menu while it's up, the names in its sections: nil while it isn't.
    private static func shownMenu(of button: UIControl) -> [String]? {
        var titles: [String]?
        button.contextMenuInteraction?.updateVisibleMenu { menu in
            titles = names(in: menu)
            return menu
        }
        return titles
    }

    private static func names(in menu: UIMenu) -> [String] {
        menu.children.flatMap { ($0 as? UIMenu).map(names) ?? [$0.title] }
    }
}
