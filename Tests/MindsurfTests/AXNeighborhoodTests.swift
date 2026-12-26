import CoreGraphics
import Testing
@testable import JarvisCore

struct AXNeighborhoodTests {
    @Test func unnamedIconInsideUpvoteButtonInheritsIdentityAndVoteSafety() {
        let icon = AXElementSummary(role: "AXImage", frame: CGRect(x: 100, y: 200, width: 14, height: 14))
        let button = AXElementSummary(role: "AXButton", title: "Upvote", frame: CGRect(x: 96, y: 196, width: 28, height: 28))
        let ctx = AXNeighborhood.resolve(chain: [icon, button])
        #expect(ctx.effectiveRole == "AXButton")
        #expect(ctx.effectiveLabel == "Upvote")
        #expect(ctx.effectiveFrame == button.frame)
        #expect(ctx.isVoteControl)
        #expect(!ctx.isSendOrSubmitControl)
    }

    @Test func linkTextAndOwningLinkAgreeAcrossWrapperChain() {
        let text = AXElementSummary(role: "AXStaticText", title: "r/MacOSBeta", frame: CGRect(x: 20, y: 100, width: 120, height: 18))
        let link = AXElementSummary(role: "AXLink", title: "r/MacOSBeta", frame: CGRect(x: 16, y: 96, width: 140, height: 28))
        let ctx = AXNeighborhood.resolve(chain: [text, link])
        #expect(ctx.effectiveRole == "AXLink")
        #expect(ctx.wrapperChainAgrees(with: "AXStaticText", targetLabel: "r/MacOSBeta"))
        #expect(ctx.wrapperChainAgrees(with: "AXLink", targetLabel: "r/MacOSBeta"))
        #expect(!ctx.wrapperChainAgrees(with: "AXLink", targetLabel: "r/IPTV_ZONENEW"))
    }

    @Test func collapseCommentIconIsNotFlaggedAsVote() {
        let svg = AXElementSummary(role: "AXImage", frame: CGRect(x: 180, y: 200, width: 14, height: 14))
        let btn = AXElementSummary(role: "AXButton", description: "Collapse comment", frame: CGRect(x: 175, y: 195, width: 28, height: 28))
        let ctx = AXNeighborhood.resolve(chain: [svg, btn])
        #expect(ctx.effectiveRole == "AXButton")
        #expect(ctx.effectiveLabel == "Collapse comment")
        #expect(!ctx.isVoteControl)
        #expect(!ctx.isSendOrSubmitControl)
    }

    @Test func oversizedContainerIsNeverPromotedAsOwner() {
        let btn = AXElementSummary(role: "AXStaticText", title: "Save", frame: CGRect(x: 10, y: 10, width: 50, height: 24))
        let huge = AXElementSummary(role: "AXButton", title: "Full Page Shell", frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        let ctx = AXNeighborhood.resolve(chain: [btn, huge])
        #expect(ctx.effectiveRole == "AXStaticText")
        #expect(ctx.effectiveLabel == "Save")
    }
}
