import Foundation
import Testing
@testable import JarvisCore

struct Build50Tests {
    @Test func originalSearchTerms() throws {
        #expect(LiveBrowserRequest.xSearch("Can you search for Claude Code on Twitter?")?.absoluteString == "https://x.com/search?q=Claude%20Code")
        #expect(LiveBrowserRequest.xSearch("Pesquise por C++ no X")?.absoluteString == "https://x.com/search?q=C%2B%2B")
        #expect(LiveBrowserRequest.xSearch("Search for Claude Code") == nil)
        #expect(LiveBrowserRequest.xSearch("Search for news then click on X") == nil)
        let url = try #require(LiveBrowserRequest.xSearch("Can you s search f in like can you open Twitter and then search for the newest open source open source alternatives to OpenAI Skydive feature"))
        let items = URLComponents(url:url, resolvingAgainstBaseURL:false)?.queryItems
        #expect(items?.first?.value == "the newest open source open source alternatives to OpenAI Skydive feature")
        #expect(items?.last?.value == "live")
        #expect(LiveBrowserRequest.xSearch("Don't open Twitter and search for Skydive") == nil)
        #expect(LiveBrowserRequest.xSearch("search X for C++ & Swift")?.absoluteString.contains("C%2B%2B%20%26%20Swift") == true)
    }

    @Test func cosmeticChangesDoNotResetLiveBudget() {
        var guardrail = LiveGuard(strict:true)
        guardrail.result(confirmed:false, visibleChange:true)
        guardrail.result(confirmed:false, visibleChange:true)
        #expect(!guardrail.stopped)
        guardrail.result(confirmed:false, visibleChange:true)
        #expect(guardrail.stopped)
    }

    @Test func sameSpotDifferentLabel() {
        var guardrail = LiveGuard(strict:true)
        guardrail.remember(pid:42,point:CGPoint(x:1181,y:859))
        let other = guardrail.blockRepeat(pid:43,point:CGPoint(x:1181,y:859))
        #expect(!other)
        let same = guardrail.blockRepeat(pid:42,point:CGPoint(x:1182,y:860))
        #expect(same)
        #expect(guardrail.stopped)
    }

    @Test func steeringAndEmergencyStopAreSeparate() {
        let recorder = StageTimingRecorder(now:{ 100 })
        recorder.beginTurn(source:"live", wordCount:5)
        recorder.mark(.dispatch)
        recorder.beginSteering(wordCount:7,speechEnd:99,commit:99.5)
        recorder.recordClick()
        recorder.endInterrupted(.cancelled)
        #expect(recorder.recent().count == 2)
        #expect(recorder.recent().first?.attempts?.last?.outcome == "redirected")
        #expect(recorder.latest?.firstClickMs == 1000)
        #expect(recorder.latest?.attempts?.last?.outcome == "cancelled")
    }
}
