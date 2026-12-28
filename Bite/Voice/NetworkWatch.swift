import Network

/// Tells when there's a network again, or another one than before: what waits to be sent is sent
/// then, rather than at the next try.
@MainActor
final class NetworkWatch {
    private let monitor = NWPathMonitor()

    init(onBack: @escaping @MainActor () -> Void) {
        monitor.pathUpdateHandler = { path in
            let isThere = path.status == .satisfied
            VoiceLog.note("Network \(isThere ? "there" : "gone"): \(path.availableInterfaces.map { "\($0.type)" })")
            guard isThere else { return }
            Task { @MainActor in onBack() }
        }
        monitor.start(queue: .global(qos: .utility))
    }

    deinit {
        monitor.cancel()
    }
}
