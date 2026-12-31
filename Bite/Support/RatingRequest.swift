import BiteKit
import StoreKit
import UIKit

/// Asks for a rating in the App Store's own window, once Bite's been of use for a while and a page
/// is done (user, 2027-01-01). Done is a page's last to-do ticked off, or a page written on and the
/// keys put away, with nothing left to do on it. Then nothing may be touched for two seconds: never
/// as Bite opens, in the middle of typing or recording, or over a sheet.
///
/// The App Store has the last word. It shows its window three times a year at most, not within a
/// year of a rating, and not to people who've turned it off for all their apps.
final class RatingRequest: NSObject {
    /// Bite's own. A build that isn't from the App Store shows the window every time it's asked to,
    /// so one made for testing has none, with its pictures and its tests: only with
    /// `-asksForRating`, which has it ask as if Bite had been used for long enough.
    static var shared: RatingRequest? = {
        #if DEBUG
        guard CommandLine.arguments.contains("-asksForRating") else { return nil }
        return RatingRequest(isRipe: true)
        #else
        return RatingRequest()
        #endif
    }()

    private static let savedKey = "rating"
    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    private let defaults: UserDefaults
    private let isRipe: Bool
    private let pause: Duration
    private let isRecording: () -> Bool
    private let ask: (UIWindowScene) -> Void
    private var record: RatingRecord
    /// The page last changed here, as it is now, since the keys came up and since Bite came to the
    /// front.
    private var written: String?
    /// Where it's waiting to ask, for as long as nothing's touched there.
    private var waiting: (window: PageWindow, page: Int, touches: UseRecognizer, pause: Task<Void, Never>)?

    init(defaults: UserDefaults = .standard, isRipe: Bool = false, pause: Duration = .seconds(2),
         isRecording: @escaping () -> Bool = { VoiceInput.shared.phase != .idle },
         ask: @escaping (UIWindowScene) -> Void = { AppStore.requestReview(in: $0) }) {
        self.defaults = defaults
        self.isRipe = isRipe
        self.pause = pause
        self.isRecording = isRecording
        self.ask = ask
        record = defaults.data(forKey: Self.savedKey).flatMap { try? JSONDecoder().decode(RatingRecord.self, from: $0) } ?? RatingRecord()
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(typingBegan), name: UITextView.textDidBeginEditingNotification, object: nil)
        center.addObserver(self, selector: #selector(typingEnded), name: UITextView.textDidEndEditingNotification, object: nil)
        center.addObserver(self, selector: #selector(leaving), name: UIScene.willDeactivateNotification, object: nil)
        // VoiceOver takes the touches for itself, and moves on instead.
        center.addObserver(self, selector: #selector(stopWaiting), name: UIAccessibility.elementFocusedNotification, object: nil)
    }

    private var isDue: Bool {
        isRipe || record.isDue(at: .now, version: Self.version)
    }

    /// Told of every change made to a page here, typed, ticked or spoken, and of none that comes
    /// from another device.
    func pageChanged(from old: String, to new: String, in window: PageWindow) {
        if record.used(at: .now) { save() }
        guard isDue else { return }
        written = new
        // A page typed in is done once the keys are put away.
        guard window.editor == nil, !isRecording() else { return }
        let before = PageGlance(markdown: old).toDos, now = PageGlance(markdown: new).toDos
        if before.open > 0, now.open == 0, now.all > 0 { wait(in: window) }
    }

    @objc private func typingBegan() {
        written = nil
        stopWaiting()
    }

    @objc private func typingEnded(_ note: Notification) {
        guard isDue, let page = note.object as? BiteTextView,
              let window = PageWindows.shared.all.first(where: { $0.pager?.controllers.contains { $0.textView === page } == true })
        else { return }
        wait(in: window)
    }

    /// Left in the middle of it, Bite would ask as it's opened again.
    @objc private func leaving() {
        written = nil
        stopWaiting()
    }

    /// Asks once nothing's been touched in `window` for a while, if it still may then.
    private func wait(in window: PageWindow) {
        stopWaiting()
        guard let screen = window.window else { return }
        let touches = UseRecognizer { [weak self] in self?.stopWaiting() }
        screen.addGestureRecognizer(touches)
        waiting = (window, window.page, touches, Task { [weak self, pause] in
            try? await Task.sleep(for: pause)
            if !Task.isCancelled { self?.pauseIsOver() }
        })
    }

    func pauseIsOver() {
        guard let waiting else { return }
        stopWaiting()
        guard waiting.window.page == waiting.page, let scene = freeScene(of: waiting.window) else { return }
        written = nil
        record.asked(at: .now, version: Self.version)
        save()
        ask(scene)
    }

    @objc private func stopWaiting() {
        guard let waiting else { return }
        self.waiting = nil
        waiting.pause.cancel()
        // Once it's through with the touch it's telling of.
        DispatchQueue.main.async { waiting.touches.view?.removeGestureRecognizer(waiting.touches) }
    }

    /// Where to ask, with the page done and nothing else going on in `window`, the one in use.
    private func freeScene(of window: PageWindow) -> UIWindowScene? {
        guard let written, PageGlance(markdown: written).toDos.open == 0, !isRecording(),
              window === PageWindows.shared.front, let pager = window.pager, let screen = window.window,
              let scene = screen.windowScene, scene.activationState == .foregroundActive,
              window.editor == nil, !FormatBar.shared.isEditingLink, !pager.container.isWritingToolsAtWork,
              screen.rootViewController?.presentedViewController == nil,
              let page = window.pageEditor?.textView, !page.isDragging, !page.isDecelerating,
              page.findInteraction?.isFindNavigatorVisible != true
        else { return nil }
        return scene
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(record), forKey: Self.savedKey)
    }
}

/// How much Bite's been used since it last asked for a rating, and when that was. Kept on the
/// device, and sent nowhere.
nonisolated struct RatingRecord: Codable, Equatable {
    private struct Asked: Codable, Equatable {
        var time: Date
        var version: String
    }

    private var first: Date?
    private var last: Date?
    private var days = 0
    private var asked: Asked?

    /// Notes a page changed at `time`, and says whether that's news: the first time that day.
    mutating func used(at time: Date, calendar: Calendar = .current) -> Bool {
        if let last, calendar.isDate(last, inSameDayAs: time) { return false }
        first = first ?? time
        last = time
        days += 1
        return true
    }

    /// Whether to ask at `time`: two weeks after the first day, with seven days of use. Asked
    /// before, not for four months either, nor again about the same version.
    func isDue(at time: Date, version: String, calendar: Calendar = .current) -> Bool {
        guard days >= 7, let first, let ripe = calendar.date(byAdding: .day, value: 14, to: first), time >= ripe else { return false }
        guard let asked else { return true }
        guard version != asked.version, let next = calendar.date(byAdding: .month, value: 4, to: asked.time) else { return false }
        return time >= next
    }

    /// Notes that it asked, and counts from there.
    mutating func asked(at time: Date, version: String) {
        self = RatingRecord()
        asked = Asked(time: time, version: version)
    }
}
