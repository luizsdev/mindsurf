import Foundation
import Testing
@testable import JarvisCore

struct DexterTests {
    @Test func localEstimatesStayInsideTheAttachedImage() {
        let frame = CapturedFrame(jpegData: Data(), logicalBounds: CGRect(x: -400, y: 10, width: 640, height: 400),
            encodedSize: CGSize(width: 1280, height: 800), dHash: 1, captureMs: 0, isWindowCrop: true,
            redactedCount: 0, cursorInImage: nil)
        let p = CGPoint(x: 0.25, y: 0.5)
        #expect(DexterLocator.hint(p, frame: frame, space: .pixels)?.contains("(320,400)") == true)
        #expect(DexterLocator.hint(p, frame: frame, space: .normalized1000)?.contains("(250,500)") == true)
        #expect(DexterLocator.hint(CGPoint(x: -0.2, y: 1), frame: frame, space: .pixels) == nil)
        #expect(DexterLocator.explicitTarget("Please click the search box") == "search box")
        #expect(DexterLocator.explicitTarget("Don't click the search box") == nil)
        #expect(DexterLocator.explicitTarget("Click Send and close Mail") == nil)
        #expect(DexterLocator.label("person@example.com") == nil)
        #expect(DexterLocator.label("Open Anyway") == nil)
    }

    @Test func build34RequestsAvoidUnnecessaryVoiceHandoff() {
        #expect(GeminiLive.needsMainPlanner("Can you close the pip?"))
        #expect(GeminiLive.needsMainPlanner("Thank you. Um also do a cleanup"))
        #expect(GeminiLive.needsMainPlanner("Close the other tabs"))
        #expect(!GeminiLive.needsMainPlanner("What is the capital of Peru?"))
        #expect(!GeminiLive.needsMainPlanner("Open Notes"))
        #expect(LiveSpeech.timing(request: "do a cleanup", trailing: false, instant: false, question: false).adjusted(500) >= 1600)
    }
}
