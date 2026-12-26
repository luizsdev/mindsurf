import AppKit
import Testing
@testable import JarvisCore

struct Build61Tests {
    @Test func strokeKeepsCornersAndPassesThroughItsPoints() throws {
        let ear = [CGPoint(x: 0, y: 100), CGPoint(x: 50, y: 0), CGPoint(x: 100, y: 100)]
        let sharp = Stroke.smooth(ear)
        #expect(sharp.contains(ear[1]) && sharp.last == ear[2])
        #expect(sharp.allSatisfy { $0.y >= 0 && $0.x >= 0 && $0.x <= 100 })
        let circle = (0...8).map { i in CGPoint(x: 200 + 100 * cos(Double(i) * .pi / 4), y: 200 + 100 * sin(Double(i) * .pi / 4)) }
        let round = Stroke.smooth(circle)
        #expect(round.allSatisfy { abs(hypot($0.x - 200, $0.y - 200) - 100) < 6 })
        #expect(zip(round, round.dropFirst()).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < 9 })
    }

    @Test func drawingNeverFollowsThePersonToAnotherApp() {
        #expect(DrawingSurface.mayDraw(in: 10, planned: 10, isDrawingApp: false))
        #expect(!DrawingSurface.mayDraw(in: 20, planned: 10, isDrawingApp: false))
        #expect(DrawingSurface.mayDraw(in: 20, planned: 10, isDrawingApp: true))
        #expect(DrawingSurface.mayDraw(in: 20, planned: nil, isDrawingApp: false))
    }

    @Test func marksSurviveARefusedPressAndStayWithTheirApp() {
        #expect(!MarkPolicy.goesAfterPress(failed: true, waiting: false))
        #expect(!MarkPolicy.goesAfterPress(failed: false, waiting: true))
        #expect(MarkPolicy.goesAfterPress(failed: false, waiting: false))
        #expect(MarkPolicy.mayDraw(planned: 10, front: 10, own: 1))
        #expect(!MarkPolicy.mayDraw(planned: 10, front: 20, own: 1))
        #expect(MarkPolicy.mayDraw(planned: 10, front: 1, own: 1))
        #expect(MarkPolicy.mayDraw(planned: nil, front: 20, own: 1))
    }

    @Test func strokeStepsDecodeAndRejectBadPoints() throws {
        let step = try JarvisPrompts.decodeActionStep(from: Data(#"{"op":"stroke","points":[[1,2],[30,40.5]]}"#.utf8))
        #expect(Stroke.points(step.points) == [CGPoint(x: 1, y: 2), CGPoint(x: 30, y: 40.5)])
        #expect(Stroke.points([[1, 2]]) == nil && Stroke.points([[1, 2], [3]]) == nil && Stroke.points([[1, 2], [1, 2]]) == nil)
        #expect(Stroke.points(nil) == nil)
    }

    @Test func canvasesAreRecognizedByWholeName() {
        #expect(DrawingSurface.matches(app: "Firefox", title: "Excalidraw Whiteboard", document: nil))
        #expect(DrawingSurface.penKey(title: "", document: "https://excalidraw.com/") == "p")
        #expect(!DrawingSurface.matches(app: "Firefox", title: "Miroslav on X", document: "https://x.com/home"))
        #expect(DrawingSurface.penKey(title: "Inbox", document: "https://mail.google.com") == nil)
    }

    @Test func cleaningTheScreenMeansOurMarks() {
        for said in ["Clean all the mess on the screen right now.", "Clean all the other drawings.", "clear the circles", "apaga os desenhos", "limpa a tela"] {
            #expect(ScreenMarks.clearRequested(said), "\(said)")
        }
        for said in ["clear the canvas", "delete this file", "don't remove the circles", "draw a cat", "close the screen and open notes"] {
            #expect(!ScreenMarks.clearRequested(said), "\(said)")
        }
        #expect(ScreenMarks.keepRequested("circle it and keep it there") && !ScreenMarks.keepRequested("circle all the faces"))
    }

    @Test func spokenFaceRequestStaysLocal() {
        #expect(FaceCircles.requested("Uh can you draw a circle around all human faces on a screen right now"))
        #expect(!FaceCircles.requested("draw a circle around the red car"))
        #expect(!FaceCircles.requested("Do you see any faces"))
    }

    @Test @MainActor func marksFade() async throws {
        let state = AppState.shared
        state.clearDrawings()
        state.addDrawings([HUDDrawing(kind: .circle, x: 10, y: 10)], defaultFadeSeconds: 1)
        #expect(state.drawings.count == 1)
        try await Task.sleep(for: .milliseconds(1500))
        #expect(state.drawings.isEmpty)
    }

    @Test func aPausedSentenceIsOneRequest() {
        #expect(FollowUp.resumed("I want a new blank.", "Canvas.", after: 2) == "I want a new blank Canvas.")
        #expect(FollowUp.resumed("I want a new blank.", "Canvas.", after: 9) == nil)
    }

    @Test func threeEmptyRoundsStopAndANewInstructionStartsOver() {
        var job = LiveGuard(strict: true, command: "open the menu")
        func round() -> Bool { job.endRound(signature: "", failed: true, observing: false, unchanged: 0, elapsed: 0, simple: true) }
        #expect(!round() && !round())
        job.newInstruction()
        #expect(!round() && !round() && round())
    }

    /// Looks at real pixels from a real view: the arrow hangs below its tip.
    @Test @MainActor func pointerIsUprightInAView() throws {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 120)), layer = PointerLayer(scale: 1)
        view.layer = layer
        view.wantsLayer = true
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        layer.layoutIfNeeded()
        let stage = try #require(layer.sublayers?.first)
        // Layer space of an ordinary view counts up from the bottom.
        let tip = stage.convert(CGPoint(x: 60, y: 40), to: layer), below = stage.convert(CGPoint(x: 60, y: 60), to: layer)
        print("root flipped by AppKit:", !layer.isGeometryFlipped, "tip", tip, "below", below)
        #expect(tip.y == 80 && below.y == 60)
    }
}
