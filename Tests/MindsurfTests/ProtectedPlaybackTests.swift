import Foundation
import Testing
@testable import JarvisCore

extension MindsurfTests {
    @Test func protectedPlaybackIdentifiesPlayersWithoutMatchingUnrelatedApps() {
        #expect(ProtectedPlayer.isApp(bundleID: "com.apple.TV", name: "TV"))
        #expect(ProtectedPlayer.isApp(bundleID: "com.apple.Safari.WebApp.1", name: "Netflix"))
        #expect(ProtectedPlayer.isApp(bundleID: "com.amazon.aiv.AIVApp", name: nil, in: ProtectedPlayer.unforgivingApps))
        #expect(!ProtectedPlayer.isApp(bundleID: "com.apple.TV", name: "TV", in: ProtectedPlayer.unforgivingApps))
        #expect(!ProtectedPlayer.isApp(bundleID: "com.cycling74.Max", name: "Max"))
        #expect(!ProtectedPlayer.isApp(bundleID: nil, name: nil))
    }

    @Test func protectedPlaybackRespectsHostAndPathBoundaries() {
        for address in ["https://Netflix.com", "https://www.netflix.com/watch/81", "https://tv.youtube.com./",
                        "https://www.amazon.co.uk/gp/video/detail/X", "https://espn.com/watch?source=live"] {
            #expect(ProtectedPlayer.isPage(address), "\(address)")
        }
        for address in ["https://notnetflix.com", "https://netflix.com.example.com", "https://netflix.com@example.com",
                        "https://example.com/Netflix.com", "https://amazon.com/gp/videogames", "https://espn.com/watchlist",
                        "https://youtube.com/watch", "file://netflix.com/video", "not a URL"] {
            #expect(!ProtectedPlayer.isPage(address), "\(address)")
        }
    }

    @Test func protectedPlaybackHandlesHiddenAddressesAndFloatingVideo() {
        let ordinary = "https://example.com/"
        #expect(ProtectedPlayback.protectedDocument(nil, wasPlayer: false, floating: false))
        #expect(ProtectedPlayback.protectedDocument("", wasPlayer: true, floating: false))
        #expect(ProtectedPlayback.protectedDocument(ordinary, wasPlayer: true, floating: true))
        #expect(!ProtectedPlayback.protectedDocument(ordinary, wasPlayer: false, floating: true))
        #expect(!ProtectedPlayback.protectedDocument(ordinary, wasPlayer: true, floating: false))
    }

    @Test func protectedPlaybackPausesAcrossEpisodeGapsAndReleasesOnExit() {
        var state = ProtectedPlayback.State()
        let browsing = state.update(playing: nil, stillPresent: true, now: 0)
        #expect(!browsing)
        let started = state.update(playing: 1, stillPresent: true, now: 1)
        #expect(started)
        let resumed = state.update(playing: 1, stillPresent: true, now: 20)
        #expect(resumed)
        let buffering = state.update(playing: nil, stillPresent: true, now: 27)
        #expect(buffering)
        let paused = state.update(playing: nil, stillPresent: true, now: 28)
        #expect(!paused)
        #expect(state.lastPlayer == 1)
        let switched = state.update(playing: 2, stillPresent: true, now: 29)
        #expect(switched)
        #expect(state.lastPlayer == 2)
        let left = state.update(playing: nil, stillPresent: false, now: 30)
        #expect(!left)
        #expect(state.lastPlayer == nil)
    }

    @Test func protectedPlaybackDistinguishesVideoFromTabAudioAndCapture() {
        func plays(_ type: String, _ name: String, owner: pid_t = 10, behalf: pid_t? = nil,
                   browser: Bool = true, safari: Bool = false) -> Bool {
            ProtectedPlayback.saysItPlays(type: type, name: name, owner: owner, onBehalfOf: behalf,
                                          player: 10, isBrowser: browser, isSafari: safari)
        }
        #expect(plays("NoDisplaySleepAssertion", "Video Wake Lock"))
        #expect(plays("PreventUserIdleDisplaySleep", "com.apple.WebCore: HTMLMediaElement playback", owner: 20, safari: true))
        #expect(!plays("PreventUserIdleDisplaySleep", "com.apple.WebCore: HTMLMediaElement playback", owner: 20))
        #expect(plays("PreventUserIdleSystemSleep", "com.apple.audio.context", owner: 20, behalf: 10, browser: false))
        #expect(!plays("PreventUserIdleSystemSleep", "com.apple.audio.context", owner: 20, behalf: 10))
        #expect(!plays("NoDisplaySleepAssertion", "Capturing"))
    }
}
