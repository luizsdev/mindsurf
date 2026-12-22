import Foundation
import Testing
@testable import JarvisCore

struct Build59Tests {
    @Test func oneRefusalDoesNotEndAShortJob() {
        var job = LiveGuard(strict: true)
        let first = job.endRound(signature: "click", failed: true, observing: false, unchanged: 0, elapsed: 9, simple: true)
        #expect(!first)
        let second = job.endRound(signature: "press", failed: true, observing: false, unchanged: 0, elapsed: 12, simple: true)
        #expect(!second)
        let third = job.endRound(signature: "press", failed: true, observing: false, unchanged: 0, elapsed: 13, simple: true)
        #expect(third)
    }

    @Test func typingThatWorkedCountsAsProgress() {
        var job = LiveGuard(strict: true)
        job.result(confirmed: false, visibleChange: false)
        _ = job.endRound(signature: "click", failed: false, observing: false, unchanged: 0, elapsed: 2, simple: true)
        job.stepWorked(typed: true)
        _ = job.endRound(signature: "type", failed: false, observing: false, unchanged: 0, elapsed: 6, simple: true)
        job.result(confirmed: false, visibleChange: false)
        let stop = job.endRound(signature: "click2", failed: false, observing: false, unchanged: 0, elapsed: 9, simple: true)
        #expect(!stop && !job.stopped)
    }

    @Test func anUnprovenSendStaysBlockedUntilANewMessage() {
        let spot = CGPoint(x: 900, y: 700)
        var job = LiveGuard(strict: true)
        job.rememberSend(pid: 7, point: spot)
        job.result(confirmed: true, visibleChange: true)
        job.stepWorked(typed: false)
        var copy = job
        let blocked = copy.blockRepeat(pid: 7, point: spot)
        #expect(blocked)
        job.stepWorked(typed: true)
        let allowed = !job.blockRepeat(pid: 7, point: spot)
        #expect(allowed)
        #expect(LiveGuard.isSend(["paper plane", "Send"]) && LiveGuard.isSend(["Enviar"]))
        #expect(!LiveGuard.isSend(["Sender", nil, "Archive chat"]))
    }

    @Test func lookalikeNamesAreDifferentControls() {
        #expect(TargetResolver.namesAgree("Archive", "Archive chat"))
        #expect(TargetResolver.namesAgree("Archive chat", "Archive chat"))
        #expect(!TargetResolver.namesAgree("Archive", "Archived"))
        #expect(!TargetResolver.namesAgree("Archive chat", "Unarchive chat"))
        #expect(!TargetResolver.namesAgree("Archive", nil))
    }

    @Test func onlyANamedChoiceFollowsARightClickUnseen() {
        #expect(!BrowserResearch.waitsForMenu("right_click", next: "press", live: true))
        #expect(BrowserResearch.waitsForMenu("right_click", next: "click", live: true))
        #expect(!BrowserResearch.waitsForMenu("right_click", next: nil, live: true))
        #expect(!BrowserResearch.waitsForMenu("right_click", next: "click", live: false))
    }

    @Test func missingElementWasNeverPressed() {
        #expect(TargetIntent.unsentAndStale("AX element #12 not found"))
        #expect(!TargetIntent.unsentAndStale("Blocked retry after inconclusive AXPress"))
    }
}
