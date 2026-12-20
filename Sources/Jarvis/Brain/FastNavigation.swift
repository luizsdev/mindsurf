import Foundation

/// A single reversible navigation gesture on a named, visible control.
/// These labels describe destinations only. Do not extend this to Send,
/// Save, toggle, confirmation or account-changing controls.
struct FastNavigation {
    let labels: Set<String>
    let secondary: Bool

    static func request(_ text: String) -> Self? {
        guard text.utf8.count <= 112, !text.contains(where: \.isNewline),
              !text.contains(where: { "/\\:;@".contains($0) }) else { return nil }
        var words = LiveSpeech.request(text)
        if words.hasPrefix("i said go to ") { words.removeFirst("i said ".count) }
        let leads = ["right click on ", "right click ", "right-click on ", "right-click ", "click on ",
                     "click ", "tap on ", "tap ", "press ", "go to ", "take me to ", "bring me to ",
                     "show me ", "show ", "pull up ", "switch to ", "open "]
        guard let lead = leads.first(where: words.hasPrefix) else { return nil }
        let secondary = lead.hasPrefix("right")
        var name = String(words.dropFirst(lead.count))
        if name.hasPrefix("the ") { name.removeFirst(4) }
        if name.hasPrefix("my ") { name.removeFirst(3) }
        if let suffix = [" button", " icon", " link"].first(where: name.hasSuffix) {
            name.removeLast(suffix.count)
        }
        let choices: Set<String>
        switch name {
        case "personal info", "personal information": choices = ["personal info", "personal information"]
        case "categories": choices = ["categories"]
        case "settings", "preferences": choices = ["settings", "preferences"]
        case "home", "home page", "homepage", "main feed", "home feed": choices = ["home"]
        case "explore", "discover": choices = ["explore", "discover"]
        case "bookmarks", "saved sites", "saved posts", "saved bookmarks": choices = ["bookmarks"]
        case "notifications", "alerts": choices = ["notifications", "alerts"]
        case "profile", "profile page": choices = ["profile", "my profile"]
        case "messages", "direct messages", "dms": choices = ["messages", "direct messages"]
        case "downloads", "files i downloaded": choices = ["downloads"]
        case "history", "browsing history", "recent browsing history": choices = ["history", "browsing history"]
        case "help", "help center": choices = ["help", "help center"]
        case "chatgpt pet" where secondary, "codex pet" where secondary: choices = [name]
        default: return nil
        }
        // Do not steal an app or folder launch from the normal desktop route.
        if lead == "open " && ["messages", "settings", "downloads", "home"].contains(name) { return nil }
        return Self(labels: choices, secondary: secondary)
    }

    /// Every label `request` can lead to. Swooplet's Protected mode may not click anything else.
    static let destinations: Set<String> = [
        "personal info", "personal information", "categories", "settings", "preferences", "home", "explore", "discover",
        "bookmarks", "notifications", "alerts", "profile", "my profile", "messages", "direct messages", "downloads",
        "history", "browsing history", "help", "help center", "chatgpt pet", "codex pet"
    ]

    static func label(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    func match(_ nodes: [AXNodeSnapshot], window: CGRect) -> AXNodeSnapshot? {
        var result: AXNodeSnapshot?
        for node in nodes where node.isEnabled != false && node.w > 2 && node.h > 2
            && labels.contains(Self.label(node.title)) && window.contains(node.center) {
            let role = TargetResolver.normalizedRole(node.role)
            guard ["button", "link", "tab", "tabbutton", "toolbarbutton", "menubutton"].contains(role) else { continue }
            // Never select an arbitrary copy of a duplicated label.
            if result != nil { return nil }
            result = node
        }
        return result
    }

    static func liveMatch(_ node: AXNodeSnapshot, title: String, role: String, owner: pid_t, front: pid_t) -> Bool {
        front > 0 && owner == front && !node.title.isEmpty
            && label(node.title) == label(title)
            && TargetResolver.normalizedRole(node.role) == TargetResolver.normalizedRole(role)
    }
}
