import AppKit

/// "Just click Move to Trash": one click on a control the person named in full.
/// Only an exact, unique label counts. Anything looser goes to the main model, which can see the screen.
enum NamedClick {
    /// Letters and digits only, so "log in" matches "Login" and "Export…" matches "export".
    static func key(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func label(_ command: String) -> String? {
        guard command.utf8.count <= 112, !command.contains(where: \.isNewline), !LiveSpeech.hasNegation(command),
              !LiveSpeech.intent(command).wantsAnswer,
              !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(command) else { return nil }
        var words = LiveSpeech.request(command).split(separator: " ").map(String.init)[...]
        while let first = words.first, ["just", "now", "so", "yes", "yeah", "yep", "okay", "ok", "please"].contains(first) {
            words = words.dropFirst()
        }
        if words.starts(with: ["go", "ahead", "and"]) { words = words.dropFirst(3) }
        if words.first == "just" { words = words.dropFirst() }
        guard let verb = words.first, ["click", "tap", "press", "hit"].contains(verb) else { return nil }
        words = words.dropFirst()
        if words.first == "on" { words = words.dropFirst() }
        if words.first == "the" { words = words.dropFirst() }
        if let last = words.last, words.count > 1, ["now", "please"].contains(last) { words = words.dropLast() }
        if let last = words.last, words.count > 1, ["button", "link", "icon"].contains(last) { words = words.dropLast() }
        let name = words.joined(separator: " ")
        guard (1...6).contains(words.count), !["this", "that", "it", "here", "there"].contains(name), !key(name).isEmpty else { return nil }
        // "Press enter" is a key.
        if ["press", "hit"].contains(verb), InputInjector.keyCode(for: name) != nil { return nil }
        return name
    }

    static func match(_ name: String, in controls: [Swooplet.Control]) -> AXNodeSnapshot? {
        let hits = controls.filter { key($0.node.title) == key(name) }
        return hits.count == 1 ? hits[0].node : nil
    }

    /// Buttons of macOS security alerts. Mindsurf never controls those alerts, so it should say so at once
    /// instead of looking for another way to do the same thing.
    private static let alertButtons: Set<String> = [
        "movetotrash", "movetobin", "ejectdiskimage", "open", "openanyway", "cancel", "done", "ok", "allow", "deny", "showinfinder"
    ]

    static func hasAlertLabel(_ name: String) -> Bool { alertButtons.contains(key(name)) }

    @MainActor static func isSecurityAlertButton(_ name: String) -> Bool {
        guard hasAlertLabel(name),
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        return windows.contains { window in
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  (bounds["Width"] as? Double ?? 0) > 150, (bounds["Height"] as? Double ?? 0) > 80,
                  let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier?.lowercased() else { return false }
            return bundle == "com.apple.coreservicesuiagent" || bundle == "com.apple.securityagent"
        }
    }
}
