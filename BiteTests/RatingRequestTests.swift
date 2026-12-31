import BiteKit
import Foundation
import Testing
import UIKit
@testable import Bite

/// When Bite's been used for long enough to ask for a rating.
struct RatingRecordTests {
    private let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Pacific/Auckland")!
        return calendar
    }()
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func day(_ number: Int, hour: Int = 0) -> Date {
        calendar.date(byAdding: .hour, value: number * 24 + hour, to: start)!
    }

    private func record(days: some Sequence<Int>) -> RatingRecord {
        var record = RatingRecord()
        for number in days { _ = record.used(at: day(number), calendar: calendar) }
        return record
    }

    private func isDue(_ record: RatingRecord, on number: Int, version: String = "1.2") -> Bool {
        record.isDue(at: day(number, hour: 1), version: version, calendar: calendar)
    }

    @Test func notBeforeItsUsed() {
        #expect(!isDue(RatingRecord(), on: 1000))
    }

    /// Used every day, it's the two weeks that count.
    @Test func afterTwoWeeks() {
        let record = record(days: 0..<14)
        #expect(!isDue(record, on: 13))
        #expect(isDue(record, on: 14))
    }

    /// Used now and then, it's the seven days.
    @Test func afterSevenDaysOfUse() {
        let six = [0, 10, 20, 30, 40, 50]
        #expect(!isDue(record(days: six), on: 60))
        #expect(isDue(record(days: six + [60]), on: 60))
    }

    /// A day counts once, however much is written on it, from midnight to midnight where the person is.
    @Test func aDayCountsOnce() {
        var record = RatingRecord()
        let midnight = calendar.startOfDay(for: start)
        let isNews = (0...24).map { record.used(at: midnight + Double($0) * 3600, calendar: calendar) }
        #expect(isNews == [true] + Array(repeating: false, count: 23) + [true])
        #expect(!isDue(record, on: 60))
    }

    /// Asked once, it asks again after four months, two weeks and seven days of use among them, and
    /// only about another version.
    @Test func againAfterFourMonthsAndAnotherVersion() {
        var record = record(days: 0..<14)
        record.asked(at: day(14), version: "1.2")
        #expect(!isDue(record, on: 14))
        #expect(!isDue(record, on: 200, version: "1.3"))
        for number in 15..<40 { _ = record.used(at: day(number), calendar: calendar) }
        #expect(!isDue(record, on: 40, version: "1.3"))
        #expect(!isDue(record, on: 130, version: "1.3"))
        #expect(isDue(record, on: 140, version: "1.3"))
        #expect(!isDue(record, on: 140, version: "1.2"))
    }

    /// What's kept comes back as it was.
    @Test func itsKept() throws {
        var record = record(days: 0..<14)
        #expect(try JSONDecoder().decode(RatingRecord.self, from: JSONEncoder().encode(record)) == record)
        record.asked(at: day(14), version: "1.2")
        #expect(try JSONDecoder().decode(RatingRecord.self, from: JSONEncoder().encode(record)) == record)
    }
}

/// Among the windows' tests, one after another with them: they share which window's in front.
extension WindowTests {
    /// Where Bite asks, once it's been used for long enough: on a page that's done, with nothing going on.
    ///
    /// The pause before it asks ends when a test says so. The clock runs in one test only, since what
    /// other tests type meanwhile puts the asking off, as a person does.
    @MainActor struct RatingRequestTests {
        /// Bite in a window of its own, on a page, with what asks for a rating and how often it has.
        private final class Bite {
            let store = DotStore(folder: FileManager.default.temporaryDirectory.appending(path: "BiteRatingTests-\(UUID().uuidString)"))
            let model = PageWindow(page: 0)
            let pager = DotPagerCoordinator()
            let window: UIWindow
            let defaults: UserDefaults
            private let suite = "BiteRatingTests-\(UUID().uuidString)"
            var asked = 0
            var isRecording = false

