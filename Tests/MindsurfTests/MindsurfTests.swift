import Foundation
import Testing
@testable import JarvisCore

@Suite(.serialized) struct MindsurfTests {
    @Test func testEarlyDecodeNeverCoversSoftContinuation() {
        var tail = PauseTail()
        tail.observe(rms: 0.04, ambient: 0.002, endCursor: 1600)
        tail.observe(rms: 0.0029, ambient: 0.002, endCursor: 1920)
        #expect(tail.permitsReuse(snapshotEnd: 1600))
        tail.observe(rms: 0.0041, ambient: 0.002, endCursor: 2240)
        tail.observe(rms: 0.0001, ambient: 0.002, endCursor: 2560)
        #expect(!tail.permitsReuse(snapshotEnd: 1600))
        #expect(tail.permitsReuse(snapshotEnd: 2240))
    }

    @Test func testPerceptionGating() {
        #expect(InstantBrowser.needsNoPerception("Next tab."))
        #expect(InstantBrowser.needsNoPerception("find on this page"))
        #expect(!InstantBrowser.needsNoPerception("next tab and summarize it"))
        #expect(!InstantBrowser.needsNoPerception("what is this"))
    }

    @Test func testBrowserScopeAndWholePhrase() {
        #expect(InstantBrowser.keys(for: "Find on this page!", browser: true) == ["cmd", "f"])
        #expect(InstantBrowser.keys(for: "Atrás", browser: true) == ["cmd", "["])
        #expect(InstantBrowser.keys(for: "reload the page", browser: true) == ["cmd", "r"])
        for command in ["go forward", "reload", "find", "nueva pestaña"] {
            #expect(InstantBrowser.keys(for: command, browser: false) == nil)
        }
        for command in ["forward", "go back to Mail", "find my card", "reload and submit", "open a tab and pay"] {
            #expect(InstantBrowser.keys(for: command, browser: true) == nil)
        }
    }

    @Test func testLiveEndpointIsSelective() {
        let live = VoiceEndpointPolicy.Context(usingEarlybird: true, isLiveSession: true)
        let normal = VoiceEndpointPolicy.Context(usingEarlybird: true)
        for text in ["next tab", "previous tab", "zoom in", "volume up"] {
            #expect(VoiceEndpointPolicy.targetSilenceMs(for: text, context: live) == 210)
            #expect(VoiceEndpointPolicy.targetSilenceMs(for: text, context: normal) == 300)
        }
        for text in ["open Safari", "open Safari and", "zoom in and", "send that", "close Slack", "delete that"] {
            #expect(VoiceEndpointPolicy.targetSilenceMs(for: text, context: live) ==
                           VoiceEndpointPolicy.targetSilenceMs(for: text, context: normal))
        }
    }

    @Test @MainActor func testLiveLifecycleAndTimer() {
        let state = AppState.shared
        let original = (state.permissions, state.isListeningPausedForLock, state.phase)
        defer {
            state.isSessionAwake = false
            state.permissions = original.0
            state.isListeningPausedForLock = original.1
            state.phase = original.2
        }
        #expect(!state.isLiveMode)
        state.permissions.microphone = false
        state.beginLiveSession()
        #expect(!state.isLiveMode)
        state.permissions.microphone = true
        state.isListeningPausedForLock = true
        state.beginLiveSession()
        #expect(!state.isSessionAwake)
        state.isListeningPausedForLock = false
        state.phase = .confirming
        state.beginLiveSession()
        #expect(!state.isSessionAwake)
        state.phase = .sleeping
        state.isSessionAwake = true
        WakeAndSTTManager.shared.resetOpenSessionIdleTimer()
        #expect(state.openSessionDeadline != nil)
        state.beginLiveSession()
        WakeAndSTTManager.shared.resetOpenSessionIdleTimer()
        #expect(state.isSessionAwake && state.isLiveMode)
        #expect(state.openSessionDeadline == nil)
        state.isSessionAwake = false
        #expect(!state.isLiveMode)
    }

    @Test func testWakeMatching() {
        for text in ["Hey Mindsurf", "mind surf", "Mindserf"] {
            #expect(WakeAndSTTManager.extractAfterWakeWord(in: text + " open Notes", wakeWord: "mindsurf") == "open Notes")
        }
        #expect(WakeAndSTTManager.extractAfterWakeWord(in: "Benson open Notes", wakeWord: "mindsurf") == nil)
        #expect(WakeAndSTTManager.damerauLevenshtein("mindsurf", "mindsruf") == 1)
        #expect(WakeAndSTTManager.damerauLevenshtein("mindsurf", "") == 8)
    }
}

