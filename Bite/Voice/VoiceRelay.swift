import Foundation

/// Bite's voice relay (Server/voice): it hands out short-lived Soniox keys to transcribe with, an
/// hour a day for each device, and has Claude tidy what was said, so neither service's own key is
/// ever in the app. It takes only requests signed as Bite's own (see `RelayPass`).
nonisolated struct VoiceRelay: Sendable {
    let url: URL

    /// The relay Bite was built with, from VoiceRelay.plist: none in a build without one, which
    /// then has no voice input. It holds only the relay's address, nothing that lets anyone in.
    static let shared: VoiceRelay? = {
        guard let file = Bundle.main.url(forResource: "VoiceRelay", withExtension: "plist"),
              let values = NSDictionary(contentsOf: file),
              let address = values["URL"] as? String, let url = URL(string: address) else { return nil }
        return VoiceRelay(url: url)
    }()

    struct Failure: LocalizedError {
        let status: Int
        var errorDescription: String? { "The voice relay answered \(status)." }
    }

    /// The relay turned a request away though it knows the key: sent, by the device's clock, at a
    /// time far from now, as the relay checks it was sent just now.
    struct TurnedAway: LocalizedError {
        var errorDescription: String? { String(localized: "Check that this device's date and time are right, then try again.") }
    }

    /// What a reply other than the one hoped for says went wrong.
    static func failure(_ data: Data, status: Int) -> any Error {
        status == 401 && refusal(in: data) == "untrusted" ? TurnedAway() : Failure(status: status)
    }

    /// Whether `error` is the relay turning a request away, which asking again doesn't change, rather
    /// than the network or something on the way failing.
    static func isRefusal(_ error: any Error) -> Bool {
        if error is TurnedAway { return true }
        guard let status = (error as? Failure)?.status else { return false }
        return (400..<500).contains(status) && status != 408 && status != 429
    }

    /// Whether a refusal says the relay doesn't know the key: not attested yet, or forgotten.
    static func isUnknownKey(_ data: Data) -> Bool {
        refusal(in: data) == "unknown_key"
    }

    private static func refusal(in data: Data) -> String? {
        (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
    }

    /// The device's hour of voice input is used: a minute's back at `renewal`.
    struct UsedUp: Error {
        let renewal: Date
    }

    /// A tidy that stopped before Claude finished it.
    struct CutShort: Error {}

    /// What the relay sends after the tidy text once Claude has finished it (Server/voice
    /// src/written.ts). A reply without it was cut short: by Claude reaching how much it may
    /// write, after a long recording, or by a failure on the way.
    static let finished: Character = "\u{4}"

    /// A Soniox key for one recording, to be used within 5 minutes, once. The recording may run
    /// `seconds`, what's left of the device's hour; if it runs them all, a minute's back at
    /// `renewal`.
    struct Key: Sendable {
        let apiKey: String
        /// The recording, as the relay counts it: none for the developer's own builds.
        let session: String?
        let seconds: Int
        let renewal: Date?
    }

    /// How long a recording ran, for the relay to count against the device's hour.
    struct Report: Codable, Equatable, Sendable {
        let session: String
        let seconds: Double
    }

    /// A key for a recording, with `reports` on earlier ones the relay hasn't heard yet. Throws
    /// `UsedUp` once the hour's used.
    func sonioxKey(reports: [Report]) async throws -> Key {
        struct Body: Encodable {
            let time: Int
            let reports: [Report]
        }
        let body = try JSONEncoder().encode(Body(time: Self.now, reports: reports))
        // Asked again before long: what's said waits for it.
        let (data, status) = try await RelayPass.shared.send(body, to: "v1/soniox-key", relay: self, patience: 12)
        return try Self.key(from: data, status: status)
    }

    /// The key in the relay's reply, or `UsedUp`, as it said.
    static func key(from data: Data, status: Int) throws -> Key {
        struct Reply: Decodable {
            let api_key: String?
            let session: String?
            let seconds: Int?
            let renews_at: String?
        }
        let reply = try? JSONDecoder().decode(Reply.self, from: data)
        if status == 429, let renewal = reply?.renews_at.flatMap(date) {
            throw UsedUp(renewal: renewal)
        }
        guard status == 200, let reply, let apiKey = reply.api_key, let seconds = reply.seconds else { throw failure(data, status: status) }
        return Key(apiKey: apiKey, session: reply.session, seconds: seconds, renewal: reply.renews_at.flatMap(date))
    }

    /// Tells the relay how long recordings ran.
    func report(_ reports: [Report]) async throws {
        struct Body: Encodable {
            let time: Int
            let reports: [Report]
        }
        let body = try JSONEncoder().encode(Body(time: Self.now, reports: reports))
        let (data, status) = try await RelayPass.shared.send(body, to: "v1/usage", relay: self, patience: 12)
        guard status == 204 else { throw Self.failure(data, status: status) }
    }

    /// `said`, written into a page after `page`, tidied by Claude: into what one person speaking
    /// meant to write there, or with several speaking, only cleaned up. Throws unless all of it
    /// came.
    func tidy(_ said: String, after page: String, speakers: Int) async throws -> String {
        struct Body: Encodable {
            let time: Int
            let said: String
            let page: String
            let speakers: Int
        }
        let body = try JSONEncoder().encode(Body(time: Self.now, said: said, page: page, speakers: speakers))
        let (data, status) = try await RelayPass.shared.send(body, to: "v1/tidy", relay: self)
        guard status == 200 else { throw Self.failure(data, status: status) }
        return try Self.whole(String(decoding: data, as: UTF8.self))
    }

    /// The tidy text in a reply, as long as all of it came: put in place of everything said, the
    /// part that came would lose the rest.
    static func whole(_ reply: String) throws -> String {
        guard reply.last == finished else { throw CutShort() }
        return String(reply.dropLast())
    }

    // MARK: Attesting (see `RelayPass`)

    /// A challenge from the relay to attest a key for.
    func challenge() async throws -> Data {
        struct Reply: Decodable {
            let challenge: String
        }
        let (data, response) = try await URLSession.shared.data(for: request("v1/attest/challenge", body: Data("{}".utf8)))
        try check(response, is: 200)
        guard let challenge = Data(base64Encoded: try JSONDecoder().decode(Reply.self, from: data).challenge) else {
            throw Failure(status: 200)
        }
        return challenge
    }

    /// Hands the relay a key attested for `challenge`, to keep.
    func keep(key: String, attestation: Data, challenge: Data) async throws {
        let body = try JSONEncoder().encode([
            "key": key,
            "attestation": attestation.base64EncodedString(),
            "challenge": challenge.base64EncodedString(),
        ])
        let (_, response) = try await URLSession.shared.data(for: request("v1/attest", body: body))
        try check(response, is: 204)
    }

    private func request(_ path: String, body: Data) -> URLRequest {
        var request = URLRequest(url: url.appending(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }

    private func check(_ response: URLResponse, is expected: Int) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == expected else { throw Failure(status: status) }
    }

    /// Now, in whole seconds since 1970, as the relay checks a request was sent just now.
    private static var now: Int {
        Int(Date().timeIntervalSince1970)
    }

    /// A time as the relay writes them, as JavaScript's `toISOString` does.
    static func date(_ text: String) -> Date? {
        try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text)
    }
}
