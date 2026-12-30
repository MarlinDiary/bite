import SwiftUI
import UIKit
import BiteKit

/// One of Bite's windows: the page it shows, its pager, and what the menu bar does in it. An iPad
/// can have several open, each on a page of its own (user, 2026-10-09). Two on the same page show
/// it alike, each taking in the other's typing as it's reported (see `PageWindows`).
@MainActor @Observable
final class PageWindow {
    /// The page on screen, picked in this window alone.
    var page: Int {
        didSet {
            if page != oldValue { PageWindows.shared.pageDidChange(in: self) }
        }
    }
    /// Asked for by the menu bar's Settings…, which this window's "…" button shows (see
    /// `DotMenu`).
    var isShowingSettings = false
    /// A page's statistics, asked for from the "…" button.
    var shownStatistics: ShownStatistics?
    /// Record, tapped before what's said may go to Soniox and Claude: Bite asks first (see
    /// `VoiceConsentSheet`).
    var recordingAsked: RecordingAsked?
    @ObservationIgnored weak var pager: DotPagerCoordinator?

    init(page: Int) {
        self.page = page
    }

    /// The window on screen, once the pager's in it.
    var window: UIWindow? {
        pager?.container.window
    }

    /// The page being typed in here, if one is.
    var editor: EditorController? {
        pager?.controllers.first { $0.textView.isFirstResponder }
    }

    /// The page on screen's editor.
    var pageEditor: EditorController? {
        guard let pager, pager.controllers.indices.contains(page) else { return nil }
        return pager.controllers[page]
    }

    // MARK: The "…" menu, from a link

    /// Opens the "…" button's menu, as a tap on it does, for a link that leads to Record (see
    /// `RecordLink`). It stays closed with something over the pages, as a sheet, and with the
    /// button out of sight, as it is while typing on a phone on its side.
    func openMenu() {
        guard let window, window.rootViewController?.presentedViewController == nil else { return }
        menuButton(in: window)?.performPrimaryAction()
    }

    /// The "…" button, if it shows in `view`: the system makes it a control of UIKit's, on a phone
    /// as on an iPad, the only one with a menu but those on the pages, as the format bar's.
    private func menuButton(in view: UIView) -> UIControl? {
        if view === pager?.container || view.isHidden || view.alpha == 0 { return nil }
        if let control = view as? UIControl, control.showsMenuAsPrimaryAction { return control }
        for subview in view.subviews {
            if let button = menuButton(in: subview) { return button }
        }
        return nil
    }

    // MARK: Find, from the menu bar

    /// Finds on the page on screen, typed in or not, in the system's find bar, as Notes does.
    func find() {
        pageEditor?.textView.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    /// The next match, or the find bar if it isn't up.
    func findNext() {
        guard let find = pageEditor?.textView.findInteraction else { return }
        if find.isFindNavigatorVisible {
            find.findNext()
        } else {
            find.presentFindNavigator(showingReplace: false)
        }
    }

    /// The match before, or the find bar if it isn't up.
    func findPrevious() {
        guard let find = pageEditor?.textView.findInteraction else { return }
        if find.isFindNavigatorVisible {
            find.findPrevious()
        } else {
            find.presentFindNavigator(showingReplace: false)
        }
    }
}

/// Bite's windows. The one in front is where a page opened from elsewhere goes: from Spotlight, a
/// widget, Siri or Bite's icon; and the page it shows is the page Bite is on, as the widgets and
/// the share extension know it. The store's hooks into the pages' editors are answered here, for
/// every window at once or for the one in front.
@MainActor
final class PageWindows {
    static let shared = PageWindows()

    private struct Entry {
        weak var window: PageWindow?
    }

    private var entries: [Entry] = []
    private weak var current: PageWindow?
    private weak var store: DotStore?
    /// Whether the keys up are another app's, beside Bite on iPhone Duo's inner screen, as UIKit
    /// last said of them.
    private var keysAreElsewhere = false {
        didSet {
            if keysAreElsewhere != oldValue { keysMoved() }
        }
    }

