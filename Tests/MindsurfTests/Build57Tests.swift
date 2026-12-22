import Foundation
import Testing
@testable import JarvisCore

struct Build57Tests {
    @Test func appsWithoutLinksKeepGoingWhenTheScreenReacts() {
        var job = LiveGuard(strict: true)
        for round in 0..<4 {
            job.result(confirmed: false, visibleChange: true, provable: false)
            let stop = job.endRound(signature: "click \(round)", failed: false, observing: false, unchanged: 0, elapsed: 9, simple: true)
            #expect(!stop && !job.stopped)
        }
        // Clicks that change nothing still stop the job.
        job.result(confirmed: false, visibleChange: false, provable: false)
        job.result(confirmed: false, visibleChange: false, provable: false)
        job.result(confirmed: false, visibleChange: false, provable: false)
        #expect(job.stopped)
    }

    @Test func aFinerDescriptionOfTheSameSpotIsNotANewTarget() {
        let page = CGRect(x: 0, y: 80, width: 1400, height: 900), row = CGRect(x: 70, y: 340, width: 400, height: 72)
        #expect(TargetIntent.refines(role: "AXWebArea", rect: page, to: row))
        #expect(!TargetIntent.refines(role: "AXButton", rect: page, to: row))
        #expect(!TargetIntent.refines(role: "AXWebArea", rect: row, to: page))
        #expect(!TargetIntent.refines(role: "AXWebArea", rect: nil, to: row))
    }

    @Test func onlyUnsentStaleTargetsMayBeTriedAgain() {
        for detail in ["Blocked click: role changed", "Blocked hit mismatch", "Blocked title changed", "Blocked click: no live proof"] {
            #expect(TargetIntent.unsentAndStale(detail), "\(detail)")
        }
        for detail in ["Blocked retry after inconclusive AXPress", "Blocked link changed", "Blocked click: owner changed",
                       "Press unconfirmed. No repeated click.", "Blocked Live target mismatch"] {
            #expect(!TargetIntent.unsentAndStale(detail), "\(detail)")
        }
    }
}
