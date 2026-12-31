import AppKit
import Foundation

/// Small, pure decisions used by the app delegate. Kept apart from AppKit wiring so they can be tested.

/// Esc twice (and the abort hotkey) should only do something when Mindsurf is doing something.
/// Pressing Esc twice in another app while Mindsurf is idle used to play the abort chime and hide
/// the undo chip.
public enum KeyboardAbortPolicy {
    public struct Activity: Equatable, Sendable {
        public var phase: JarvisPhase
        public var hasRunningTask: Bool
        public var hasPendingConfirmation: Bool
        public var isSpeaking: Bool
        public var isCommandBarVisible: Bool
        public var isGuideActive: Bool
        public var isRecording: Bool
        public var isReplyStreaming: Bool

        public init(
            phase: JarvisPhase,
            hasRunningTask: Bool = false,
            hasPendingConfirmation: Bool = false,
            isSpeaking: Bool = false,
            isCommandBarVisible: Bool = false,
            isGuideActive: Bool = false,
            isRecording: Bool = false,
            isReplyStreaming: Bool = false
        ) {
            self.phase = phase
            self.hasRunningTask = hasRunningTask
            self.hasPendingConfirmation = hasPendingConfirmation
            self.isSpeaking = isSpeaking
            self.isCommandBarVisible = isCommandBarVisible
            self.isGuideActive = isGuideActive
            self.isRecording = isRecording
            self.isReplyStreaming = isReplyStreaming
        }
    }

    public static func shouldAct(_ activity: Activity) -> Bool {
        if activity.hasRunningTask || activity.hasPendingConfirmation { return true }
        if activity.isSpeaking || activity.isCommandBarVisible || activity.isGuideActive { return true }
        if activity.isRecording || activity.isReplyStreaming { return true }
        switch activity.phase {
        case .listening, .thinking, .acting, .confirming:
            return true
        case .sleeping, .error:
            return false
        }
    }
}

/// When the refining speech model (about 600 MB) is loaded. It used to unload the moment the
/// session slept, so the first command after any pause waited for a reload. It now lingers for a
/// few minutes, unless the Mac is in Low Power Mode or under thermal pressure.
public enum ParakeetResidency {
    public enum Decision: Equatable, Sendable {
        case load
        case unloadNow
        case unloadAfter(seconds: Double)
    }

    public static func decide(isSessionAwake: Bool, modeUsesParakeet: Bool, power: VoicePowerPolicy) -> Decision {
        guard modeUsesParakeet else { return .unloadNow }
        if isSessionAwake { return .load }
        let linger = power.parakeetLingerSeconds
        return linger > 0 ? .unloadAfter(seconds: linger) : .unloadNow
    }
}

/// Ad-hoc signed builds get a new code identity on every update, so the Accessibility and Screen
/// Recording switches in System Settings still look on but no longer apply to the new copy.
/// Nothing in the app used to explain that.
public enum PermissionRepair {
    public enum Kind: String, CaseIterable, Sendable {
        case accessibility
        case screenRecording

        public var title: String {
            switch self {
            case .accessibility: return "Accessibility"
            case .screenRecording: return "Screen Recording"
            }
        }

        /// The service name `tccutil` expects.
        public var tccService: String {
            switch self {
            case .accessibility: return "Accessibility"
            case .screenRecording: return "ScreenCapture"
            }
        }

        public var settingsURL: String {
            switch self {
            case .accessibility:
                return "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
            case .screenRecording:
                return "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
            }
        }
    }

    /// Permissions that were granted during setup but are no longer in effect: the signature of
    /// a stale grant. Before setup is complete, a missing permission is just not granted yet.
    public static func staleKinds(
        hasCompletedOnboarding: Bool,
        accessibility: Bool,
        screenRecording: Bool
    ) -> [Kind] {
        guard hasCompletedOnboarding else { return [] }
        var kinds: [Kind] = []
        if !accessibility { kinds.append(.accessibility) }
        if !screenRecording { kinds.append(.screenRecording) }
        return kinds
    }

    public static let explanation =
        "macOS ties these permissions to the exact copy of Mindsurf that asked for them. After an update the switch can still look on in System Settings while it no longer applies. Remove Mindsurf from the list (select it and click the minus button), then turn it on again."

