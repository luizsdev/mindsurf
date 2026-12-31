import CoreGraphics
import Foundation
import Testing
@testable import JarvisCore

struct LivePerformanceTests {
}

extension LivePerformanceTests {

    @Test func physicalInputTakesControlWithoutSwallowingHotkeysOrMomentum() throws {
        let injector = InputInjector()
        let event = try #require(CGEvent(source: nil))
        event.flags = []
        event.setIntegerValueField(.keyboardEventKeycode, value: 0)
        for type in [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel] {
            injector.beginAgentActing()
            event.type = type
            injector.handleTapEvent(type: type, event: event)
            #expect(!injector.isCurrentlyActing)
        }
        injector.beginAgentActing()
        event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 2)
        injector.handleTapEvent(type: .scrollWheel, event: event)
        #expect(injector.isCurrentlyActing)
        event.type = .keyDown
        event.flags = [.maskAlternate, .maskControl]
        injector.handleTapEvent(type: .keyDown, event: event)
        #expect(injector.isCurrentlyActing)
    }

    @Test func exactNativeShortcutsOnly() {
        #expect(LiveShortcut.batch("zoom in twice")?.count == 2)
        #expect(LiveShortcut.batch("zoom out 3 times")?.last?.keys == ["cmd", "-"])
        #expect(LiveShortcut.batch("do not zoom in twice") == nil)
        #expect(LiveShortcut.batch("zoom in twice then click") == nil)
        #expect(InstantBrowser.keys(for: "próxima aba", browser: true) == ["ctrl", "tab"])
        #expect(InstantBrowser.keys(for: "próxima aba", browser: false) == nil)
        #expect(InstantBrowser.action(for: "abra uma nova aba e envie") == nil)
    }
}

extension LivePerformanceTests {
    @Test func identicalFramesRequireSamePixelsAndGeometry() {
        func frame(_ bytes: [UInt8], _ x: CGFloat = 0) -> CapturedFrame {
            CapturedFrame(jpegData: Data(bytes), logicalBounds: CGRect(x: x, y: 0, width: 20, height: 20),
                          encodedSize: CGSize(width: 20, height: 20), dHash: 8, captureMs: 1, isWindowCrop: true,
                          redactedCount: 0, cursorInImage: nil)
        }
        #expect(FrameReuse.identical(frame([1,2]), frame([1,2])))
        #expect(!FrameReuse.identical(frame([1,2]), frame([1,3])))
        #expect(!FrameReuse.identical(frame([1,2]), frame([1,2], 10)))
        #expect(!FrameReuse.identical(frame([]), frame([])))
    }
}

extension LivePerformanceTests {
    @Test func livePauseRequiresAgreement() {
        #expect(VoiceEndpointPolicy.livePauseCap("open Notes", refined: "Open Notes.", probability: nil) == 220)
        #expect(VoiceEndpointPolicy.livePauseCap("open Notes", refined: nil, probability: 0.98) == nil)
        #expect(VoiceEndpointPolicy.livePauseCap("open Notes", refined: "open Notes and", probability: 0.98) == nil)
        #expect(VoiceEndpointPolicy.livePauseCap("next tab", refined: nil, probability: nil) == 180)
        #expect(VoiceEndpointPolicy.livePauseCap("next tab", refined: nil, probability: 0.2) == nil)
        for text in ["do not zoom in", "open Notes and then", "close all tabs", "send it", "click delete"] {
            #expect(VoiceEndpointPolicy.livePauseCap(text, refined: text, probability: 1) == nil)
        }
    }

}

extension LivePerformanceTests {
    @Test func metricsBelongToOneTurn() throws {
        let metrics = StageTimingRecorder()
        metrics.beginTurn(source: "live", wordCount: 1)
        metrics.mark(.dispatch)
        let old = metrics.start(.planner)
        metrics.beginTurn(source: "live", wordCount: 4)
        metrics.mark(.dispatch)
        metrics.end(old)
        metrics.end(metrics.start(.ax))
        metrics.omittedFrame()
        let turn = try #require(metrics.finishTurn())
        #expect(turn.spans?["planner"] == nil)
        #expect(turn.spans?["ax"]?.count == 1)
        #expect(turn.omittedFrames == 1)
        let data = try JSONEncoder().encode(turn)
        #expect(try JSONDecoder().decode(VoiceTurnTiming.self, from: data) == turn)
    }
}

extension LivePerformanceTests {

    @Test func wholePortugueseRequestsOnly() {
        #expect(LiveSpeech.command("Abra o Safari!") == "open Safari")
        #expect(LiveSpeech.command("abre o Chrome") == "open Google Chrome")
        #expect(LiveSpeech.command("abrir Notas") == "open Notes")
        for phrase in ["não abra o Safari", "abra o Safari e pesquise", "abre o chrome.com", "abra o Safari/"] {
            #expect(LiveSpeech.portugueseLaunch(phrase) == nil)
        }
    }
}
