import Foundation

extension SoundWriter.Source {
    /// Soniox, with keys from Bite's relay. What's said is heard against `text`, the page as it is
    /// by then, for names and words on it to be written as they are there.
    static func soniox(_ relay: VoiceRelay, tellsLanguages: Bool, heardAgainst text: @escaping @MainActor () -> String) -> Self {
        Self(key: {
            #if DEBUG
            if VoiceTrial.isOffline { throw URLError(.notConnectedToInternet) }
            #endif
            let reports = VoiceAllowance.reports
            do {
                let key = try await relay.sonioxKey(reports: reports)
                VoiceAllowance.heard(reports)
                return key
            } catch let error as VoiceRelay.UsedUp {
                VoiceAllowance.heard(reports)
                throw error
            }
        }, stream: { sound, from, to in
            let session = SonioxSession(configuration: configuration(heardAgainst: text(), tellsLanguages: tellsLanguages),
                                        sound: sound, from: from, to: to)
            #if DEBUG
            VoiceTrial.follow(session)
            #endif
            return session
        }, ran: { session, seconds in
            VoiceAllowance.ran(session, seconds: seconds)
        })
    }

    /// What Soniox is told first: the model, the audio's format, the languages to expect, and
    /// `text`, for names and words in it to be heard as written there. `tellsLanguages`, each word
    /// comes with the language it was said in.
    private static func configuration(heardAgainst text: String, tellsLanguages: Bool) -> [String: Any] {
        var configuration: [String: Any] = [
            "model": "stt-rt-v5",
            "audio_format": "pcm_s16le",
            "sample_rate": 16000,
            "num_channels": 1,
            "language_hints": languageHints,
            // Words go final as soon as the speaker pauses, rather than waiting on what comes
            // next: less of the end of what's said is still being made out.
            "enable_endpoint_detection": true,
        ]
        if tellsLanguages { configuration["enable_language_identification"] = true }
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            configuration["context"] = ["text": text]
        }
        return configuration
    }

    /// The languages the person reads, as Soniox names them, English among them: Chinese is
    /// spoken with English words in it (user, 2026-11-01).
    private static var languageHints: [String] {
        var hints: [String] = []
        for language in Locale.preferredLanguages {
            guard let code = Locale(identifier: language).language.languageCode?.identifier, !hints.contains(code) else { continue }
            hints.append(code)
        }
        if !hints.contains("en") { hints.append("en") }
        return Array(hints.prefix(4))
    }
}
