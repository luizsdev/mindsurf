import Foundation
import Testing
@testable import JarvisCore

extension MollusTests {
    @Test func testIncompleteOrSensitiveLiveRequestsKeepTheirPause() {
        for earlybird in [false, true] {
            let standard = VoiceEndpointPolicy.Context(usingEarlybird: earlybird)
            let live = VoiceEndpointPolicy.Context(usingEarlybird: earlybird, isLiveSession: true)
            for text in [
                "what am I looking at and", "what's going on in", "what is this button for the",
                "I was wondering if", "we talked about", "turn this on", "send it to",
                "open Notes", "open Notes and then", "quit Mail", "delete the file", "reply to John",
                "press enter", "type my name", "move the mouse", "could you", "please", "zoom in and"
            ] {
                #expect(VoiceEndpointPolicy.targetSilenceMs(for: text, context: live)
                        == VoiceEndpointPolicy.targetSilenceMs(for: text, context: standard), "\(text)")
            }
            for text in ["what am I looking at", "what is this button for", "find on this page", "next tab"] {
                var mode = standard
                for i in 1...3 {
                    mode.isSteering = i == 1
                    mode.isLiveDictating = i == 2
                    mode.isPureLiveScroll = i == 3
                    mode.isLiveSession = false
                    let before = VoiceEndpointPolicy.targetSilenceMs(for: text, context: mode)
                    mode.isLiveSession = true
                    #expect(VoiceEndpointPolicy.targetSilenceMs(for: text, context: mode) == before)
                }
            }
        }
    }

    @Test func testRefinementAccuracyGate() {
        let sure = EarlybirdUpdate(time: 1, text: "next tab", words: [
            EarlybirdWord(text: "next", confidence: 1), EarlybirdWord(text: "tab", confidence: 0.99)
        ], guess: [])
        func refine(_ update: EarlybirdUpdate?, _ text: String) -> Bool {
            EarlybirdLocalSTT.shouldRefineWithParakeet(update: update, commandText: text,
                                                       wakeWord: "mollus", capturedViaWakeWord: false)
        }
        #expect(!refine(sure, "next tab"))
        #expect(refine(nil, "next tab"))
        #expect(refine(sure, "show the weather in London"))
        #expect(!WakeAndSTTManager.selectBestRefinedTranscript(
            apple: "open the folder and show me the latest file", refined: "latest file").usedRefined)
    }
}
