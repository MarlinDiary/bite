import CryptoKit
import DeviceCheck
import Foundation

/// How Bite shows the voice relay a request is its own, as shipped, from a real device: App Attest.
/// Once, a key made in the device's Secure Enclave is attested by Apple, for a challenge from the
/// relay; then each request is signed by that key. Its ID is kept here: a key the device no longer
/// has, after a restore onto another, or the relay no longer knows, is made and attested anew.
/// Requests go one at a time, as the relay takes each key's signatures in the order they were made.
///
/// The simulator can't attest: a debug build there is let in by the developer's token instead,
/// from `BITE_VOICE_TOKEN` in its environment, which no build that ships has.
actor RelayPass {
    static let shared = RelayPass()

    /// Whether requests can be signed here.
    nonisolated static var isAvailable: Bool {
        DCAppAttestService.shared.isSupported || developerToken != nil
    }

    #if DEBUG
    nonisolated static let developerToken = ProcessInfo.processInfo.environment["BITE_VOICE_TOKEN"].flatMap { $0.isEmpty ? nil : $0 }
    #else
    nonisolated static let developerToken: String? = nil
    #endif

    private static let keyName = "voiceRelayKey"
    private var attesting: Task<String, any Error>?
    private var isSending = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// Attests a key now, if there isn't one, so the first recording doesn't wait for it.
    func prepare(relay: VoiceRelay) async {
        guard DCAppAttestService.shared.isSupported else { return }
        _ = try? await attestedKey(relay: relay)
    }

    /// Sends `body` to the relay's `path`, signed, once its turn comes: what came back, and the
    /// status. A key the relay doesn't know is attested anew and the request sent again, once. One
    /// it knows and still turned away, as for a clock far off, stays: a new key changes nothing,
    /// and every recording attested another. `patience` is how many seconds it may go with no answer,
    /// those after it waiting.
    func send(_ body: Data, to path: String, relay: VoiceRelay, patience: TimeInterval = 60) async throws -> (data: Data, status: Int) {
        await turn()
        defer { done() }
        var isAgain = false
        while true {
            var request = try await signed(body, to: relay.url.appending(path: path), relay: relay)
            request.timeoutInterval = patience
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401, !isAgain, DCAppAttestService.shared.isSupported, VoiceRelay.isUnknownKey(data) {
                forget()
                isAgain = true
                continue
            }
            return (data, status)
        }
    }

    private func signed(_ body: Data, to url: URL, relay: VoiceRelay) async throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let service = DCAppAttestService.shared
        if !service.isSupported, let token = Self.developerToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            return request
        }
        let hash = Data(SHA256.hash(data: body))
        var key = try await attestedKey(relay: relay)
        let assertion: Data
        do {
            assertion = try await service.generateAssertion(key, clientDataHash: hash)
        } catch let error as DCError where error.code == .invalidKey {
            forget()
            key = try await attestedKey(relay: relay)
            assertion = try await service.generateAssertion(key, clientDataHash: hash)
        }
        request.setValue(key, forHTTPHeaderField: "X-Bite-Key")
        request.setValue(assertion.base64EncodedString(), forHTTPHeaderField: "X-Bite-Assertion")
        return request
    }

    /// The attested key's ID, a key attested first if there's none: one at a time.
    private func attestedKey(relay: VoiceRelay) async throws -> String {
        if let key = UserDefaults.standard.string(forKey: Self.keyName) { return key }
        if let attesting { return try await attesting.value }
        let task = Task { try await Self.attest(relay: relay) }
        attesting = task
        defer { attesting = nil }
        let key = try await task.value
        UserDefaults.standard.set(key, forKey: Self.keyName)
        return key
    }

    private static func attest(relay: VoiceRelay) async throws -> String {
        let service = DCAppAttestService.shared
        let key = try await service.generateKey()
        let challenge = try await relay.challenge()
        let attestation = try await service.attestKey(key, clientDataHash: Data(SHA256.hash(data: challenge)))
        try await relay.keep(key: key, attestation: attestation, challenge: challenge)
        return key
    }

    private func forget() {
        UserDefaults.standard.removeObject(forKey: Self.keyName)
    }

    private func turn() async {
        if isSending {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            isSending = true
        }
    }

    private func done() {
        if waiting.isEmpty {
            isSending = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}
