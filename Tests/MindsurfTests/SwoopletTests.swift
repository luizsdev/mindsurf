import Foundation
import Testing
@testable import JarvisCore

private let window = CGRect(x: 0, y: 0, width: 900, height: 900)

private func controls(_ items: [(String, String, String?)]) -> [Swooplet.Control] {
    Swooplet.controls(items.enumerated().map { index, item in
        AXNodeSnapshot(id: 100 + index, role: item.0, title: item.1, value: item.2, x: 10, y: 10 + index * 20, w: 60, h: 16, isEnabled: true)
    }, window: window)
}

extension MindsurfTests {

    @Test func protectedDestinationsMatchFastNavigation() {
        for phrase in ["go to personal info", "go to categories", "go to settings", "go to home", "go to explore", "go to bookmarks", "go to alerts",
                       "go to profile", "go to messages", "go to downloads", "go to history", "go to help", "right click codex pet"] {
            #expect(FastNavigation.request(phrase)?.labels.isSubset(of: FastNavigation.destinations) == true, "\(phrase)")
        }
    }

    /// Opt-in: the real model, with invented controls. Nothing is clicked.
}