    /// The window in use is the one last touched or typed in, brought to the front, or opened in
    /// from elsewhere. UIKit's own key windows say nothing of it: each window is its scene's key
    /// window.
    private init() {
        NotificationCenter.default.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { [weak self] note in
            let scene = note.object as? UIWindowScene
            MainActor.assumeIsolated {
                guard let self, let scene, let window = self.window(in: scene) else { return }
                self.makeCurrent(window)
            }
        }
        // Keys coming up, or changing, say whether they're Bite's or another app's. Heard as
        // they're told of, before they move.
        for name in [UIResponder.keyboardWillShowNotification, UIResponder.keyboardWillChangeFrameNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                let isBites = note.userInfo?[UIResponder.keyboardIsLocalUserInfoKey] as? Bool ?? true
                MainActor.assumeIsolated { self?.keysAreElsewhere = !isBites }
            }
        }
    }

    /// The windows open, oldest first.
    var all: [PageWindow] {
        entries.compactMap(\.window)
    }

    /// The window in front: the one last in use.
    var front: PageWindow? {
        current ?? all.last
    }

    /// The window showing `scene`, if Bite's has it.
    func window(in scene: UIWindowScene) -> PageWindow? {
        all.first { $0.window?.windowScene === scene }
    }

    /// A window's pager, as it's made. The first one hands the store the hooks into the pages'
    /// editors, which go to every window from then on.
    func attach(_ pager: DotPagerCoordinator, to window: PageWindow, store: DotStore) {
        window.pager = pager
        entries.removeAll { $0.window == nil || $0.window === window }
        entries.append(Entry(window: window))
        // Bite has the one store; a test, one of its own.
        if self.store !== store {
            self.store = store
            hook(store)
        }
        if current == nil { makeCurrent(window) }
    }

    /// Opens another window, on the page Bite's on, the one `window` shows: from the menu bar's
    /// New Window. Beside `window`, as the system places a window asked for from another.
    func openWindow(from window: PageWindow?) {
        if let window { makeCurrent(window) }
        var request = UISceneSessionActivationRequest(role: .windowApplication)
        let options = UIScene.ActivationRequestOptions()
        options.requestingScene = front?.window?.windowScene
        request.options = options
        UIApplication.shared.activateSceneSession(for: request)
    }

    /// A window's pages touched, or typed in: it's the one in use, and the keys type into it if a
    /// page there has them now.
    func pagerWasUsed(_ pager: DotPagerCoordinator) {
        guard let window = all.first(where: { $0.pager === pager }) else { return }
        if window !== current {
            makeCurrent(window)
        } else {
            keysMoved()
        }
    }

    /// A window's pages on screen, as it opens: in front if it opened there, as a new window does.
    func pagerAppeared(_ pager: DotPagerCoordinator) {
        guard let window = all.first(where: { $0.pager === pager }) else { return }
        if pager.container.window?.windowScene?.activationState == .foregroundActive {
            makeCurrent(window)
        } else {
            updateTitle(of: window)
        }
    }

    /// The window in front from now on, as it's made key, or as something's opened in it: the page
    /// it shows is the one Bite's on, and the page typed in there is the one the menu bar and the
    /// format panel act on.
    func makeCurrent(_ window: PageWindow) {
        // Typing in the window let go of, not reported yet, goes to the others now: before
        // they're typed in, which would leave it out.
        let isNew = current !== window
        if let previous = current, isNew {
            previous.pager?.controllers.forEach { $0.reportPendingChange() }
        }
        current = window
        if store?.selection != window.page { store?.selection = window.page }
        if let editor = window.editor, FormatBar.shared.editor !== editor {
            FormatBar.shared.editor = editor
            FormatBar.shared.refresh()
        }
        updateTitle(of: window)
        if isNew { keysMoved() }
    }

