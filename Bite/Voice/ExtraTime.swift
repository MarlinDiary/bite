import UIKit

/// Time to finish something once Bite's out of sight and isn't recording: the system gives half a
/// minute or so before it stops it.
@MainActor
final class ExtraTime {
    private let name: String
    private var task = UIBackgroundTaskIdentifier.invalid

    init(for name: String) {
        self.name = name
    }

    /// Asks for it, unless it's been asked for already. `onUp` is told as it runs out.
    func begin(onUp: @escaping @MainActor () -> Void = {}) {
        guard task == .invalid else { return }
        task = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated {
                onUp()
                self?.end()
            }
        }
    }

    /// Done with it: none of it's kept for nothing.
    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
