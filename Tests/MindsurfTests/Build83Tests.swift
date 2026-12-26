import CoreGraphics
import Testing
@testable import JarvisCore

@Test func theNameOnScreenDecidesBetweenNeighbours() {
    func best(_ wanted: String, _ titles: [String]) -> Int? {
        NamedPlace.best(wanted, titles.map { .init(point: .zero, title: $0) })
    }
    #expect(best("r/MacOSBeta in the sidebar", ["r/IPTV_ZONENEW", "r/macapps", "r/MacOSBeta"]) == 2)
    #expect(best("Voice latency retest session in the sidebar", ["Voice latency", "Voice latency retest"]) == 1)
    // The found place keeps a tie, and a control described by its surroundings is never swapped for them.
    #expect(best("Upvote arrow of the post titled Weekly thread", ["Upvote", "Weekly thread", "Upvote"]) == 0)
    #expect(best("upward arrow of the post titled Weekly thread", ["Vote up", "Weekly thread"]) == nil)
}

@Test func aDifferentNamedPlaceIsRefused() {
    #expect(NamedPlace.isAnother("r/MacOSBeta in the sidebar", "r/IPTV_ZONENEW"))
    #expect(!NamedPlace.isAnother("r/MacOSBeta in the sidebar", "r/macosbeta"))
    #expect(!NamedPlace.isAnother("hamburger menu", "Expand navigation"))
    #expect(!NamedPlace.isAnother("r/MacOSBeta in the sidebar", "Home"))
}

@Test func youMissedReachesTheRunningJob() {
    #expect(OpenMicAddressee.allowsLiveSteering("You missed.", secondsSinceOwnCommand: 8))
    #expect(!OpenMicAddressee.allowsLiveSteering("She's scrolling now.", secondsSinceOwnCommand: 8))
}
