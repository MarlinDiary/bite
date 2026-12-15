import Foundation

/// The choices in Settings, the same on the phone and the Mac. Each is kept in the defaults, and
/// a change is posted as `didChange`, which the pages and iCloud sync follow.
enum Preferences {
    static let didChange = Notification.Name("BitePreferencesDidChange")
    /// The tests' own in place of the app's, so they don't change the person's choices. In Bite's
    /// share extension, Bite's copy (see `keepCopy`).
    static var defaults = UserDefaults.standard
    /// Where Bite keeps a copy of the choices for its extensions, which can't read its own, so a page
    /// shared to looks as it does in Bite. None in tests and snapshots, whose choices are their own.
    private(set) static var copy: UserDefaults?

    /// Keeps a copy of every choice in `copy` from now on, starting with each as it is now.
    static func keepCopy(in copy: UserDefaults?) {
        self.copy = copy
        for key in keys {
            copy?.set(defaults.object(forKey: key), forKey: key)
        }
    }

    /// Whether the pages sync through iCloud. On unless turned off.
    static var syncsWithICloud: Bool {
        get { defaults.object(forKey: syncsWithICloudKey) as? Bool ?? true }
        set { set(newValue, forKey: syncsWithICloudKey) }
    }

    /// Whether misspelt words are underlined. Off unless turned on: notes go down fast and as
    /// typed, and the red lines only got in the way.
    static var checksSpelling: Bool {
        get { defaults.bool(forKey: checksSpellingKey) }
        set { set(newValue, forKey: checksSpellingKey) }
    }

    /// On the Mac, whether the panel is a pane of Liquid Glass rather than a page. Off unless
    /// turned on.
    static var panelIsGlass: Bool {
        get { defaults.bool(forKey: panelIsGlassKey) }
        set { set(newValue, forKey: panelIsGlassKey) }
    }

    /// On the phone, whether a checkbox clicks under the finger as it's ticked, and the dot bar
    /// ticks as a finger slides along it. On unless turned off.
    static var playsHaptics: Bool {
        get { defaults.object(forKey: playsHapticsKey) as? Bool ?? true }
        set { set(newValue, forKey: playsHapticsKey) }
    }

    /// Whether the pages can be found in Spotlight, on this device (see `SpotlightIndex`). On
    /// unless turned off, as the Notes app's are.
    static var showsInSpotlight: Bool {
        get { defaults.object(forKey: showsInSpotlightKey) as? Bool ?? true }
        set { set(newValue, forKey: showsInSpotlightKey) }
    }

    /// On a phone, whether Bite stays upright when the phone is turned on its side. Off unless
    /// turned on.
    static var locksPortrait: Bool {
        get { defaults.bool(forKey: locksPortraitKey) }
        set { set(newValue, forKey: locksPortraitKey) }
    }

    /// On the phone, whether the screen stays on while Bite is in front, rather than dimming and
    /// locking when Auto-Lock says. The phone's own Always On display is the system's alone. Off
    /// unless turned on.
    static var keepsScreenOn: Bool {
        get { defaults.bool(forKey: keepsScreenOnKey) }
        set { set(newValue, forKey: keepsScreenOnKey) }
    }

    /// Whether the dot of the page on screen glows in the dot bar: on a screen that can, HDR, it's
    /// lit past white (see `DotIndicator`). Off unless turned on.
    static var dotGlows: Bool {
        get { defaults.bool(forKey: dotGlowsKey) }
        set { set(newValue, forKey: dotGlowsKey) }
    }

    /// Whether a web page linked from a page opens in Bite, in Safari's own view over the page,
    /// Done coming back to it, rather than in the person's browser. On unless turned off. The
    /// phone's: a Mac's opens it in the browser, as its other apps do.
    static var opensLinksInBite: Bool {
        get { defaults.object(forKey: opensLinksInBiteKey) as? Bool ?? true }
        set { set(newValue, forKey: opensLinksInBiteKey) }
    }

    /// On a phone and an iPad, whether what's said while recording, and part of the page, may go to
    /// Soniox to be written down, and, while tidying is on, to Anthropic's Claude to be tidied (see
    /// `VoiceInput`). Asked the first time Record is tapped, as App Review wants before anything
    /// goes to another company's AI, and turned off again in Settings. Off until allowed.
    static var allowsVoiceInput: Bool {
        get { defaults.bool(forKey: allowsVoiceInputKey) }
        set { set(newValue, forKey: allowsVoiceInputKey) }
    }

    /// On a Mac, how big a page's text is, in steps up from the usual size, or down for less than
    /// 0 (see `TextSizes.steps`): from Settings, or ⌘+ and ⌘−. A phone's and an iPad's follow
    /// the system's text size. The usual size unless changed.
    static var textSize: Int {
        get { defaults.integer(forKey: textSizeKey) }
        set {
            guard defaults.integer(forKey: textSizeKey) != newValue else { return }
            defaults.set(newValue, forKey: textSizeKey)
            copy?.set(newValue, forKey: textSizeKey)
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }

    private static let syncsWithICloudKey = "syncsWithICloud"
    private static let showsInSpotlightKey = "showsInSpotlight"
    private static let checksSpellingKey = "checksSpelling"
    private static let panelIsGlassKey = "panelIsGlass"
    private static let playsHapticsKey = "playsHaptics"
    private static let locksPortraitKey = "locksPortrait"
    private static let keepsScreenOnKey = "keepsScreenOn"
    private static let dotGlowsKey = "dotGlows"
    private static let opensLinksInBiteKey = "opensLinksInBite"
    private static let allowsVoiceInputKey = "allowsVoiceInput"
    private static let textSizeKey = "textSize"
    private static let keys = [syncsWithICloudKey, showsInSpotlightKey, checksSpellingKey, panelIsGlassKey, playsHapticsKey,
                               locksPortraitKey, keepsScreenOnKey, dotGlowsKey, opensLinksInBiteKey, textSizeKey]

    private static func set(_ value: Bool, forKey key: String) {
        guard defaults.object(forKey: key) as? Bool != value else { return }
        defaults.set(value, forKey: key)
        copy?.set(value, forKey: key)
        NotificationCenter.default.post(name: didChange, object: nil)
    }
}

/// What Settings says before every page is reset (see `DotStore.resetAllPages`).
enum PageReset {
    static var message: String {
        // Whole sentences, each language's own way round.
        Preferences.syncsWithICloud
            ? String(localized: "All seven pages go back to how they were the first time Bite opened, here and on your other devices. This can't be undone.")
            : String(localized: "All seven pages go back to how they were the first time Bite opened. This can't be undone.")
    }
}