            /// Used for long enough, or as `record` has it.
            init(_ markdown: String, record: RatingRecord? = nil, pause: Duration = .seconds(60)) throws {
                EditorHarness.privatePreferences
                defaults = try #require(UserDefaults(suiteName: suite))
                if let record { defaults.set(try JSONEncoder().encode(record), forKey: "rating") }
                let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
                window = UIWindow(windowScene: scene)
                window.rootViewController = UIViewController()
                pager.container.frame = window.bounds
                window.rootViewController?.view.addSubview(pager.container)
                window.makeKeyAndVisible()
                store.update(dot: 0, markdown: markdown)
                pager.connect(to: store, in: model)
                PageWindows.shared.makeCurrent(model)
                pager.container.layoutIfNeeded()
                RatingRequest.shared = RatingRequest(defaults: defaults, isRipe: record == nil, pause: pause,
                                                     isRecording: { [weak self] in self?.isRecording == true },
                                                     ask: { [weak self] _ in self?.asked += 1 })
            }

            var page: EditorController { pager.controllers[0] }

            /// What's kept of it.
            var record: RatingRecord? {
                defaults.data(forKey: "rating").flatMap { try? JSONDecoder().decode(RatingRecord.self, from: $0) }
            }

            /// Ticks the to-do that starts with `text`, or unticks it, as a tap on its box does.
            func tick(_ text: String) throws {
                let toDo = try #require(page.toDos().first { $0.text.hasPrefix(text) })
                page.toggleTodo(at: toDo.location)
                page.reportPendingChange()
            }

            /// Types at the end of the page. It tells of it a moment later: with the next `pause`.
            func type(_ text: String) {
                page.textView.selectedRange = NSRange(location: page.textView.textStorage.length - 1, length: 0)
                for character in text where page.textView(page.textView, shouldChangeTextIn: page.textView.selectedRange,
                                                          replacementText: String(character)) {
                    page.textView.insertText(String(character))
                }
            }

            /// As a finger comes down in the window.
            func touch() {
                for recognizer in window.gestureRecognizers ?? [] where recognizer is UseRecognizer {
                    recognizer.touchesBegan([], with: UIEvent())
                }
            }

            /// As two seconds go by with nothing touched.
            func pause() {
                page.reportPendingChange()
                RatingRequest.shared?.pauseIsOver()
            }

            func close() {
                RatingRequest.shared = nil
                page.textView.resignFirstResponder()
                window.isHidden = true
                defaults.removePersistentDomain(forName: suite)
            }
        }

        /// None in a build made for testing, where the App Store's window comes up every time.
        @Test func noneHere() {
            #expect(RatingRequest.shared == nil)
        }

        @Test func asTheLastToDoIsTicked() async throws {
            let bite = try Bite("# Groceries\n- [ ] Milk\n- [ ] Bread\n- [x] Eggs\n")
            defer { bite.close() }
            try bite.tick("Milk")
            bite.pause()
            #expect(bite.asked == 0, "Bread's still to get.")
            try bite.tick("Bread")
            #expect(bite.asked == 0, "Not at once.")
            bite.pause()
            #expect(bite.asked == 1)
            try await Task.sleep(for: .milliseconds(50))
            #expect((bite.window.gestureRecognizers ?? []).allSatisfy { !($0 is UseRecognizer) }, "It leaves nothing behind.")
        }

        @Test func notAsOneIsUnticked() throws {
            let bite = try Bite("- [x] Milk\n- [x] Bread\n")
            defer { bite.close() }
            try bite.tick("Milk")
            bite.pause()
            #expect(bite.asked == 0)
        }

        @Test func notWithAFingerOnIt() throws {
            let bite = try Bite("- [ ] Milk\n")
            defer { bite.close() }
            try bite.tick("Milk")
            bite.touch()
            bite.pause()
            #expect(bite.asked == 0)
        }

        /// VoiceOver takes the touches, and moves on to something else.
        @Test func notWithVoiceOverMovingOn() throws {
            let bite = try Bite("- [ ] Milk\n")
            defer { bite.close() }
            try bite.tick("Milk")
            NotificationCenter.default.post(name: UIAccessibility.elementFocusedNotification, object: nil)
            bite.pause()
            #expect(bite.asked == 0)
        }

        @Test func asTheKeysArePutAway() throws {
            let bite = try Bite("Hello\n")
            defer { bite.close() }
            try #require(bite.page.textView.becomeFirstResponder())
            bite.type(" there")
            bite.pause()
            #expect(bite.asked == 0, "Not with the keys up.")
            bite.page.textView.resignFirstResponder()
            bite.pause()
            #expect(bite.asked == 1)
            // Up and away again with nothing written.
            bite.page.textView.becomeFirstResponder()
            bite.page.textView.resignFirstResponder()
            bite.pause()
            #expect(bite.asked == 1)
        }

