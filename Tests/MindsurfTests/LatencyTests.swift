import Foundation
import Testing
@testable import JarvisCore

extension MindsurfTests {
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
                                                       wakeWord: "mindsurf", capturedViaWakeWord: false)
        }
        #expect(!refine(sure, "next tab"))
        #expect(refine(nil, "next tab"))
        #expect(refine(sure, "show the weather in London"))
        #expect(!WakeAndSTTManager.selectBestRefinedTranscript(
            apple: "open the folder and show me the latest file", refined: "latest file").usedRefined)
    }
    @Test func testEarlyPauseUsesAudioClockAndRejectsQuietContinuation() {
        var tail = PauseTail()
        func shouldStart(at cursor: Int64, after floor: Int64) -> Bool {
            tail.takeEarlyPause(at: cursor, after: floor)
        }
        #expect(!shouldStart(at: 58_000, after: 0))
        tail.observe(rms: 0.045, ambient: 0.001, endCursor: 60_000)
        #expect(!shouldStart(at: 62_879, after: 0))
        #expect(shouldStart(at: 62_880, after: 0))
        #expect(!shouldStart(at: 64_000, after: 0))
        #expect(tail.permitsReuse(snapshotEnd: 62_880))
        tail.observe(rms: 0.003, ambient: 0.001, endCursor: 64_100)
        #expect(!tail.permitsReuse(snapshotEnd: 62_880))
        #expect(!shouldStart(at: 66_979, after: 0))
        #expect(shouldStart(at: 66_980, after: 0))
        tail.observe(rms: 0.06, ambient: 0.001, endCursor: 67_000)
        #expect(!shouldStart(at: 71_000, after: 67_000))
    }

    @Test func testLiveTimingKeepsOldLogsReadable() throws {
        let recorder = StageTimingRecorder()
        recorder.beginTurn(source: "live", wordCount: 4, silenceMsAlreadyElapsed: 210)
        recorder.mark(.commit, earlyDecode: true)
        recorder.mark(.dispatch)
        let turn = try #require(recorder.finishTurn())
        #expect(turn.earlyDecode == true)
        #expect(turn.source == "live")
        #expect((turn.commitMs ?? 0) >= 210)
        let old = Data(#"{"id":4,"endedSpeakingAt":0,"source":"open","wordCount":5}"#.utf8)
        #expect(try JSONDecoder().decode(VoiceTurnTiming.self, from: old).earlyDecode == nil)
    }

    @Test func testLiveCompleteQuestionsAndFallback() {
        for earlybird in [true, false] {
            let normal = VoiceEndpointPolicy.Context(usingEarlybird: earlybird)
            let live = VoiceEndpointPolicy.Context(usingEarlybird: earlybird, isLiveSession: true)
            let instant = earlybird ? 300 : 340
            for phrase in [
                "What am I looking at?", "What is this button for", "What is going on",
                "WHAT’S GOING ON?", "what are we looking at", "what page am I on",
                "Please, what is that for?", "What's this about?", "what did I just click on"
            ] {
                #expect(VoiceEndpointPolicy.targetSilenceMs(for: phrase, context: normal) == 2200, "\(phrase)")
                #expect(VoiceEndpointPolicy.targetSilenceMs(for: phrase, context: live) == instant, "\(phrase)")
                #expect(VoiceEndpointPolicy.fallbackSilenceMs(for: phrase, context: live) <= 1100)
                #expect(VoiceEndpointPolicy.fallbackSilenceMs(for: phrase) == 2500)
            }
            for phrase in ["Summarize this page", "What does this mean?", "Which tab did I just open",
                           "Can you tell me what this says", "what's on my screen"] {
                #expect(VoiceEndpointPolicy.targetSilenceMs(for: phrase, context: live) == instant, "\(phrase)")
            }
            for phrase in ["what is this", "read this", "what's this", "translate this", "he asked what page am I on",
                           "tell the customer what this button is for", "what am I looking at and then"] {
                #expect(VoiceEndpointPolicy.targetSilenceMs(for: phrase, context: live) ==
                        VoiceEndpointPolicy.targetSilenceMs(for: phrase, context: normal), "\(phrase)")
                #expect(VoiceEndpointPolicy.fallbackSilenceMs(for: phrase, context: live) ==
                        VoiceEndpointPolicy.fallbackSilenceMs(for: phrase))
            }
        }
    }

    @Test func testGuessGateCoversNavigationGrammar() {
        for lead in ["open up", "open", "go onto", "go on", "go to", "head to", "navigate to",
                     "take me to", "switch to", "pull up", "bring up", "launch", "start", "visit", "get on"] {
            for preface in ["", "Please ", "Can you ", "Could you ", "Would you ", "I want you to "] {
                let start = preface + lead
                #expect(WakeAndSTTManager.canPredictNavigation(after: start), "\(start)")
                #expect(WakeAndSTTManager.canPredictNavigation(after: start + " Safari"), "\(start)")
                #expect(WakeAndSTTManager.extractSpeculativeTarget(from: start + " Safari and search") != nil)
            }
        }
        for text in ["", "Please", "What is this?", "openly", "go back", "I might open Safari",
                      "why did that happen", "stop", "type open Safari and browse"] {
            #expect(!WakeAndSTTManager.canPredictNavigation(after: text), "\(text)")
        }
    }

    @Test func testBrowserChordsAreExactAndScoped() {
        for (text, keys) in [
            ("Go to the next tab.", ["ctrl", "tab"]),
            ("switch  to the previous tab", ["ctrl", "shift", "tab"]),
            ("Go to prev tab", ["ctrl", "shift", "tab"]),
            ("show find bar", ["cmd", "f"]), ("search the page", ["cmd", "f"]),
            ("buscar en la pagina", ["cmd", "f"]), ("volver atrás", ["cmd", "["]),
            ("abre nueva pestaña", ["cmd", "t"]), ("actualiza esta página", ["cmd", "r"])
        ] {
            #expect(InstantBrowser.keys(for: text, browser: true) == keys)
            #expect(InstantBrowser.keys(for: text, browser: false) == nil)
            #expect(InstantBrowser.needsNoPerception(text))
        }
        for text in ["forward", "go back to my email", "the next tab and search", "search the page for a card",
                     "\"refresh\"", "go to\nthe next tab", "click the next tab", "open a new tab and type"] {
            #expect(InstantBrowser.keys(for: text, browser: true) == nil, "\(text)")
        }
        let live = VoiceEndpointPolicy.Context(usingEarlybird: true, isLiveSession: true)
        #expect(VoiceEndpointPolicy.targetSilenceMs(for: "switch to the previous tab", context: live) == 210)
        #expect(VoiceEndpointPolicy.targetSilenceMs(for: "find on this page", context: live) == 300)
        #expect(VoiceEndpointPolicy.targetSilenceMs(for: "refresh this page", context: live) == 540)
    }

    @Test func testPageScrollsStayLocalAndCommitSoon() {
        let live = VoiceEndpointPolicy.Context(usingEarlybird: true, isLiveSession: true)
        for text in ["scroll down a page", "scroll up a page", "scroll down half a page", "scroll down two pages"] {
            let plan = WakeAndSTTManager.parseLiveScroll(from: text, lastDirection: nil, inScrollFlow: false)
            #expect(plan?.isPureScroll == true, "\(text)")
            #expect(WakeAndSTTManager.shouldSkipCloudRefine(for: text), "\(text)")
        }
        #expect(WakeAndSTTManager.parseLiveScroll(from: "scroll down a page", lastDirection: nil, inScrollFlow: false)?.steps
                == [.init(direction: .down, magnitude: .large)])
        #expect(WakeAndSTTManager.parseLiveScroll(from: "scroll a page down", lastDirection: nil, inScrollFlow: false)?.steps
                == [.init(direction: .down, magnitude: .large)])
        #expect(WakeAndSTTManager.parseLiveScroll(from: "scroll down half a page", lastDirection: nil, inScrollFlow: false)?.steps
                == [.init(direction: .down, magnitude: .normal)])
        #expect(WakeAndSTTManager.parseLiveScroll(from: "scroll down two pages", lastDirection: nil, inScrollFlow: false)?.steps.count == 2)
        #expect(WakeAndSTTManager.parseLiveScroll(from: "scroll down a page and click the first result", lastDirection: nil, inScrollFlow: false)?.isPureScroll == false)
        #expect(EasyRequest.simplify("scroll down a page") == "page down")
        #expect(EasyRequest.isWhole("scroll down a page"))
        #expect(VoiceEndpointPolicy.targetSilenceMs(for: "page down", context: live) == 300)
        #expect(VoiceEndpointPolicy.targetSilenceMs(for: "scroll down a page", context: live) == 300)
    }

    @MainActor @Test(.timeLimit(.minutes(1)))
    func testMicrophoneTapIsShorterAndKeepsTheNewestLevel() async {
        #expect(MicrophoneOpen.tapBufferFrames == 512)
        let relay = MicLevelRelay()
        let (levels, sink) = AsyncStream<Float>.makeStream()
        defer { sink.finish() }
        // Both updates precede the main-actor delivery, so only the second should arrive.
        relay.publish(0.2) { sink.yield($0) }
        relay.publish(0.8) { sink.yield($0) }
        var iterator = levels.makeAsyncIterator()
        let delivered = await iterator.next()
        #expect(delivered == 0.8)
    }

    @Test func testBlockedMicrophoneDoesNotBlockReplacement() async throws {
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let first = MicrophoneOpen()
        let stopped = DispatchSemaphore(value: 0)
        stopped.signal()
        do {
            try await first.start(after: stopped, timeout: 0.1) {
                release.wait()
            }
            Issue.record("Blocked start should time out")
        } catch is MicrophoneOpen.Timeout {}
        try await confirmation("Replacement started before the first open returned") { started in
            stopped.signal()
            try await MicrophoneOpen().start(after: stopped) {
                started()
            }
        }
        #expect(!first.acceptsAudio)
    }

    @Test func testTapShutdownMustFinishBeforeOpeningMicrophone() async {
        await confirmation("No start while tap is active", expectedCount: 0) { started in
            _ = await #expect(throws: (any Error).self) {
                try await MicrophoneOpen().start(after: DispatchSemaphore(value: 0), timeout: 0.05) {
                    started()
                }
            }
        }
    }

    @Test func testReleaseBeforeDeferredOpenAndRapidRepress() throws {
        var capture = CaptureLifetime()
        let released = capture.reserve()
        _ = capture.end()
        let pressed = capture.reserve()
        let stale = capture.beginOpen(for: released)
        #expect(stale == nil)
        let firstOpen = capture.beginOpen(for: pressed)
        let first = try #require(firstOpen)
        _ = capture.end()
        let next = capture.reserve()
        let nextOpen = capture.beginOpen(for: next)
        let replacement = try #require(nextOpen)
        let staleCompletion = capture.finish(first)
        #expect(!staleCompletion)
        #expect(capture.opening === replacement)
    }

    @Test func testStoppingLiveInvalidatesRouteRebuild() throws {
        var capture = CaptureLifetime()
        let live = capture.reserve()
        let initial = capture.beginOpen(for: live)
        _ = capture.finish(try #require(initial))
        let routeOpen = capture.beginOpen(for: live)
        let rebuild = try #require(routeOpen)
        _ = capture.end()
        let completed = capture.finish(rebuild)
        #expect(!completed)
        #expect(capture.epoch != live)
        #expect(capture.opening == nil)
    }
}