extension MindsurfTests {
    private struct GoldenFile: Decodable {
        struct IntentVector: Decodable {
            let id: String
            let context: VoiceIntentClassifier.Context
            let transcript: String
            let intent: VoiceIntentClassifier.Intent
            let command: String?
        }
        struct EndpointVector: Decodable {
            let id: String
            let partial: String
            let engine: String
            let silenceMs: Int
        }
        struct ShortcutVector: Decodable {
            let id: String
            let utterance: String
            let kind: String
            let trigger: String?
            let action: String?
        }
        let schemaVersion: Int
        let wakeWord: String
        let intents: [IntentVector]
        let endpoint: [EndpointVector]
        let shortcuts: [ShortcutVector]
    }

    private func loadGolden() throws -> GoldenFile {
        let data = try Data(contentsOf: VoiceLexicon.repoSharedDirectory.appendingPathComponent("voice-golden-vectors.json"))
        return try JSONDecoder().decode(GoldenFile.self, from: data)
    }

    @Test func testGoldenIntentVectors() throws {
        let golden = try loadGolden()
        let file = VoiceLexicon.repoSharedDirectory.appendingPathComponent("voice-lexicon.json")
        let lexicon = try JSONDecoder().decode(VoiceLexicon.self, from: Data(contentsOf: file))
        #expect(lexicon == VoiceLexicon.builtIn)
        #expect(golden.schemaVersion == 1)
        #expect(golden.intents.count >= 50)
        let english = VoiceLexicon.Resolved(.builtIn, preferredLanguages: ["en-US"])
        for vector in golden.intents {
            let result = VoiceIntentClassifier.classify(
                vector.transcript,
                context: vector.context,
                wakeWord: golden.wakeWord,
                lexicon: english
            )
            #expect(result.intent == vector.intent, "[\(vector.id)] \"\(vector.transcript)\" in \(vector.context.rawValue)")
            if let expected = vector.command {
                #expect(result.command == expected, "[\(vector.id)] command text")
            }
        }
    }

    @Test func testGoldenEndpointVectors() throws {
        let golden = try loadGolden()
        let english = VoiceLexicon.Resolved(.builtIn, preferredLanguages: ["en-US"])
        for vector in golden.endpoint {
            let ms = VoiceEndpointPolicy.targetSilenceMs(
                for: vector.partial,
                context: VoiceEndpointPolicy.Context(usingEarlybird: vector.engine == "earlybird"),
                lexicon: english
            )
            #expect(ms == vector.silenceMs, "[\(vector.id)] \"\(vector.partial)\" on \(vector.engine)")
        }
    }

    @Test func testGoldenShortcutVectors() throws {
        let golden = try loadGolden()
        for vector in golden.shortcuts {
            let parsed = JarvisShortcutStore.parseVoiceCommand(vector.utterance)
            switch vector.kind {
            case "save":
                #expect(parsed == .save(trigger: vector.trigger ?? "", action: vector.action ?? ""),
                    "[\(vector.id)] \(vector.utterance)"
                )
            case "delete":
                #expect(parsed == .delete(trigger: vector.trigger ?? ""), "[\(vector.id)] \(vector.utterance)")
            default:
                #expect(parsed == nil, "[\(vector.id)] \(vector.utterance)")
            }
        }
    }
}
