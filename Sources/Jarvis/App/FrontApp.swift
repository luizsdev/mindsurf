import AppKit

/// Typing to Mindsurf brings it to the front. macOS does not always honour the request to give the front back,
/// and then every step would be aimed at Mindsurf itself and refused.
@MainActor
final class FrontApp {
    static let shared = FrontApp()
    private var last: NSRunningApplication?

    func note(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != getpid(), app.activationPolicy == .regular else { return }
        last = app
    }

    /// Whether the front may be handed back. Never while the person is typing to Mindsurf, answering a
    /// confirmation, or using its settings.
    nonisolated static func mayReturn(selfInFront: Bool, typing: Bool, confirming: Bool, usingOwnWindow: Bool) -> Bool {
        selfInFront && !typing && !confirming && !usingOwnWindow
    }

    func giveBack() async {
        guard mayReturnNow else { return }
        // Nobody else was in front since launch: hiding lets macOS choose.
        let app = last.flatMap { $0.isTerminated ? nil : $0 }
        if let app {
            NSApp.yieldActivation(to: app)
            _ = app.activate(options: [])
            if await left(within: 0.2) { return }
        }
        guard mayReturnNow else { return }
        // Hiding always gives the front away. The pill and marks come back without taking it again.
        NSApp.hide(nil)
        let gone = await left(within: 0.3)
        NSApp.unhideWithoutActivation()
        if gone, let app, NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier { _ = app.activate(options: []) }
        AppState.shared.appendLog(gone ? "Gave the front back by hiding" : "Could not give the front back")
    }

    private var mayReturnNow: Bool {
        let key = NSApp.keyWindow
        return Self.mayReturn(selfInFront: Self.selfInFront, typing: NotchCommandBarController.shared.isVisible,
                              confirming: AppState.shared.pendingConfirmation != nil,
                              usingOwnWindow: key?.isVisible == true && key?.styleMask.contains(.titled) == true)
    }

    private static var selfInFront: Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() }

    private func left(within seconds: TimeInterval) async -> Bool {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        while Self.selfInFront {
            guard ProcessInfo.processInfo.systemUptime < end, !Task.isCancelled else { return false }
            try? await Task.sleep(for: .milliseconds(15))
        }
        return true
    }
}
