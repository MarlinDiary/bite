import Foundation

/// What Bite knows here of the device's hour of voice input (see Server/voice src/allowance.ts):
/// how long recordings ran, kept till the relay has heard, and once the hour's used, when a
/// minute's back, so Record can say so without asking.
@MainActor
enum VoiceAllowance {
    private static let reportsKey = "voiceReports"
    private static let renewalKey = "voiceRenewal"

    /// Reports the relay hasn't heard yet.
    static var reports: [VoiceRelay.Report] {
        get {
            guard let data = UserDefaults.standard.data(forKey: reportsKey) else { return [] }
            return (try? JSONDecoder().decode([VoiceRelay.Report].self, from: data)) ?? []
        }
        set {
            if newValue.isEmpty {
                UserDefaults.standard.removeObject(forKey: reportsKey)
            } else {
                UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: reportsKey)
            }
        }
    }

    /// Notes that the recording `session` has run `seconds`, so far or in all.
    static func ran(_ session: String, seconds: Double) {
        reports = reports.filter { $0.session != session } + [VoiceRelay.Report(session: session, seconds: seconds)]
    }

    /// Lets go of reports the relay has heard: those sent it, unless one's changed since.
    static func heard(_ sent: [VoiceRelay.Report]) {
        reports = reports.filter { !sent.contains($0) }
    }

    /// Tells the relay what it hasn't heard of how long recordings ran; what doesn't reach it goes
    /// with the next one's key.
    static func report(with relay: VoiceRelay) {
        let reports = reports
        guard !reports.isEmpty else { return }
        Task {
            guard (try? await relay.report(reports)) != nil else { return }
            heard(reports)
        }
    }

    /// When a minute's back, once the hour's used.
    static var renewal: Date? {
        get { UserDefaults.standard.object(forKey: renewalKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: renewalKey) }
    }
}
