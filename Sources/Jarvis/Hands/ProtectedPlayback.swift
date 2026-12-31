import AppKit
import IOKit.pwr_mgt
import os

/// Services whose video may turn black or stop when macOS starts screen capture.
enum ProtectedPlayer {
    static let unforgivingApps: Set<String> = ["com.amazon.aiv.aivapp", "prime video", "amazon prime video"]
    static let apps = unforgivingApps.union([
        "com.apple.tv", "apple tv", "netflix", "disney+", "hbo max", "hulu", "peacock", "peacock tv",
        "paramount+", "f1 tv", "espn", "dazn", "crunchyroll", "youtube tv", "mubi"
    ])
    private static let hosts: Set<String> = [
        "tv.apple.com", "netflix.com", "disneyplus.com", "primevideo.com", "max.com", "hbomax.com",
        "hulu.com", "peacocktv.com", "paramountplus.com", "f1tv.formula1.com", "dazn.com",
        "crunchyroll.com", "tv.youtube.com", "mubi.com"
    ]
    private static let paths = [
        "amazon.com": "/gp/video", "amazon.co.uk": "/gp/video", "amazon.de": "/gp/video",
        "amazon.co.jp": "/gp/video", "espn.com": "/watch"
    ]

    static func isApp(bundleID: String?, name: String?, in players: Set<String> = apps) -> Bool {
        players.contains(bundleID?.lowercased() ?? "") || players.contains(name?.lowercased() ?? "")
    }

    static func isPage(_ address: String) -> Bool {
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = url.host?.lowercased() else { return false }
        let domain = host.hasSuffix(".") ? String(host.dropLast()) : host
        if hosts.contains(where: { domain == $0 || domain.hasSuffix("." + $0) }) { return true }
        return paths.contains { site, prefix in
            guard domain == site || domain.hasSuffix("." + site) else { return false }
            let path = url.path.lowercased()
            return path == prefix || path.hasPrefix(prefix + "/")
        }
    }
}

