import Foundation
import Testing
@testable import JarvisCore

struct Build48Tests {
    // Build 47: "open the first post" pressed X's compose link titled "Post".
    @Test func openingAPostRejectsTheComposeControl() {
        let said = "Can you actually open the the post, like the first post there"
        #expect(TargetIntent.wantsExistingPost(said))
        #expect(TargetIntent.incompatible(said, label: "Post"))
        #expect(TargetIntent.incompatible(said, label: "Tweet"))
        #expect(TargetIntent.incompatible(said, label: "", destination: "https://x.com/compose/post"))
        #expect(TargetIntent.incompatible(said, label: "", destination: "https://www.reddit.com/r/swift/submit"))
        #expect(!TargetIntent.incompatible(said, label: "", destination: "https://x.com/someone/status/123"))
        #expect(!TargetIntent.incompatible(said, label: "15h"))
    }

    @Test func writingOrSubmittingStillReachesThePostButton() {
        for said in ["click post", "post it", "write a new post", "create a post", "reply to the first post",
                     "send the post", "publicar o post"] {
            #expect(!TargetIntent.wantsExistingPost(said), "\(said)")
            #expect(!TargetIntent.incompatible(said, label: "Post"), "\(said)")
        }
        // The old rule keeps working.
        #expect(TargetIntent.incompatible("open the post", label: "Create Post"))
    }

    @Test func onlyASinglePostPageCountsAsArrival() {
        let posts = ["https://x.com/10xdegendev/status/1870000000000000000",
                     "https://twitter.com/i/web/status/42",
                     "https://www.reddit.com/r/swift/comments/abc123/title/",
                     "https://bsky.app/profile/someone.bsky.social/post/3kxyz",
                     "https://www.threads.net/@someone/post/C1abc",
                     "https://news.ycombinator.com/item?id=1"]
        for raw in posts { #expect(TargetIntent.isPostPage(URL(string: raw)!), "\(raw)") }
        let others = ["https://x.com/compose/post", "https://x.com/home", "https://x.com/explore",
                      "https://x.com/someone", "http://x.com/someone/status/1", "https://example.com/status/1",
                      "https://x.com/someone/status/abc"]
        for raw in others { #expect(!TargetIntent.isPostPage(URL(string: raw)!), "\(raw)") }
    }

    // Build 47: "Do it." after a warning about mismatched codes went to the local model, which pressed Approve.

    // Build 47 stopped "without progress" after the post had opened.
    @Test func noProgressRecheckReportsAChangedPage() {
        let start = "https://x.com/home"
        #expect(NoProgressRecheck.reply(start: start, now: start, wantsPost: true) == nil)
        let post = NoProgressRecheck.reply(start: start, now: "https://x.com/someone/status/12", wantsPost: true)
        #expect(post?.contains("a post is open") == true)
        let moved = NoProgressRecheck.reply(start: start, now: "https://www.x.com/explore", wantsPost: false)
        #expect(moved?.contains("x.com") == true)
        #expect(moved?.contains("explore") == false)
        #expect(NoProgressRecheck.reply(start: start, now: "https://user:pw@x.com/a", wantsPost: false) == nil)
        #expect(NoProgressRecheck.reply(start: start, now: "file:///etc/hosts", wantsPost: false) == nil)
    }

    @Test func feedbackIsClassifiedWithoutStoringWords() {
        #expect(LiveFeedback.classify("That's not a post, that's an input") == .rejected)
        #expect(LiveFeedback.classify("wrong one") == .rejected)
        #expect(LiveFeedback.classify("não é isso") == .rejected)
        #expect(LiveFeedback.classify("Yep, good.") == .accepted)
        #expect(LiveFeedback.classify("perfeito") == .accepted)
        #expect(LiveFeedback.classify("open the first post") == nil)
        #expect(LiveFeedback.classify("good morning, can you check my email") == nil)
    }

    @Test func feedbackLinksToTheLastTurnThatClicked() {
        let clock = StageTimingRecorder()
        clock.beginTurn(source: "live", wordCount: 6)
        clock.mark(.dispatch)
        clock.recordClick()
        let acted = clock.finishTurn()
        clock.beginTurn(source: "live", wordCount: 7)
        clock.noteFeedback(LiveFeedback.rejected.rawValue)
        clock.noteIntent("post")
        clock.mark(.dispatch)
        let judged = clock.finishTurn()
        #expect(judged?.feedback == "rejected")
        #expect(judged?.feedbackFor == acted?.id)
        #expect(judged?.intent == "post")
        // Nothing clicked before: nothing to judge.
        clock.beginTurn(source: "live", wordCount: 2)
        clock.noteFeedback(LiveFeedback.accepted.rawValue)
        clock.mark(.dispatch)
        #expect(clock.finishTurn()?.feedback == nil)
    }
}
