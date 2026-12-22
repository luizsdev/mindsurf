import Foundation
import Testing
@testable import JarvisCore

struct LiveMediaTests {
    @Test func replayBuild52() {
        let samples: [(String, LiveMedia)] = [
            ("I don't know. Um let me watch that video", .player(.play)),
            ("I wanna listen to it, um, it's soundless", .player(.unmute)),
            ("Yeah, that's good. Um can you turn up the volume?", .system(.up)),
            ("Turn the volume up.", .system(.up)),
            ("Turn the volume of the video playing on the screen right now", .clarifyVolume),
            ("Turn the volume and play", .clarifyVolume),
            ("Restart the video.", .player(.restart))
        ]
        for (phrase, expected) in samples { #expect(LiveMedia.parse(phrase) == expected, "\(phrase)") }
        for cut in ["Can you", "Well my", "Could you please", "Você pode"] {
            #expect(LiveSpeech.emptyLeadIn(cut))
            #expect(LiveMedia.parse(cut) == nil)
        }
        for command in ["Can you pause the video?", "stop", "no", "wait", "Turn it down"] {
            #expect(!LiveSpeech.emptyLeadIn(command))
        }
    }

    @Test func differentTargets() {
        let samples: [(String, LiveMedia)] = [
            ("Turn up the video volume.", .player(.louder)),
            ("Can you turn down the volume on this video please?", .player(.quieter)),
            ("Turn the volume of the video up", .player(.louder)),
            ("Please raise the Mac volume.", .system(.up)),
            ("Aumenta o som do vídeo", .player(.louder)),
            ("Abaixa o volume do Mac", .system(.down)),
            ("Pode tirar do mudo o vídeo", .player(.unmute)),
            ("Silencia o Mac", .system(.mute)),
            ("Unmute my Mac", .system(.unmute)),
            ("Pausa esse vídeo", .player(.pause)),
            ("Reinicie o vídeo", .player(.restart)),
            ("Unmute it", .clarifyPlayer)
        ]
        for (phrase, expected) in samples { #expect(LiveMedia.parse(phrase) == expected, "\(phrase)") }
        for bad in ["mute", "pause", "play", "louder", "Yeah mute", "aumenta", "unmute the microphone", "Open Twitter",
                    "Don't play this video", "não aumente o volume", "I said don't unmute it", "What does unmute do?",
                    "If I say pause this video", "play this video and then click follow", "type turn the volume up",
                    "search for video volume", "turn the volume to 90 percent", "play video\npress send", "Well my",
                    "No, because it Louis.", "no my bucket of sandwich", "restart the video call", "Reinicia o Mac"] {
            #expect(LiveMedia.parse(bad) == nil, "\(bad)")
        }
        #expect(LiveMedia.requiresPlayerControl("Turn up the volume on the video playing in the middle"))
        #expect(!LiveMedia.requiresPlayerControl("search for a video on mute settings"))
    }

    @Test func linksAndAmbiguousSurfacesAreNeverControls() {
        for role in ["AXLink","AXGroup","AXImage","AXTextField","AXStaticText"] {
            #expect(PlayerControl.identify(role:role,title:"Unmute") == nil)
        }
        for bad in ["View offer", "Mute microphone", "Play ad", "Play all", "Download", "Press play"] {
            #expect(PlayerControl.identify(role:"AXButton", title:bad) == nil)
        }
        #expect(PlayerControl.identify(role:"AXButton",title:"Unmute (m)") == .unmute)
        #expect(PlayerControl.identify(role:"AXButton",title:"Ativar som") == .unmute)
        #expect(PlayerControl.identify(role:"AXSlider",title:"Video progress") == .timeline)
        #expect(PlayerControl.identify(role:"AXSlider",title:"Volume") == .volume)
        let a = CGRect(x:80, y:100, width:33, height:33)
        #expect(!PlayerControl.isCluster([(.mute,a)],named:false))
        #expect(!PlayerControl.isCluster([(.volume,a),(.mute,a)],named:false))
        #expect(PlayerControl.isCluster([(.mute,a),(.pause,a.offsetBy(dx:84,dy:0))],named:false))
        #expect(!PlayerControl.isCluster([(.mute,a),(.pause,a.offsetBy(dx:84,dy:500))],named:false))
    }

    @Test func playerStateIsIdempotent() {
        #expect(PlayerControl.decide(.unmute,controls:[.unmute,.pause],value:nil) == .press(.unmute))
        #expect(PlayerControl.decide(.unmute,controls:[.mute,.pause],value:nil) == .already)
        #expect(PlayerControl.decide(.play,controls:[.pause,.mute],value:nil) == .already)
        #expect(PlayerControl.decide(.pause,controls:[.pause,.unmute],value:nil) == .press(.pause))
        #expect(PlayerControl.decide(.restart,controls:[.play],value:nil) == .unavailable)
        #expect(PlayerControl.decide(.play,controls:[.play,.play],value:nil) == .unavailable)
        #expect(PlayerControl.decide(.mute,controls:[.mute,.unmute],value:nil) == .unavailable)
        #expect(PlayerControl.decide(.restart,controls:[.replay],value:nil) == .press(.replay))
    }

    @Test func numbersAreBoundedAndReadBack() throws {
        typealias V = PlayerControl.Value
        #expect(V(.nan,min:0,max:100) == nil)
        #expect(V(4,min:5,max:5) == nil)
        let old = try #require(V(55,min:5,max:105))
        let next = try #require(V(65,min:5,max:105))
        let beginning = try #require(V(5,min:5,max:105))
        #expect(PlayerControl.decide(.louder,controls:[.volume],value:old) == .set(.volume,65))
        #expect(PlayerControl.decide(.quieter,controls:[.volume],value:beginning) == .already)
        #expect(PlayerControl.decide(.restart,controls:[.timeline],value:old) == .set(.timeline,5))
        #expect(!PlayerControl.verified(kind:.timeline,old:old,target:5,new:next))
        #expect(PlayerControl.verified(kind:.timeline,old:old,target:5,new:beginning))
        #expect(!PlayerControl.verified(kind:.volume,old:old,target:65,new:old))
        #expect(PlayerControl.verified(kind:.volume,old:old,target:65,new:next))
        let original = LiveOutput.Device(id:4,level:0.5,muted:false)
        #expect(LiveOutput.change(.unmute,on:original) == .already)
        #expect(LiveOutput.change(.up,on:original) == .level(0.625))
        #expect(LiveOutput.change(.down,on:original) == .level(0.375))
        #expect(LiveOutput.change(.up,on:.init(id:4,level:nil,muted:false)) == .unavailable)
        let changedDevice = LiveOutput.Device(id:5,level:0.625,muted:false)
        let sameDevice = LiveOutput.Device(id:4,level:0.625,muted:false)
        let verifiedDifferent = LiveOutput.verified(.level(0.625),from:original,to:changedDevice)
        let verifiedSame = LiveOutput.verified(.level(0.625),from:original,to:sameDevice)
        #expect(verifiedDifferent == false)
        #expect(verifiedSame)
        #expect(!LiveOutput.verified(.mute(false),from:original,to:changedDevice))
        #expect(!LiveOutput.verified(.level(0.625),from:original,to:nil))
    }
}
