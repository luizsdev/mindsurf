import Foundation
import Testing
@testable import JarvisCore

extension MindsurfTests {
    @Test func stalePageIsNeverReused() {
        let stamp = VisiblePageStamp(pid: 5, sequence: 15, privacy: true, excluded: ["private"])
        #expect(stamp.matches(pid: 5, sequence: 15, privacy: true, excluded: ["private"], age: 3))
        #expect(!stamp.matches(pid: 6, sequence: 15, privacy: true, excluded: ["private"], age: 1))
        #expect(!stamp.matches(pid: 5, sequence: 16, privacy: true, excluded: ["private"], age: 1))
        #expect(!stamp.matches(pid: 5, sequence: nil, privacy: true, excluded: ["private"], age: 1))
        #expect(!stamp.matches(pid: 5, sequence: 15, privacy: false, excluded: ["private"], age: 1))
        #expect(!stamp.matches(pid: 5, sequence: 15, privacy: true, excluded: [], age: 1))
        #expect(!stamp.matches(pid: 5, sequence: 15, privacy: true, excluded: ["private"], age: 7))
    }

    @Test func fastNavigationVerifiesUniqueControl() throws {
        let window = CGRect(x: 0, y: 0, width: 600, height: 500)
        func link(_ name: String, id: Int = 1, enabled: Bool = true, role: String = "AXLink") -> AXNodeSnapshot {
            AXNodeSnapshot(id: id, role: role, title: name, value: nil, x: 10, y: 10, w: 48, h: 20, isEnabled: enabled)
        }
        let labels = ["Personal info", "Categories", "Home", "Settings", "Bookmarks", "Profile", "Notifications", "Messages", "Downloads", "Help", "History"]
        let nodes = labels.enumerated().map { link($0.element, id: $0.offset+1) }
        for (speech, name) in [("Go to personal info", "Personal info"), ("I said go to personal info", "Personal info"),
                               ("Go to categories", "Categories"), ("Show my saved sites", "Bookmarks"), ("Take me to my recent browsing history", "History"),
                               ("Pull up the files I downloaded", "Downloads"), ("Show me my alerts", "Notifications"),
                               ("Could you click on the settings button?", "Settings"), ("Go to my saved posts", "Bookmarks"),
                               ("Open my direct messages", "Messages"), ("Go to the main feed", "Home"),
                               ("Take me to the help center", "Help")] {
            let request = try #require(FastNavigation.request(speech))
            #expect(request.match(nodes, window: window)?.title == name)
            #expect(request.match(nodes.reversed(), window: window)?.title == name)
        }
        let nav = try #require(FastNavigation.request("right click the ChatGPT pet"))
        #expect(nav.secondary)
        let item = link("ChatGPT Pet")
        #expect(nav.match([item,item], window: window) == nil)
        #expect(nav.match([link("ChatGPT Pet", enabled: false)], window: window) == nil)
        #expect(nav.match([link("ChatGPT Pet", role: "AXStaticText")], window: window) == nil)
        #expect(nav.match([item], window: .zero) == nil)
        #expect(!FastNavigation.liveMatch(item, title: "Send", role: "AXLink", owner: 2, front: 2))
        #expect(!FastNavigation.liveMatch(item, title: "ChatGPT Pet", role: "AXLink", owner: 3, front: 2))
        for text in ["Don't close the tab", "I didn't ask you to click send", "If I say open Chrome, what happens?",
                     "Click send", "Click the settings button and delete the account", "type open messages",
                     "Click home page ads", "How do I open my profile?", "Press confirm", "open Messages"] {
            #expect(FastNavigation.request(text) == nil, "\(text)")
        }
    }
}
