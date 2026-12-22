import AppKit
import ApplicationServices
import os

/// The tabs of the browser window in front, read and closed the way a person does it: look at the strip, click the X.
/// Numbers stick to a tab for as long as it exists, so an older list can never point at a different tab.
final class BrowserTabs: @unchecked Sendable {
    static let shared = BrowserTabs()

    struct Tab: Sendable, Equatable {
        let number: Int
        let title: String
        let selected: Bool
    }

    private struct Known { let element: AXUIElement; let pid: pid_t; let number: Int; var title: String }
    private let lock = OSAllocatedUnfairLock<(known: [Known], next: Int)>(uncheckedState: ([], 1))
    private init() {}

    func titles(_ numbers: [Int]) -> [String] {
        lock.withLockUnchecked { state in numbers.compactMap { n in state.known.first { $0.number == n }?.title } }
    }

    /// Reads the strip and remembers which element each number stands for.
    func read(pid: pid_t, limit: Int = 60) -> [Tab] {
        guard let window = CloseShortcut.focusedWindow(pid) else { return [] }
        let found = strip(in: window).prefix(limit).map { ($0, title($0), selected($0)) }
        guard !found.isEmpty else { return [] }
        return lock.withLockUnchecked { state in
            var tabs: [Tab] = []
            for (element, title, selected) in found {
                if let i = state.known.firstIndex(where: { $0.pid == pid && CFEqual($0.element, element) }) {
                    state.known[i].title = title
                    tabs.append(Tab(number: state.known[i].number, title: title, selected: selected))
                } else {
                    state.known.append(Known(element: element, pid: pid, number: state.next, title: title))
                    tabs.append(Tab(number: state.next, title: title, selected: selected))
                    state.next += 1
                }
            }
            if state.known.count > 300 { state.known.removeFirst(state.known.count - 300) }
            return tabs
        }
    }

    enum Closing { case closed, gone, notConfirmed }

    /// Clicks the tab's own X. Browsers hide the X on narrow or unselected tabs, so then the tab is selected first.
    /// `pointAt` shows the pointer where the click lands.
    func close(_ number: Int, pid: pid_t, allowed: () -> Bool, pointAt: (CGPoint) -> Void) -> Closing {
        guard let known = lock.withLockUnchecked({ $0.known.first { $0.number == number && $0.pid == pid } }),
              let window = CloseShortcut.focusedWindow(pid),
              strip(in: window).contains(where: { CFEqual($0, known.element) }) else { return .gone }
        let tab = known.element
        var x = closeButton(of: tab)
        if x == nil {
            guard allowed() else { return .notConfirmed }
            if let center = frame(tab).map({ CGPoint(x: $0.midX, y: $0.midY) }) { pointAt(center) }
            AXUIElementPerformAction(tab, kAXPressAction as CFString)
            for _ in 0..<10 where !selected(tab) { usleep(30_000) }
            x = closeButton(of: tab)
        }
        guard allowed() else { return .notConfirmed }
        if let x {
            if let center = frame(x).map({ CGPoint(x: $0.midX, y: $0.midY) }) { pointAt(center) }
            guard AXUIElementPerformAction(x, kAXPressAction as CFString) == .success else { return .notConfirmed }
        } else {
            // This browser does not publish its X. The tab is selected and in front, so its shortcut means the same.
            guard selected(tab), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  let now = CloseShortcut.focusedWindow(pid), CFEqual(now, window),
                  !InputInjector.shared.isSecureInputActive() else { return .notConfirmed }
            InputInjector.shared.pressHotkey(["cmd", "w"])
        }
        for _ in 0..<16 {
            usleep(50_000)
            guard let now = CloseShortcut.focusedWindow(pid), CFEqual(now, window) else { return .closed }
            if !strip(in: window).contains(where: { CFEqual($0, tab) }) { return .closed }
        }
        return .notConfirmed
    }

    // Browser chrome only. A web page can contain anything that looks like a tab.
    private func strip(in window: AXUIElement) -> [AXUIElement] {
        var queue = [window], index = 0
        while index < queue.count, index < 160 {
            let element = queue[index]
            index += 1
            guard let role = value(element, kAXRoleAttribute) as? String,
                  ["AXWindow", "AXToolbar", "AXGroup", "AXSplitGroup", "AXTabGroup", "AXScrollArea"].contains(role) else { continue }
            let children = value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
            if role == "AXTabGroup" {
                let tabs = (value(element, "AXTabs") as? [AXUIElement]).flatMap { $0.isEmpty ? nil : $0 } ?? children
                let real = tabs.filter { value($0, kAXRoleAttribute) as? String == "AXRadioButton" }
                if !real.isEmpty { return real }
            }
            queue += children
        }
        return []
    }

    private func closeButton(of tab: AXUIElement) -> AXUIElement? {
        let buttons = (value(tab, kAXChildrenAttribute) as? [AXUIElement] ?? [])
            .filter { value($0, kAXRoleAttribute) as? String == "AXButton" }
        if let exact = buttons.first(where: { value($0, kAXSubroleAttribute) as? String == "AXCloseButton" }) { return exact }
        // A tab playing sound also has a mute button, so more than one is only certain by its position: X comes last.
        return buttons.count <= 1 ? buttons.first : buttons.max { (frame($0)?.midX ?? 0) < (frame($1)?.midX ?? 0) }
    }

    private func title(_ tab: AXUIElement) -> String {
        for name in [kAXTitleAttribute, kAXDescriptionAttribute] {
            if let text = value(tab, name) as? String, !text.isEmpty {
                return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }
        }
        return "untitled"
    }

    private func selected(_ tab: AXUIElement) -> Bool {
        (value(tab, kAXValueAttribute) as? NSNumber)?.boolValue ?? (value(tab, kAXSelectedAttribute) as? NSNumber)?.boolValue ?? false
    }

    private func frame(_ element: AXUIElement) -> CGRect? {
        guard let p = value(element, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = value(element, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: point, size: size)
    }

    private func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        AXUIElementSetMessagingTimeout(element, 0.15)
        var out: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &out) == .success ? out : nil
    }
}
