import AVFoundation

/// Records for as long as it's to, whatever happens to the microphone meanwhile (user, 2026-12-28).
/// A call that's taken, Siri or an alarm has it for a while: the recording's paused, and goes on by
/// itself once they're done. A headset put on or taken off changes what there is to record with: it
/// goes on with what's there now. It never lets on to be recording when no sound comes. How the
/// device's own microphone is had is in `Microphone`; here is when.
nonisolated final class MicCapture: @unchecked Sendable {
    /// What becomes of it on its way, once it's started.
    enum Change {
        /// Something else has the microphone.
        case paused
        /// It's free again, and being had back: that can take a few tries.
        case tries
        /// It has it back.
        case goesOn
        /// It couldn't have it back, having tried for half a minute: why. It's tried again once it's
        /// said to be free, Bite comes to the front, or it's asked to (see `goOn`).
        case waits(any Error)
        /// It wouldn't start at all: why.
        case lost(any Error)
    }

    /// Where the microphone and the audio session are started and stopped, one after another, off
    /// the main thread, where either held the screen still: stopping, half a second or more, the
    /// "…" button's bars caught as they were (user, 2026-12-14), and starting, a few tenths of a
    /// second, the "…" menu as it closed (user, 2026-12-16).
    static let queue = DispatchQueue(label: "com.chenyeni.bite.microphone", qos: .userInitiated)

    /// When something's done later, and what time it is: a test has its own.
    struct Clock: Sendable {
        var now: @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
        var after: @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void = { seconds, step in
            MicCapture.queue.asyncAfter(deadline: .now() + seconds, execute: step)
        }
    }

    private enum State {
        case off
        case recording
        /// Something else has it.
        case taken
    }

    private let source: any MicSource
    private let clock: Clock
    private let onChange: @Sendable (Change) -> Void
    private var state = State.off
    /// Told that it's paused, and not since that it goes on.
    private var isPaused = false
    private var isInFront = true
    /// Goes up with every new try to have the microphone, which ends the ones before.
    private var round = 0
    private var isTrying = false
    /// When sound last came, and when the microphone was last opened, or tried.
    private var lastSound: TimeInterval = 0
    private var lastOpened: TimeInterval = 0

    /// Seconds between one try to have the microphone back and the next: half a minute in all, as
    /// long as the system lets Bite run out of sight without it.
    private static let waits = [0, 0.3, 0.7, 1.5, 3, 5, 8, 10]
    /// Seconds without any sound, a tenth of a second's coming each time, before it's opened again;
    /// before it's not taken to be recording any more; and before it waits instead.
    private static let quiet = 2.5
    private static let pausing = 5.0
    private static let waiting = 30.0
    /// How often it's looked at in front whether it's free: what had it may not say so.
    private static let inFrontWait = 4.0

    /// `source` records, on `queue`; `onChange` is told on it.
    init(source: any MicSource, clock: Clock = Clock(), onChange: @escaping @Sendable (Change) -> Void) {
        self.source = source
        self.clock = clock
        self.onChange = onChange
        source.onEvent = { [weak self] event in self?.heard(of: event) }
    }

    /// Starts recording, Bite in front. On `queue`, as are all of these.
    func start() {
        guard state == .off else { return }
        do {
            try source.open(.taking(inFront: true))
            state = .recording
            lastSound = clock.now()
            lastOpened = lastSound
            watch()
        } catch {
            source.close()
            source.giveBack()
            VoiceLog.note("The microphone wouldn't start: \(VoiceLog.name(of: error))")
            onChange(.lost(error))
        }
    }

    /// Stops recording for good, and lets others play on.
    func stop() {
        round += 1
        guard state != .off else { return }
        state = .off
        source.close()
        source.giveBack()
    }

    /// Bite has come to the front, or gone out of sight.
    func moved(toFront isInFront: Bool) {
        self.isInFront = isInFront
        if isInFront, source.isFree { goOn() }
    }

    /// Has the microphone again, if something else had it: asked to, or as it's free again.
    func goOn() {
        guard state == .taken else { return }
        onChange(.tries)
        open(.taking(inFront: isInFront), waits: Self.waits)
    }

    private func heard(of event: MicEvent) {
        guard state != .off else { return }
        switch event {
        case .sound:
            lastSound = clock.now()
            guard isPaused, state == .recording else { return }
            isPaused = false
            VoiceLog.note("The recording goes on")
            onChange(.goesOn)
        case .taken:
            round += 1
            isTrying = false
            state = .taken
            source.close()
            pause()
        case .free:
            goOn()
        case .changed:
            VoiceLog.note("There's something else to record with")
            // Taken, it's had back later, whatever it is then.
            if state == .recording, !isTrying { open(.again, waits: Self.waits) }
        case .reset:
            VoiceLog.note("The system's audio started over")
            state = .taken
            source.close()
            pause()
            goOn()
        }
    }

    private func pause() {
        guard !isPaused else { return }
        isPaused = true
        VoiceLog.note("The recording's paused")
        onChange(.paused)
    }

    /// Opens it, trying again for a while if it won't. Whether it records is told by its sound.
    private func open(_ opening: MicOpening, waits: [TimeInterval]) {
        round += 1
        isTrying = true
        attempt(opening, waits: waits[...], round: round)
    }

    private func attempt(_ opening: MicOpening, waits: ArraySlice<TimeInterval>, round: Int) {
        guard let wait = waits.first else { return }
        let step: @Sendable () -> Void = { [weak self] in
            guard let self, self.round == round, state != .off else { return }
            source.close()
            lastOpened = clock.now()
            do {
                try source.open(opening)
                isTrying = false
                // How long there's been no sound is counted from here, none having been due.
                if state == .taken { lastSound = lastOpened }
                state = .recording
            } catch {
                source.close()
                VoiceLog.note("The microphone couldn't be had: \(VoiceLog.name(of: error))")
                let left = waits.dropFirst()
                if left.isEmpty {
                    giveUpForNow(because: error)
                } else {
                    // What's there now may take all of it: a headset gone, the session with it.
                    attempt(.taking(inFront: isInFront), waits: left, round: round)
                }
            }
        }
        if wait == 0 { step() } else { clock.after(wait, step) }
    }

    /// Doesn't have it, and doesn't try any more for now.
    private func giveUpForNow(because error: any Error) {
        round += 1
        isTrying = false
        state = .taken
        source.close()
        pause()
        VoiceLog.note("The recording waits")
        onChange(.waits(error))
    }

    /// Looks every second whether sound still comes.
    private func watch() {
        clock.after(1) { [weak self] in
            guard let self, state != .off else { return }
            look()
            if state != .off { watch() }
        }
    }

    private func look() {
        let now = clock.now()
        if state == .taken {
            if isInFront, !isTrying, now - lastOpened > Self.inFrontWait, source.isFree { goOn() }
            return
        }
        guard now - lastSound > Self.quiet else { return }
        // It doesn't let on to be recording.
        if now - lastSound > Self.pausing { pause() }
        if now - lastSound > Self.waiting {
            VoiceLog.note("No sound came for half a minute")
            giveUpForNow(because: Microphone.NoInput())
        } else if !isTrying, now - lastOpened > Self.quiet {
            VoiceLog.note("No sound comes")
            // Opened again already, and still none: all of it's taken anew, if nobody else has it.
            open(isPaused && source.isFree ? .taking(inFront: isInFront) : .again, waits: Self.waits)
        }
    }
}

/// What `MicCapture` records with: the device's microphone, or a test's own. All of it on
/// `MicCapture.queue`.
nonisolated protocol MicSource: AnyObject, Sendable {
    var onEvent: @Sendable (MicEvent) -> Void { get set }
    /// Whether nothing else has the microphone, as far as can be told: it's not taken from another
    /// app in the middle of something.
    var isFree: Bool { get }
    /// Has the microphone and records.
    func open(_ opening: MicOpening) throws
    /// Stops recording, for now or for good.
    func close()
    /// Lets others have it, and play on.
    func giveBack()
}

nonisolated enum MicOpening: Equatable, Sendable {
    /// From the start, or back from what had it.
    case taking(inFront: Bool)
    /// Still had, but what there is to record with has changed.
    case again
}

nonisolated enum MicEvent: Equatable, Sendable {
    /// Some sound came, whatever's in it.
    case sound
    /// Something else has the microphone: a call, Siri, an alarm.
    case taken
    /// It's free again.
    case free
    /// There's something else to record with: a headset was put on or taken off.
    case changed
    /// The system's audio started over: nothing of before is good any more.
    case reset
}
