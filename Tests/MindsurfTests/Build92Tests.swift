import CoreGraphics
import Testing
@testable import JarvisCore

struct Build92Tests {
    @Test func correctionsAfterAFillerWordAreHeard() {
        #expect(OpenMicAddressee.allowsLiveSteering("Like hide hide his answer.", secondsSinceOwnCommand: 60))
        #expect(OpenMicAddressee.allowsLiveSteering("Collapse the first one.", secondsSinceOwnCommand: 60))
        #expect(!OpenMicAddressee.allowsLiveSteering("You want some coffee?", secondsSinceOwnCommand: 60))
        #expect(!OpenMicAddressee.allowsLiveSteering("Like he was really tired.", secondsSinceOwnCommand: 60))
    }

    @Test func switchesAndLinksAreControlsOfTheirOwn() {
        #expect(TargetIntent.presses("AXCheckBox"))
        #expect(TargetIntent.presses("AXLink"))
        #expect(!TargetIntent.presses("AXImage"))
    }

    @Test func collapsingNeverAllowsAVote() {
        #expect(LiveGuard.disallowed("Upvote", command: "Can you uncollapse the answer?"))
        #expect(LiveGuard.disallowed("Downvote", command: "actually collapse it."))
        #expect(!LiveGuard.disallowed("Toggle Comment Thread", command: "actually collapse it."))
    }

    @Test func aLikeThatWasAskedForGoesThrough() {
        for request in ["click the like button on the second post", "press like", "curte esse post", "clica no like desse post"] {
            #expect(!LiveGuard.disallowed("Like", command: request), "\(request)")
        }
        #expect(LiveGuard.disallowed("Follow", command: "click the follow up email"))
        #expect(LiveGuard.disallowed("Like", command: "open the first video"))
        #expect(LiveGuard.disallowed("Follow", command: "curte esse post"))
    }

    @Test func onlyASmallButtonSpeaksForItsIcon() {
        typealias Owner = AccessibilityEngine.Owner
        let small = CGRect(x: 0, y: 0, width: 40, height: 40)
        #expect(Owner(role: "AXCheckBox", title: "Upvote", frame: small).ownName == "Upvote")
        #expect(Owner(role: "AXLink", title: "Like a Rolling Stone", frame: small).ownName == nil)
        #expect(Owner(role: "AXButton", title: "Invoice March", frame: CGRect(x: 0, y: 0, width: 668, height: 60)).ownName == nil)
    }

    @Test func sideTalkStillDoesNotSteer() {
        for text in ["Just call me when you get home", "Man look at the time", "We want to expand the team next year"] {
            #expect(!OpenMicAddressee.allowsLiveSteering(text, secondsSinceOwnCommand: 60), "\(text)")
        }
    }
}