/// Serialize probes so simultaneous OCR, screenshot and stream starts share one decision. Only the
/// process ID and timestamps survive a probe; never retain or log an address or assertion name.
actor ProtectedPlayback {
    static let shared = ProtectedPlayback()
    static let didChange = Notification.Name("app.mindsurf.mac.protectedPlaybackChanged")
    private nonisolated let blocking = OSAllocatedUnfairLock(initialState: false)
    nonisolated var isOn: Bool { blocking.withLock { $0 } }
    private var state = State()
    private var checkedAt = -Double.infinity
    private init() {}

    struct State {
        private(set) var lastPlayer: pid_t?
        private var quietUntil = 0.0

        /// Stay quiet across a brief pause, buffering or an episode change, but not after leaving the player.
        mutating func update(playing: pid_t?, stillPresent: Bool, now: Double) -> Bool {
            if let playing {
                lastPlayer = playing
                quietUntil = now + 8
            } else if !stillPresent {
                lastPlayer = nil
                quietUntil = 0
            }
            return now < quietUntil
        }
    }

    func blocksCapture(refresh: Bool = false) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if !refresh, now - checkedAt < 0.4 { return isOn }
        let result = Self.probe(previous: state.lastPlayer, held: isOn)
        checkedAt = ProcessInfo.processInfo.systemUptime
        let blocked = state.update(playing: result.playing, stillPresent: result.stillPresent, now: checkedAt)
        if blocked != isOn {
            blocking.withLock { $0 = blocked }
            if blocked { ScreenVisionEngine.shared.stopLiveBuffer() }
            NotificationCenter.default.post(name: Self.didChange, object: nil)
        }
        return blocked
    }

    private static func probe(previous: pid_t?, held: Bool) -> (playing: pid_t?, stillPresent: Bool) {
        let front = NSWorkspace.shared.frontmostApplication
        let frontPID = front?.processIdentifier
        let running = NSWorkspace.shared.runningApplications
        let native = running.filter { ProtectedPlayer.isApp(bundleID: $0.bundleIdentifier, name: $0.localizedName) }
        // Prime Video may need to be restarted even after capture ends. Don't wait for its wake lock.
        if let front, ProtectedPlayer.isApp(bundleID: front.bundleIdentifier, name: front.localizedName, in: ProtectedPlayer.unforgivingApps) {
            return (frontPID, true)
        }
        let earlier = previous.flatMap { NSRunningApplication(processIdentifier: $0) }
        let browser = front.flatMap { isBrowser($0) ? $0 : nil }
        guard !native.isEmpty || browser != nil || earlier != nil else { return (nil, false) }

        var byProcess: Unmanaged<CFDictionary>?
        let status = IOPMCopyAssertionsByProcess(&byProcess)
        let processes = byProcess?.takeRetainedValue() as? [NSNumber: [[String: Any]]]
        func plays(_ app: NSRunningApplication, browser: Bool) -> Bool {
            // A failed probe is not evidence that a known player has stopped.
            guard status == kIOReturnSuccess, let processes else { return true }
            let safari = app.bundleIdentifier?.lowercased().hasPrefix("com.apple.safari") == true
            return processes.contains { owner, assertions in
                assertions.contains {
                    saysItPlays(type: $0[kIOPMAssertionTypeKey] as? String ?? "", name: $0[kIOPMAssertionNameKey] as? String ?? "",
                                owner: owner.int32Value, onBehalfOf: ($0["AssertionOnBehalfOfPID"] as? NSNumber)?.int32Value,
                                player: app.processIdentifier, isBrowser: browser, isSafari: safari)
                }
            }
        }
        if let app = native.first(where: { plays($0, browser: false) }) { return (app.processIdentifier, true) }
        // A previous player may be minimized, on another Space, or playing picture-in-picture.
        // Don't inspect any background browser's document.
        if let earlier, previous != frontPID, isBrowser(earlier), plays(earlier, browser: true) { return (previous, true) }
        if let browser {
            let pid = browser.processIdentifier
            let playing = plays(browser, browser: true)
            if playing || (held && previous == pid) {
                let ax = AccessibilityEngine.shared
                let address = ax.isTrusted(prompt: false) ? ax.currentDocument(pid) : nil
                // Fullscreen players can hide their address. Fail closed while video is playing.
                if protectedDocument(address, wasPlayer: previous == pid, floating: hasFloatingWindow(pid)) {
                    return (playing ? pid : nil, earlier != nil)
                }
                if previous == pid { return (nil, false) }
            }
        }
        return (nil, earlier != nil)
    }

    /// An obscured address is not permission to capture an active video. A known floating
    /// player may still be playing even when the main window has switched to another tab.
    static func protectedDocument(_ address: String?, wasPlayer: Bool, floating: @autoclosure () -> Bool) -> Bool {
        guard let address, !address.isEmpty else { return true }
        return ProtectedPlayer.isPage(address) || (wasPlayer && floating())
    }

    private static func isBrowser(_ app: NSRunningApplication) -> Bool {
        SystemToolsEngine.canonicalSupportedBrowserName(appName: app.localizedName, bundleID: app.bundleIdentifier) != nil
    }

    private static func hasFloatingWindow(_ pid: pid_t) -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains {
            $0[kCGWindowOwnerName as String] as? String == "PIPAgent" ||
                $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.floatingWindow))
        }
    }

    static func saysItPlays(type: String, name: String, owner: pid_t, onBehalfOf: pid_t?, player: pid_t, isBrowser: Bool, isSafari: Bool) -> Bool {
        // Browser audio alone could be from any tab. Chrome's own capture assertion isn't playback either.
        if onBehalfOf == player { return !isBrowser }
        guard type == "PreventUserIdleDisplaySleep" || type == "NoDisplaySleepAssertion", name != "Capturing" else { return false }
        if owner == player { return true }
        guard isSafari else { return false }
        let lower = name.lowercased()
        return lower.contains("webkit") || lower.contains("webcore")
    }

    static let noteForModel = """
    Screen capture is paused for protected video. Do not request screenshots, zoom, use old images or guess coordinates. \
    Use listed accessibility controls by ID or name, keyboard shortcuts and menus. If playback was requested and the \
    controls indicate it has started, finish with no more actions; do not toggle playback to verify it. Leave sign-in, \
    subscription and purchase prompts to the user.
    """
}
