import Foundation
import Testing
@testable import JarvisCore

@Test func holoAnswersMapOntoTheWindow() {
    let frame = CapturedFrame(jpegData: Data(), logicalBounds: CGRect(x: -800, y: 40, width: 800, height: 600),
                              encodedSize: CGSize(width: 1600, height: 1200), dHash: 0, captureMs: 0,
                              isWindowCrop: true, redactedCount: 0, cursorInImage: nil)
    #expect(frame.holoPoint(#"{"x":500,"y":250}"#) == CGPoint(x: -400, y: 190))
    for bad in ["", "{", #"{"x":1001,"y":2}"#, #"{"x":4}"#] { #expect(frame.holoPoint(bad) == nil) }
}

@Test func holoReadsThePictureBeforeTheQuestion() throws {
    let data = try #require(HoloRequest.body(label: "Save button", jpeg: Data([1, 2, 3]), tokens: 40))
    let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let kinds = (body["messages"] as? [[String: Any]])?.compactMap { ($0["content"] as? [[String: Any]])?.first?["type"] as? String }
    #expect(kinds == ["image_url", "text"])
}