    /// Arguments for `/usr/bin/tccutil`, which clears this app's old entry so macOS asks afresh.
    /// Returns nil for a bundle identifier that is not a plain reverse-DNS name.
    public static func tccutilArguments(kind: Kind, bundleID: String) -> [String]? {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-"))
        guard !trimmed.isEmpty,
              trimmed.contains("."),
              trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }
        return ["reset", kind.tccService, trimmed]
    }

    /// Clears Mindsurf's own stale entry for `kind` (user-initiated). Returns true when `tccutil` succeeded.
    @discardableResult
    public static func resetOwnEntry(kind: Kind, bundleID: String? = Bundle.main.bundleIdentifier) -> Bool {
        guard let bundleID, let args = tccutilArguments(kind: kind, bundleID: bundleID) else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = args
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }
}

/// Example commands shown in onboarding, Settings and the command bar placeholder.
public enum ThingsToTry {
    public struct Example: Equatable, Identifiable, Sendable {
        public let phrase: String
        public let note: String
        public var id: String { phrase }
    }

    public static let examples: [Example] = [
        Example(phrase: "Open YouTube", note: "Instant, handled on your Mac"),
        Example(phrase: "What is this?", note: "Explains what is under your cursor"),
        Example(phrase: "Summarize this page", note: "Reads the screen and answers in a card"),
        Example(phrase: "Type in the chat: running late", note: "Types as you speak"),
        Example(phrase: "Scroll down... more... up", note: "Changes direction as you speak in Live"),
        Example(phrase: "Reply to the last email and say thanks", note: "A multi-step task across apps"),
        Example(phrase: "Undo that", note: "Rewinds Mindsurf's last reversible actions"),
        Example(phrase: "Remember that I use Apple Mail for email", note: "Saved to memory.md on your Mac"),
        Example(phrase: "When I say good morning, open Mail then open Calendar", note: "Creates a voice shortcut")
    ]

    /// How to stop Mindsurf, in one line. Shown wherever examples are shown.
    public static let howToStop = "Press Esc twice or click the stop square. In Live, you can also say \"stop listening\"."

    /// Short typed examples that rotate in the command bar placeholder.
    public static let commandBarPlaceholders: [String] = [
        "Ask Mindsurf anything…",
        "Try: open YouTube",
        "Try: summarize this page",
        "Try: what is this?",
        "Try: reply to the last email and say thanks",
        "Try: when I say good morning, open Mail"
    ]

    public static func placeholder(forIndex index: Int) -> String {
        guard !commandBarPlaceholders.isEmpty else { return "Ask Mindsurf anything…" }
        let count = commandBarPlaceholders.count
        return commandBarPlaceholders[((index % count) + count) % count]
    }
}

/// All microphone starts pass this policy. Enrollment records only its bounded sample.
enum VoiceInputMode: Equatable, Sendable {
    case off, live, pushToTalk, enrollment

    func canOpen(microphone: Bool, locked: Bool, live: Bool, confirming: Bool) -> Bool {
        guard microphone, !locked, !confirming else { return false }
        switch self {
        case .off: return false
        case .live: return live
        case .pushToTalk, .enrollment: return !live
        }
    }

    func acceptsTranscript(live: Bool, held: Bool) -> Bool {
        switch self {
        case .off, .enrollment: false
        case .live: live
        case .pushToTalk: held
        }
    }

    /// With a settled local transcript, credit quiet PCM already captured
    /// before key-up. Keep Apple's finalization grace and uncertain last words.
    static func releaseGraceMs(earlybird: Bool, hasText: Bool, quietSamples: Int64) -> UInt64 {
        if earlybird && hasText && quietSamples >= 2_880 { return 0 }
        return earlybird || hasText ? 140 : 180
    }
}

/// When recognition weights and the model connection are loaded so the first
/// command does not wait. Live is the main voice path, so warmup does not
/// depend on the push-to-talk shortcut being on.
enum SpeechWarmupPolicy {
    static func shouldWarmEarlybirdAtLaunch(sttUsesEarlybird: Bool, weightsOnDisk: Bool) -> Bool {
        sttUsesEarlybird && weightsOnDisk
    }

    /// Opening Live is the last quiet moment before the first request.
    static func shouldPrewarmOnLiveStart() -> Bool { true }
}

/// After a scroll, the next step must see the screen in its new place. A click judged
/// against the pre-scroll picture can miss an answer that already arrived, or treat
/// leftover scroll motion as the click (Benson waits for that look; MindSurf settles pixels).
enum ScrollSettlePolicy {
    static func shouldSettleBeforeNextAction(previousOp: String, hasNextAction: Bool) -> Bool {
        hasNextAction && previousOp == "scroll"
    }
}