    /// Whether the keys up, if any, type into `pager`'s window: the one in use, with a page there
    /// being typed in or something shown over it, and the keys not another app's. Of two windows
    /// side by side, the page the keys left keeps its caret, out of use, so being typed in isn't
    /// enough. A pager in none of Bite's windows, as a test's, has them.
    func hasKeys(_ pager: DotPagerCoordinator) -> Bool {
        guard let window = all.first(where: { $0.pager === pager }) else { return true }
        return !keysAreElsewhere && window === front && (window.editor != nil || window.window?.rootViewController?.presentedViewController != nil)
    }

    /// The keys moved over to another window, or another app, or came back: only the window they
    /// type into has its dots drawn in (see `ColumnMover`).
    private func keysMoved() {
        all.forEach { $0.pager?.columnMover?.keysMoved() }
    }

    func pageDidChange(in window: PageWindow) {
        if window === front, store?.selection != window.page { store?.selection = window.page }
        updateTitle(of: window)
    }

    /// A page's typing as its editor reports it, which changed the store: the other windows'
    /// editors for the page take it in as another device's change comes, the caret staying where
    /// it was. The page is read from the store for each, as one of them may have had something new
    /// too, and reported that with it.
    func pageChanged(_ dot: Int, in pager: DotPagerCoordinator) {
        guard let store else { return }
        for window in all where window.pager !== pager {
            window.pager?.controllers[dot].applyRemote(markdown: store.markdown[dot])
        }
        updateTitles(showing: dot)
    }

    private func hook(_ store: DotStore) {
        store.reportPendingEdits = { [weak self] in
            self?.all.forEach { $0.pager?.controllers.forEach { $0.reportPendingChange() } }
        }
        store.applyInEditor = { [weak self, weak store] dot, _ in
            guard let self, let store else { return }
            for window in self.all {
                window.pager?.controllers[dot].applyRemote(markdown: store.markdown[dot])
                window.pager?.prewarmLinks(on: dot, again: true)
            }
            self.updateTitles(showing: dot)
        }
        store.clearInEditor = { [weak self] dot in
            self?.front?.pager?.controllers[dot].clear()
        }
        store.revealInEditor = { [weak self] dot, line, query in
            guard let window = self?.front else { return }
            window.page = dot
            window.pager?.reveal(dot: dot, line: line, query: query)
        }
        store.focusInEditor = { [weak self] dot in
            self?.front?.pager?.controllers[dot].focus()
        }
        store.startLineInEditor = { [weak self] dot, asToDo in
            guard let window = self?.front else { return }
            window.page = dot
            window.pager?.startLine(on: dot, asToDo: asToDo)
        }
        store.showEndInEditor = { [weak self] dot in
            self?.front?.pager?.controllers[dot].showEnd()
        }
        store.pageIsAtEnd = { [weak self] dot in
            self?.front?.pager?.controllers[dot].isAtEnd ?? true
        }
        // A page opened from Siri, Shortcuts or a widget.
        store.showInEditor = { [weak self] dot in
            self?.front?.page = dot
        }
    }

    /// Each window's name in the system's list of them: the page's heading, or its dot's name, as
    /// a page sent or shared is named.
    private func updateTitle(of window: PageWindow) {
        guard let store, let scene = window.window?.windowScene, store.markdown.indices.contains(window.page) else { return }
        let title = title(of: window.page)
        if scene.title != title { scene.title = title }
    }

    /// A page's editor, in whichever window there is.
    func editor(of page: Int) -> EditorController? {
        all.lazy.compactMap { $0.pager?.controllers[page] }.first
    }

    /// What a page is called: its first words, or its dot's name.
    func title(of page: Int) -> String {
        store.flatMap { PageGlance.title(of: $0.markdown[page]) } ?? DotPalette.colors[page].pageName
    }

    private func updateTitles(showing dot: Int) {
        all.filter { $0.page == dot }.forEach(updateTitle)
    }
}
