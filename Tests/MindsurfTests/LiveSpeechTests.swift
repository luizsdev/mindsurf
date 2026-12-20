import Foundation
import Testing
@testable import JarvisCore

extension MindsurfTests {
    @Test func liveVoicePauseProtection() {
        let live = VoiceEndpointPolicy.Context(usingEarlybird: true, isLiveSession: true)
        for (phrase, pause) in [
            ("switch to Safari and then", 1400), ("I was wondering if", 1250),
            ("send a message to Sarah", 1000), ("reply to this email", 1100),
            ("find flights to Lisbon", 800), ("click the blue button", 700),
            ("search for walking shoes", 900), ("find a restaurant near", 1100),
            ("search the web for monitors under", 1000), ("close this tab", 480),
            ("open a new tab and", 1250), ("quero que", 1200)
        ] {
            let d = VoiceEndpointPolicy.decision(for: phrase, context: live)
            #expect(d.targetMs > pause, "\(phrase)")
            #expect(d.adjustedTarget(probability: 0.99) > pause, "\(phrase)")
            #expect(VoiceEndpointPolicy.fallbackSilenceMs(for: phrase, context: live) > pause)
        }
        #expect(VoiceEndpointPolicy.targetSilenceMs(for: "search YouTube for jazz music", context: live) <= 460)
        let zoom = VoiceEndpointPolicy.decision(for: "zoom in", context: live)
        #expect(zoom.adjustedTarget(probability: 0.12) <= 300)
        #expect(VoiceEndpointPolicy.targetSilenceMs(for: "open claw desk top", context: live) == 300)
        #expect(LiveSpeech.confirmedQuietMs(vadMs: 500, samples: 320) == 20)
        #expect(LiveSpeech.confirmedQuietMs(vadMs: 250, samples: 8000) == 250)
    }

    @Test func unfinishedCommandsWaitWithoutSlowingCompleteOnes() {
        let live = VoiceEndpointPolicy.Context(usingEarlybird: true, isLiveSession: true)
        for partial in ["close all tabs except", "close all tabs except the", "close all tabs except the current",
                        "open chrome and click on", "close all", "go to", "press command"] {
            let d = VoiceEndpointPolicy.decision(for: partial, context: live)
            #expect(d.targetMs >= 1600, "\(partial)")
            #expect(VoiceEndpointPolicy.fallbackSilenceMs(for: partial, context: live) >= 1600, "\(partial)")
        }
        #expect(VoiceEndpointPolicy.targetSilenceMs(for: "close all tabs except this one", context: live) < 1000)
        #expect(VoiceEndpointPolicy.targetSilenceMs(for: "what did I just click on", context: live) == 300)
    }

    @Test func localAgreementAndAcousticNoise() {
        #expect(LiveSpeech.controlsAgree("Can you open Chrome for me?", "Open Google Chrome."))
        #expect(!LiveSpeech.controlsAgree("Open Claude Code", "open Codex"))
        #expect(!LiveSpeech.controlsAgree("open Chrome", "don't open Chrome"))
        for text in ["send it", "close tab", "delete this", "click send", "open codex and tell me why"] {
            #expect(!LiveSpeech.controlsAgree(text, text))
        }
        let ring = PowerOfTwoPCMRingBuffer()
        #expect(ring.capacity >= 32 * 16_000)
        let data = Data(#"{"text":"BELL RINGS"}"#.utf8)
        #expect(CloudSTTClient.parseTranscriptionOutcome(data) == .emptySilence(latencyMs: 0))
        let q = "Would an E2 standard 4 be enough for this or should I go with 8 CPUs?"
        #expect(WakeAndSTTManager.selectBestRefinedTranscript(
            apple: "Wouldn't you stand at four be enough for this or should I go with eight C. P. U. S", refined: q).text == q)
    }

    @Test func liveSpeechKeepsIntent() {
        for (local, refined) in [("don't send it", "send it"), ("não enviar", "enviar"),
                                 ("do not delete the file", "delete the file")] {
            #expect(WakeAndSTTManager.selectBestRefinedTranscript(apple: local, refined: refined).text == local)
            #expect(WakeAndSTTManager.selectBestRefinedTranscript(apple: refined, refined: local).text == local)
        }
        #expect(LiveSpeech.command("Open codecs.") == "open Codex")
        #expect(LiveSpeech.command("Open chat GPT") == "open ChatGPT")
        for text in ["don't open codecs", "type open codecs", "open codecs.txt",
                     "open codecs and send a message", "open the file codecs", "open /codecs"] {
            #expect(LiveSpeech.command(text) == text)
        }
    }
}
