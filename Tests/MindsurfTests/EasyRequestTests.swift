import Foundation
import Testing
@testable import JarvisCore

@Suite struct EasyRequestTests {
    @Test func everydayWordingsMeanTheKnownCommand() {
        for (text, known) in [("Turn the volume down a little.", "volume down"), ("Can you turn up the volume please?", "volume up"),
                              ("pause this video for me", "pause video"), ("go to the top of the page", "scroll to top"),
                              ("Zoom in a little bit", "zoom in"), ("turn on dark mode", "dark mode on"), ("undo it please", "undo that"),
                              ("reopen the last tab", "reopen tab"), ("new tab please", "new tab"), ("Open Notes for me, please.", "Open Notes"),
                              ("what time is it right now", "what time is it"),
                              ("scroll down a page", "page down"), ("go up a page please", "page up")] {
            #expect(EasyRequest.simplify(text) == known, "\(text)")
        }
        for text in ["type thanks", "Type see you now", "don't turn the volume down", "search for now", "remember to say thank you",
                     "google please please me", "tell me about the volume", "turn the volume down and open Safari", "copy this into Notes",
                     "save this recipe to my notes", "play the next episode of that show"] {
            #expect(EasyRequest.simplify(text) == text, "\(text)")
        }
    }

    @Test func volumeLevels() {
        for (text, level) in [("set the volume to 30", 30), ("Set volume to 45%.", 45), ("turn the volume up to eighty percent", 80), ("volume max", 100),
                              ("volume 0", 0)] {
            #expect(EasyRequest.volume(text) == level, "\(text)")
        }
        for text in ["set the volume to 300", "don't set the volume to 30", "set the volume", "volume up", "set the price to 30", "volume 2 of the series"] {
            #expect(EasyRequest.volume(text) == nil, "\(text)")
        }
    }

    @Test func searchesThatNameAPlace() throws {
        let cases: [(String, EasyRequest.Place, String)] = [
            ("Open App Store and search for productivity.", .app("App Store"), "productivity"),
            ("Okay, open the App Store, then search for Final Cut Pro please", .app("App Store"), "Final Cut Pro"),
            ("search the App Store for timers", .app("App Store"), "timers"),
            ("search for jazz on Spotify", .app("Spotify"), "jazz"),
            ("open YouTube and search for cats in hats", .site("youtube"), "cats in hats"),
            ("look up salt and pepper on Amazon", .site("amazon"), "salt and pepper")
        ]
        for (text, place, query) in cases {
            let found = try #require(EasyRequest.search(text), "\(text)")
            #expect(found.place == place && found.query == query, "\(text)")
        }
        for text in ["open App Store and search for a timer and install it", "open App Store", "search for cats", "don't search for cats on YouTube",
                     "open YouTube and play the first video", "open Notes and search for cats", "search for my orders on Amazon",
                     "open App Store and search for timers then open the first one", "if I search for cats on YouTube", "search for it on Google",
                     "open App Store and Safari"] {
            #expect(EasyRequest.search(text) == nil, "\(text)")
        }
        #expect(JarvisOrchestrator.resolveDirectSearchURL(from: "search youtube for cats in hats")?.host == "www.youtube.com")
    }

    private func controls(_ items: [(String, String)]) -> [Swooplet.Control] {
        Swooplet.controls(items.enumerated().map { index, item in
            AXNodeSnapshot(id: index, role: item.0, title: item.1, value: nil, x: 10, y: 10 + index * 20, w: 60, h: 16, isEnabled: true)
        }, window: CGRect(x: 0, y: 0, width: 900, height: 900))
    }

    @Test func goingToAPlaceNeedsOneExactTabLinkOrButton() {
        let list = controls([("AXLink", "Home"), ("AXRadioButton", "Videos"), ("AXButton", "Privacy & Security"), ("AXCheckBox", "Wi-Fi"),
                             ("AXLink", "Reviews"), ("AXLink", "Reviews"), ("AXButton", "Landing Page"), ("AXTextField", "Title")])
        func hit(_ text: String) -> Int? { EasyRequest.match(EasyRequest.destination(text), in: list)?.id }
        #expect(hit("Go to videos.") == 1)
        #expect(hit("Okay, go to the home page please") == 0)
        #expect(hit("open the Videos tab") == 1)
        #expect(hit("go to the landing page") == 6)
        #expect(hit("show me reviews") == nil)
        #expect(hit("open wi-fi") == nil)
        #expect(hit("go to title") == nil)
        #expect(hit("go to video") == nil)
    }

    @Test func looseWordsNeverReachARiskyControl() {
        for text in ["open delete account", "go to checkout", "select send", "choose buy now", "go to log out", "pick cancel", "open the trash",
                     "go to the next one", "open the first video", "open it", "don't go to videos", "why did you go to videos", "show me how to export",
                     "if I say go to videos", "what is in videos", "videos", "select accept all"] {
            #expect(EasyRequest.destination(text).isEmpty, "\(text)")
        }
    }
}
