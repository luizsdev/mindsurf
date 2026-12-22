import Foundation

/// The named controls on screen, numbered and labelled for matching.
enum Swooplet {
    struct Control: Sendable {
        let number: Int
        let node: AXNodeSnapshot
        let kind: String
        let label: String
    }

    static func controls(_ nodes: [AXNodeSnapshot], window: CGRect, limit: Int = 60) -> [Control] {
        var result: [Control] = []
        for node in nodes where node.isEnabled != false && node.w > 2 && node.h > 2 && window.contains(node.center) {
            let kind: String
            switch TargetResolver.normalizedRole(node.role) {
            case "button", "toolbarbutton", "link", "radiobutton", "disclosuretriangle", "tabbutton", "tab", "segment": kind = "button"
            case "popupbutton", "menubutton", "menuitem", "menubaritem": kind = "menu"
            case "textfield", "textarea", "searchfield", "combobox": kind = "field"
            case "checkbox", "switch": kind = "checkbox"
            case "slider": kind = "slider"
            default: continue
            }
            var label = clean(node.title)
            guard !label.isEmpty else { continue }
            if kind == "checkbox", let on = isOn(node) { label += on ? " on" : " off" }
            if kind == "slider", let value = node.value { label += " " + clean(value) }
            result.append(Control(number: result.count + 1, node: node, kind: kind, label: label))
            if result.count == limit { break }
        }
        return result
    }

    /// Labels come from web pages, so they must not be able to end a line or imitate the chat format.
    private static func clean(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "<|", with: " ").replacingOccurrences(of: "|>", with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(PrivacyRedactor.redactText(flat).prefix(60))
    }

    private static func isOn(_ node: AXNodeSnapshot) -> Bool? {
        switch node.value?.lowercased() {
        case "1", "true", "on": return true
        case "0", "false", "off": return false
        default: return nil
        }
    }
}
