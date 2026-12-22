import Foundation
import Testing
@testable import JarvisCore

struct Build58Tests {
    @Test func aWorkingClickOutranksOlderReadings() {
        var job = LiveGuard(strict: true)
        #expect(!job.movedLastRound)
        job.result(confirmed: false, visibleChange: true, provable: false)
        _ = job.endRound(signature: "right_click", failed: false, observing: false, unchanged: 1, elapsed: 9, simple: true)
        #expect(job.movedLastRound && !job.stopped)
        job.result(confirmed: false, visibleChange: false, provable: false)
        _ = job.endRound(signature: "click", failed: false, observing: false, unchanged: 1, elapsed: 9, simple: true)
        #expect(!job.movedLastRound)
    }

    @Test func onlyControlsAreOutlined() {
        #expect(PointerStage.outlines(CGRect(x: 0, y: 0, width: 400, height: 72)))
        #expect(!PointerStage.outlines(CGRect(x: 0, y: 0, width: 1400, height: 900)))
        #expect(!PointerStage.outlines(CGRect(x: 0, y: 0, width: 4, height: 4)))
    }
}
