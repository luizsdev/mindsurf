import Foundation
import Testing
@testable import JarvisCore

struct LiveGuardTests {
    @Test func threeMissesStopEvenWhenLabelChanges() {
        var budget = LiveGuard()
        budget.attempt(pid: 1,point:CGPoint(x:376,y:200),label:"Close Ars Technica tab",failed:true)
        #expect(!budget.stopped)
        budget.attempt(pid: 1,point:CGPoint(x:380,y:204),label:"",failed:true)
        #expect(!budget.stopped)
        budget.attempt(pid: 1,point:CGPoint(x:380,y:204),label:"",failed:true)
        #expect(budget.stopped)
    }

    @Test func changesResetFailures() {
        var budget = LiveGuard()
        for _ in 0..<6 {
            budget.attempt(pid:1,point:nil,label:"Next",failed:true)
            budget.attempt(pid:1,point:nil,label:"Next",failed:false)
            budget.result(confirmed:true,visibleChange:true)
            let stop = budget.endRound(signature:"next", failed:false, observing:false, unchanged:0, elapsed:10, simple:false)
            #expect(!stop)
        }
    }

    @Test func noProgressAcrossDifferentPlans() {
        var budget = LiveGuard()
        budget.result(confirmed:false,visibleChange:false)
        let first = budget.endRound(signature:"click",failed:false,observing:false,unchanged:0,elapsed:1,simple:true)
        #expect(!first)
        budget.result(confirmed:false,visibleChange:false)
        let second = budget.endRound(signature:"ax_press",failed:false,observing:false,unchanged:0,elapsed:2,simple:true)
        #expect(!second)
        budget.result(confirmed:false,visibleChange:false)
        let third = budget.endRound(signature:"press",failed:false,observing:false,unchanged:0,elapsed:3,simple:true)
        #expect(third)
    }

    @Test func stopOnRepeatedInspection() {
        var budget = LiveGuard()
        let first = budget.endRound(signature:"look",failed:false,observing:true,unchanged:0,elapsed:1,simple:false)
        let next = budget.endRound(signature:"look",failed:false,observing:true,unchanged:0,elapsed:3,simple:false)
        let last = budget.endRound(signature:"look",failed:false,observing:true,unchanged:0,elapsed:4,simple:false)
        #expect(!first && !next && last)
    }

    @Test func stopBeforeFourthSendWithinOneBatch() {
        var budget = LiveGuard()
        budget.result(confirmed:false,visibleChange:false)
        budget.result(confirmed:false,visibleChange:false)
        #expect(!budget.stopped)
        budget.result(confirmed:false,visibleChange:false)
        #expect(budget.stopped)
    }

    @Test func progressingBatchKeepsRunning() {
        var budget = LiveGuard()
        for _ in 0..<5 {
            budget.result(confirmed:false,visibleChange:false)
            budget.result(confirmed:false,visibleChange:true)
        }
        #expect(!budget.stopped)
    }

    @Test func spokenTabsStayLocal() {
        #expect(OtherTabs.requested("Um can you clean all the tabs? Just leave me with one."))
        #expect(OtherTabs.requested("Keep only this tab"))
        #expect(OtherTabs.requested("Feche as outras abas"))
        for text in ["Yeah, that works.","don't close the other tabs", "keep only this tab and quit",
                     "close all the times but wire one", "close all the tabs except reddit"] {
            #expect(!OtherTabs.requested(text))
        }
    }

    @Test func profileIsNotFollow() {
        for label in ["Follow","Follow @example","Following","Unfollow","Subscribe","Repost","Like","Seguir"] {
            #expect(LiveGuard.disallowed(label,command:"Open his profile"))
        }
        #expect(LiveGuard.disallowed("Follow",command:"I don't want to follow him"))
        #expect(LiveGuard.disallowed("Follow",command:"Follow this link"))
        #expect(LiveGuard.disallowed("Follow",command:"Unfollow him"))
        #expect(!LiveGuard.disallowed("Unfollow",command:"Unfollow him"))
        #expect(!LiveGuard.disallowed("Follow",command:"Click Follow"))
        #expect(!LiveGuard.disallowed("Learn more",command:"Click Learn more"))
    }

    @Test func repairRespectsContext() {
        let answer = LiveGuard.correction("Shocking, I said.",previous:"And you think sharking there",age:20)
        #expect(answer?.contains("shocking") == true)
        #expect(LiveGuard.correction("Yes, I said",previous:"close all tabs",age:1) == nil)
        #expect(LiveGuard.correction("Shocking I said",previous:"Anything sharking?",age:45) == nil)
    }

    @Test func faceCoordinatesAndIntent() {
        #expect(FaceCircles.requested("Can you draw a red circle around all faces on the screen right now?"))
        #expect(FaceCircles.requested("Circle all the faces"))
        #expect(!FaceCircles.requested("Do not circle all the faces"))
        #expect(!FaceCircles.requested("Circle all the faces and send it"))
        let r = FaceCircles.rect(CGRect(x:0.25,y:0.25,width:0.5,height:0.25),
                                 in:CGRect(x:-1200,y:40,width:1200,height:800))
        #expect(r == CGRect(x:-900,y:440,width:600,height:200))
    }

    @Test func completeTrustedLinkUsesShorterPause() {
        let context = VoiceEndpointPolicy.Context(usingEarlybird:true,isLiveSession:true)
        let text = "Click Registries"
        #expect(VoiceEndpointPolicy.stableLiveTarget(text,refined:text,context:context) <= 210)
        #expect(VoiceEndpointPolicy.livePauseCap(text,refined:"Click registers",probability:1) == nil)
        #expect(VoiceEndpointPolicy.livePauseCap(text,refined:nil,probability:1) == nil)
        #expect(VoiceEndpointPolicy.livePauseCap(text,refined:text,probability:0.1) == nil)
        #expect(VoiceEndpointPolicy.livePauseCap("Open this first post",refined:"Open this first post",probability:1) == nil)
    }

    @Test func numericAttemptHistory() throws {
        let timer = StageTimingRecorder()
        timer.beginTurn(source:"live",wordCount:4)
        timer.mark(.dispatch)
        timer.outcome(.rejected)
        timer.recordClick()
        timer.outcome(.visualChange)
        timer.outcome(.unconfirmed)
        let turn = try #require(timer.finishTurn())
        #expect(turn.clickCount == 1)
        #expect(turn.verifiedMs == nil)
        #expect(turn.attempts?.map(\.outcome) == ["rejected","sent","visualChange","unconfirmed"])
        let decoded = try JSONDecoder().decode(VoiceTurnTiming.self, from:JSONEncoder().encode(turn))
        #expect(decoded.attempts == turn.attempts)
    }
}
