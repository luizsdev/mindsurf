import AppKit
import ApplicationServices

/// A shortcut fires at the front window. A plan, especially one which took
/// several seconds, cannot assume that window is still the user's target.
struct CloseShortcut {
    private let pid: pid_t
    private let window: AXUIElement

    static func isClose(_ keys: [String]) -> Bool {
        let tokens = InputInjector.parseChordTokens(keys).map { $0.lowercased() }
        return tokens.contains("w") && tokens.contains { ["cmd", "command", "meta", "super", "⌘"].contains($0) }
    }

    static func permits(_ command: String, browser: Bool) -> Bool {
        guard !command.contains(where: \.isNewline),
              !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(command) else { return false }
        let request = LiveSpeech.request(command)
        if ["press command w", "hit command w", "press cmd+w", "press command+w", "command w", "cmd+w"].contains(request) {
            return true
        }
        guard request.hasPrefix("close "), !LiveSpeech.hasNegation(request) else { return false }
        let words = request.split(separator: " ")
        // A batch of close shortcuts cannot reliably preserve named tabs.
        guard !words.contains(where: { ["all", "except", "other", "tabs", "windows", "but", "unless", "if"].contains($0) }) else { return false }
        if words.contains("tab") { return browser }
        return words.contains("window") || words.contains("document") || request == "close this" || request == "close it"
    }

    static func focusedWindow(_ pid: pid_t) -> AXUIElement? {
        guard pid > 0, AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.1)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func capture(command: String, browserNames: Set<String>) -> Self? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              permits(command, browser: browserNames.contains((app.localizedName ?? "").lowercased())),
              let window = focusedWindow(app.processIdentifier) else { return nil }
        return Self(pid: app.processIdentifier, window: window)
    }

    static func canSend(keys: [String], originalPID: pid_t, currentPID: pid_t,
                        sameWindow: Bool, steering: Bool) -> Bool {
        let chord = InputInjector.parseChordTokens(keys)
        return !steering && originalPID > 0 && originalPID == currentPID && sameWindow
            && chord.count == 2 && isClose(chord)
    }

    /// Call synchronously at the point of input, after all asynchronous checks.
    @MainActor func send(keys: [String], steering: Bool) -> Bool {
        let state = AppState.shared
        guard !InputInjector.shared.isSecureInputActive(),
              let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == pid,
              !PrivacyAppPolicy.isSystemSecurityOrSelf(bundleID: app.bundleIdentifier ?? ""),
              !(state.enablePrivacyShield && PrivacyAppPolicy.isPrivacyBlocked(
                  appName: app.localizedName ?? "", bundleID: app.bundleIdentifier ?? "",
                  userExcludedApps: state.excludedAppNameSet())),
              let current = Self.focusedWindow(pid),
              Self.canSend(keys: keys, originalPID: pid,
                           currentPID: NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0,
                           sameWindow: CFEqual(current, window), steering: steering) else { return false }
        return InputInjector.shared.pressHotkey(["cmd", "w"])
    }

    static let declined = "No close shortcut sent. Focus or scope is uncertain, or a tab already closed. Check the visible tab strip and use a specific tab control, never repeat Cmd+W."
}

/// A miss is local to an operation, screen and task. Right-clicking a widget
/// after a missed primary click remains a legitimate change of strategy.
struct MissedPointer {
    let op: String
    let point: CGPoint
    let pid: pid_t
    let hash: UInt64

    func repeats(op: String, point: CGPoint, pid: pid_t, hash: UInt64) -> Bool {
        self.pid == pid && self.op == op && hypot(self.point.x - point.x, self.point.y - point.y) <= 18
            && (self.hash == 0 || hash == 0 || (self.hash ^ hash).nonzeroBitCount <= 2)
    }
}

/// A local list of controls can cross a pause, not a frame change. The
/// previous display's content is never attached to a new app or policy.
struct VisiblePageStamp: Equatable, Sendable {
    let pid: pid_t
    let sequence: UInt64
    let privacy: Bool
    let excluded: Set<String>

    func matches(pid: pid_t, sequence: UInt64?, privacy: Bool, excluded: Set<String>, age: TimeInterval) -> Bool {
        pid > 0 && self.pid == pid && self.sequence == sequence && self.privacy == privacy
            && self.excluded == excluded && age >= 0 && age < 7
    }
}


/// Complete requests that end in a word which usually means more is coming. Only for deciding when to stop listening.
enum OtherTabs {
    static func requested(_ text: String) -> Bool {
        guard !text.contains(where: \.isNewline), !LiveSpeech.hasNegation(text) else { return false }
        let words = LiveSpeech.words(text).drop(while: { ["um","uh","hey","okay","ok"].contains($0) })
        let body = LiveSpeech.request(words.joined(separator: " "))
        if ["clean all the tabs just leave me with one", "clean all tabs just leave me with one",
            "close all the tabs just leave me with one", "close all tabs just leave me with one",
            "close all but this tab", "close everything except this tab", "keep only this tab",
            "leave only this tab open", "feche as outras abas", "deixa só essa aba aberta",
            "fechar todas as outras abas"].contains(body) { return true }
        if ["close other tabs", "close the other tabs", "close all other tabs", "close all the other tabs"].contains(body) { return true }
        for prefix in ["close all tabs but ", "close all tabs except ", "close all the tabs except ", "close all the tabs but "]
            where body.hasPrefix(prefix) {
            let kept = String(body.dropFirst(prefix.count))
            return ["this", "this one", "this tab", "the current tab", "the current one", "the active tab",
                    "the one i'm on", "the one i'm currently on", "the one i'm currently sitting at",
                    "the one i'm currently sitting on", "the one i'm looking at"].contains(kept)
        }
        return false
    }

    static func recoverable(local: String, refined: String) -> Bool {
        let words = LiveSpeech.words(local)
        guard words.count >= 8, words.suffix(2).elementsEqual(["say", "not"]),
              words.dropFirst().starts(with: ["all", "tabs", "but", "the", "one"]),
              !words.contains("no"), !words.contains("stop"),
              !LiveSpeech.hasNegation(words.dropLast().joined(separator: " ")),
              LiveSpeech.request(refined).hasPrefix("close all tabs but the one i'm currently sitting "),
              requested(refined) else { return false }
        return true
    }
}