        /// Put away right after the last letter, before the page has told of it.
        @Test func asTheKeysArePutAwayAtOnce() throws {
            let bite = try Bite("Hello\n")
            defer { bite.close() }
            try #require(bite.page.textView.becomeFirstResponder())
            bite.type("!")
            bite.page.textView.resignFirstResponder()
            bite.pause()
            #expect(bite.asked == 1)
        }

        @Test func notWithSomethingLeftToDo() throws {
            let bite = try Bite("- [ ] Milk\n")
            defer { bite.close() }
            try #require(bite.page.textView.becomeFirstResponder())
            bite.type(" and bread")
            bite.page.textView.resignFirstResponder()
            bite.pause()
            #expect(bite.asked == 0)
        }

        /// Ticked with the keys up, the page is still being typed in.
        @Test func notInTheMiddleOfTyping() throws {
            let bite = try Bite("- [ ] Milk\n")
            defer { bite.close() }
            try #require(bite.page.textView.becomeFirstResponder())
            try bite.tick("Milk")
            bite.pause()
            #expect(bite.asked == 0)
        }

        @Test func notWhileRecording() throws {
            let bite = try Bite("- [ ] Milk\n")
            defer { bite.close() }
            bite.isRecording = true
            try bite.tick("Milk")
            bite.pause()
            #expect(bite.asked == 0)
        }

        /// Record tapped, a sheet come up, or the page turned, in the moment between.
        @Test func notWithSomethingElseGoingOnByThen() throws {
            let bite = try Bite("- [ ] Milk\n")
            defer { bite.close() }
            try bite.tick("Milk")
            let sheet = UIViewController()
            bite.window.rootViewController?.present(sheet, animated: false)
            bite.pause()
            #expect(bite.asked == 0)
            sheet.dismiss(animated: false)
            try bite.tick("Milk")
            try bite.tick("Milk")
            bite.isRecording = true
            bite.pause()
            #expect(bite.asked == 0)
            bite.isRecording = false
            try bite.tick("Milk")
            try bite.tick("Milk")
            bite.model.page = 1
            bite.pause()
            #expect(bite.asked == 0)
        }

        /// Left right after, Bite doesn't ask as it's opened again.
        @Test func notOnceItsLeft() throws {
            let bite = try Bite("- [ ] Milk\n")
            defer { bite.close() }
            try bite.tick("Milk")
            NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: bite.window.windowScene)
            bite.pause()
            #expect(bite.asked == 0)
        }

        /// What another device does to the page is none of this device's use.
        @Test func notForWhatComesFromElsewhere() throws {
            let bite = try Bite("- [ ] Milk\n")
            defer { bite.close() }
            bite.store.applyRemote(dot: 0, markdown: "- [x] Milk\n")
            #expect(bite.page.toDos().map(\.isChecked) == [true])
            bite.pause()
            #expect(bite.asked == 0)
            #expect(bite.record == nil)
        }

        /// A new Bite asks for nothing, and notes the day.
        @Test func notWhileItsNew() throws {
            let bite = try Bite("- [ ] Milk\n", record: RatingRecord())
            defer { bite.close() }
            try bite.tick("Milk")
            bite.pause()
            #expect(bite.asked == 0)
            #expect(bite.record != nil && bite.record != RatingRecord())
        }

        /// Used on seven days of two weeks, it asks, once.
        @Test func onceItsBeenUsed() throws {
            var record = RatingRecord()
            for days in (9...15).reversed() { _ = record.used(at: .now - Double(days) * 24 * 60 * 60) }
            let bite = try Bite("- [ ] Milk\n", record: record)
            defer { bite.close() }
            try bite.tick("Milk")
            bite.pause()
            #expect(bite.asked == 1)
            try bite.tick("Milk")
            try bite.tick("Milk")
            bite.pause()
            #expect(bite.asked == 1)
        }

        /// With the clock running: again if another test's typing put it off.
        @Test func onceNothingsTouchedForAWhile() async throws {
            let bite = try Bite("- [ ] Milk\n", pause: .milliseconds(100))
            defer { bite.close() }
            for _ in 0..<50 where bite.asked == 0 {
                PageWindows.shared.makeCurrent(bite.model)
                try bite.tick("Milk")
                #expect(bite.asked == 0)
                try await Task.sleep(for: .milliseconds(200))
                if bite.asked == 0 { try bite.tick("Milk") }
            }
            #expect(bite.asked == 1)
        }
    }
}
