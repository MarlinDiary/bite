import Foundation
import OSLog
import WidgetKit
import BiteKit
#if os(iOS) || os(visionOS)
import UIKit
#endif

/// Keeps Bite's widgets showing the pages as they are: a copy of every page where the widgets can
/// read it (see `PageShelf`), written as the pages are, and the widgets told to look again.
@MainActor
final class WidgetShelf {
    private static let log = Logger(subsystem: "com.chenyeni.bite", category: "widgets")
    private let store: DotStore
    private let shelf: PageShelf?
    #if os(macOS)
    private var ticksLeft: (any NSObjectProtocol)?
    private var sharesLeft: (any NSObjectProtocol)?
    #endif
    /// The pages as last written for the widgets: read back from the copy only the first time.
    private var written: (markdown: [String], modified: [Date?])?
    private var lastReload: ContinuousClock.Instant?
    private var waitingReload: Task<Void, Never>?
    #if os(iOS) || os(visionOS)
    private var leaving: (any NSObjectProtocol)?
    #endif

    init(store: DotStore, folder: URL? = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: PageShelf.appGroup)) {
        self.store = store
        shelf = folder.map(PageShelf.init(folder:))
        store.onSaveForWidgets = { [weak self] in self?.update() }
        // Where Bite's share extension opens: the page Bite was last on.
        try? shelf?.writeLastPage(store.selection)
        store.onSelectionForExtensions = { [weak self] page in try? self?.shelf?.writeLastPage(page) }
        #if os(iOS) || os(visionOS)
        // A to-do ticked in a widget, which the system runs in Bite: onto the page now, and, with
        // Bite off screen, up to iCloud before the system stops it again.
        ToDoTicks.taker = { [weak self] in
            self?.update()
            PageIntents.sendIfOffScreen()
        }
        #elseif os(macOS)
        // One ticked in a widget on the desktop, which ticks it in its own process and says so:
        // onto the page at once, Bite being in the menu bar.
        ticksLeft = DistributedNotificationCenter.default().addObserver(forName: PageShelf.ticksLeft, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        // And pages shared to from another app.
        sharesLeft = DistributedNotificationCenter.default().addObserver(forName: PageShelf.sharesLeft, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        #endif
        #if os(iOS) || os(visionOS)
        // A change of a moment ago, left for the widgets to read in a moment, is read before Bite
        // is stopped.
        leaving = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadWaiting() }
        }
        #endif
        // The pages as they are as Bite opens, which a widget added before then has no copy of.
        update()
    }

    /// Writes the pages, if they're not as last written, and has the widgets read them again. To-dos
    /// ticked in a widget, and pages shared to, while Bite wasn't there to take them go in first, so
    /// the copy keeps them.
    func update() {
        takeTicks()
        takeShares()
        guard let shelf else { return }
        let pages = (markdown: store.markdown, modified: store.modified)
        if written == nil, shelf.read() == pages.markdown, shelf.readModified() == pages.modified {
            written = pages
        }
        // Once a second or so while typing goes on: the copy was read twice each time, to see.
        guard written?.markdown != pages.markdown || written?.modified != pages.modified,
              (try? shelf.write(pages.markdown, modified: pages.modified)) != nil else { return }
        written = pages
        Self.log.info("Wrote the pages for the widgets")
        reload()
    }

    /// Typing that goes on has the widgets read the pages again every couple of seconds, not at
    /// every save: each time, every widget read and laid out all seven pages again. Off screen, as
    /// for a widget's tick or a sync in the background, they read them at once, Bite maybe stopped
    /// any moment.
    private func reload() {
        #if os(watchOS)
        // A watch's pages change a tick or a line at a time.
        reloadNow()
        #else
        #if os(iOS) || os(visionOS)
        let isOnScreen = UIApplication.shared.applicationState == .active
        #else
        let isOnScreen = true
        #endif
        guard isOnScreen, let last = lastReload, ContinuousClock.now - last < Self.reloadsApart else {
            reloadNow()
            return
        }
        guard waitingReload == nil else { return }
        waitingReload = Task { [weak self] in
            try? await Task.sleep(until: last + Self.reloadsApart)
            guard !Task.isCancelled else { return }
            self?.reloadNow()
        }
        #endif
    }

    private static let reloadsApart: Duration = .seconds(2)

    private func reloadWaiting() {
        guard waitingReload != nil else { return }
        reloadNow()
    }

    private func reloadNow() {
        waitingReload?.cancel()
        waitingReload = nil
        lastReload = .now
        WidgetCenter.shared.reloadAllTimelines()
        #if os(watchOS)
        // And the Smart Stack asked again which to show first: a page changed lately (see
        // `PageRelevance`).
        WidgetCenter.shared.invalidateRelevance(ofKind: WidgetKind.page)
        WidgetCenter.shared.invalidateRelevance(ofKind: WidgetKind.toDos)
        #endif
    }

    private var isTakingTicks = false

    /// The to-dos ticked in widgets since Bite last ran, onto the pages as if ticked here.
    private func takeTicks() {
        guard let shelf, !isTakingTicks else { return }
        isTakingTicks = true
        defer { isTakingTicks = false }
        let ticks = shelf.takeTicks()
        if !ticks.isEmpty { Self.log.info("Took \(ticks.count) to-dos ticked in widgets") }
        for tick in ticks {
            store.tick(tick)
        }
    }

    private var isTakingShares = false

    /// The pages shared to since Bite last ran, as the share extension left them (see `PageShare`).
    private func takeShares() {
        guard let shelf, !isTakingShares else { return }
        isTakingShares = true
        defer { isTakingShares = false }
        let shares = shelf.takeShares()
        if !shares.isEmpty { Self.log.info("Took \(shares.count) pages shared to") }
        for share in shares {
            store.take(share)
        }
    }
}
