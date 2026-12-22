import Foundation
import Testing
@testable import JarvisCore

struct Build53Tests {
    private func node(_ id: Int, _ title: String, _ role: String = "AXButton") -> AXNodeSnapshot {
        AXNodeSnapshot(id:id,role:role,title:title,value:nil,x:32,y:id*36,w:112,h:31,isEnabled:true)
    }

    private var controls: [Swooplet.Control] {
        Swooplet.controls([node(1,"Settings"),node(2,"View offer","AXLink"),node(3,"Show more"),
                           node(4,"Show more","AXLink"),node(5,"Send"),node(6,"Unmute"),node(7,"Messages"),
                           node(8,"Home"),node(9,"Post")], window:CGRect(x:0,y:0,width:900,height:900))
    }

    @Test func alternativeIsExplicitAndLiveOnly() {
        #expect(CodexPlanner.forLive(false,useTerra:true) === CodexPlanner.shared)
        #expect(CodexPlanner.forLive(true,useTerra:false) === CodexPlanner.shared)
        #expect(CodexPlanner.forLive(true,useTerra:true) === CodexPlanner.terra)
        #expect(CodexPlanner.shared !== CodexPlanner.terra)
    }

    @Test func anOldWorkerNeverRegainsPermission() throws {
        var live = LiveGuard(strict:true,command:"Click Settings")
        let original = try #require(live.permit)
        #expect(original.current)
        live.steer("Click Home")
        let replacement = try #require(live.permit)
        #expect(!original.current)
        #expect(replacement.current)
        live.stop()
        #expect(!replacement.current)
        live.renewPermit()
        #expect(!original.current)
        #expect(!replacement.current)
        #expect(LiveGuard().permit == nil)
    }

    @Test func replayMustChangeToPauseInTheSamePlayer() {
        #expect(PlayerControl.verifiedButton(.restart,before:.replay,after:.pause))
        #expect(!PlayerControl.verifiedButton(.restart,before:.play,after:.pause))
        #expect(!PlayerControl.verifiedButton(.restart,before:.replay,after:.replay))
        #expect(!PlayerControl.verifiedButton(.unmute,before:.unmute,after:.pause))
        #expect(PlayerControl.verifiedButton(.unmute,before:.unmute,after:.mute))
        #expect(!PlayerControl.verifiedButton(.unmute,before:.mute,after:.mute))
        #expect(PlayerControl.identify(role:"AXButton", title:"Sem áudio") == nil)
    }

    @Test func localDestinationsCanSkipInferenceOnlyWhenUnique() {
        let cases: [(String,Int)] = [("Click the Settings button",1),("Show me my preferences",1),
            ("Go back to the main feed",8),("Abre as minhas mensagens",7),("Open my direct messages",7)]
        for (command,id) in cases {
            #expect(LivePointerIntent.resolve(command).unique(in:controls)?.id == id, "\(command)")
        }
        for command in ["Click the Download button","Click Show more","Do it","Open the first post",
                        "Right click Home","Não clique em Settings","What is this?","Click Home and press Send"] {
            #expect(LivePointerIntent.resolve(command).unique(in:controls) == nil, "\(command)")
        }
    }

    @Test func timingUsesDispatchInsteadOfTheEndOfAnAXCall() throws {
        let clock = StageTimingRecorder(now:{ 100 })
        clock.beginTurn(source:"live",wordCount:3,silenceMsAlreadyElapsed:500)
        clock.mark(.dispatch)
        clock.recordClick(at:99.7)
        #expect(clock.latest?.firstClickMs == nil)
        clock.recordClick(at:100)
        clock.mark(.firstAction)
        clock.outcome(.unconfirmed)
        let turn = try #require(clock.finishTurn())
        #expect(turn.firstClickMs == 500)
        #expect(turn.firstActionMs == 500)
        #expect(turn.verifiedMs == nil)
        #expect(turn.clickCount == 1)
        #expect(turn.attempts?.map(\.outcome) == ["sent","unconfirmed"])
    }

    @Test func independentHitTestForAllPlannerPaths() {
        let candidates = controls.map(\.node)
        for command in ["Click on Settings", "Clica em Settings", "Clique no botão Settings", "Go to Settings"] {
            let target = LivePointerIntent.resolve(command)
            #expect(target.isSingle, "\(command)")
            #expect(target.agrees(title:"Settings",role:"AXButton",pid:30,front:30,nodes:candidates))
            #expect(!target.agrees(title:"Settings",role:"AXLink",pid:30,front:30,nodes:candidates))
            #expect(!target.agrees(title:"Settings",role:"AXGroup",pid:30,front:30,nodes:[]))
            #expect(!target.agrees(title:"Settings",role:"AXButton",pid:30,front:31,nodes:candidates))
            #expect(!target.agrees(title:"View offer",role:"AXLink",pid:30,front:30,nodes:candidates))
            #expect(!target.agrees(title:"",role:"AXButton",pid:30,front:30,nodes:[]))
            #expect(!target.allows(op:"double_click",alreadySent:false))
            #expect(!target.allows(op:"right_click",alreadySent:false))
            #expect(!target.allows(op:"ax_menu",alreadySent:false))
            for op in ["press","ax_press","click","ocr_click"] {
                #expect(target.allows(op:op,alreadySent:false))
                #expect(!target.allows(op:op,alreadySent:true))
            }
        }
        let secondary = LivePointerIntent.resolve("Right click Settings")
        #expect(secondary.allows(op:"right_click",alreadySent:false))
        #expect(!secondary.allows(op:"click",alreadySent:false))
        for phrase in ["Don't click Home", "Não clique em Settings", "Can you", "Click Home, no, Settings"] {
            #expect(LivePointerIntent.resolve(phrase) == .refuse, "\(phrase)")
        }
        #expect(LivePointerIntent.resolve("Open Notes and click New") == .workflow)
        #expect(LivePointerIntent.resolve("Click the first post") == .workflow)
    }

    @Test func aSpokenCorrectionMayClickAgain() {
        var job = LiveGuard(strict:true,command:"Click Settings")
        job.pointerSent()
        #expect(job.pointerIntent?.allows(op:"click",alreadySent:job.sentSingle) == false)
        job.steer("Click Home")
        #expect(job.pointerIntent?.allows(op:"click",alreadySent:job.sentSingle) == true)
        job.steer("Don't click Home")
        job.steer("okay")
        #expect(job.pointerIntent == .refuse)
    }
}
