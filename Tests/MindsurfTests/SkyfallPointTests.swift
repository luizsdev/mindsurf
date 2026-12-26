import AppKit
import Testing
@testable import JarvisCore

struct SkyfallPointTests {
    private let frame = CapturedFrame(jpegData: Data(), logicalBounds: CGRect(x: -800, y: 40, width: 800, height: 600),
                                      encodedSize: CGSize(width: 1600, height: 1200), dHash: 0, captureMs: 0,
                                      isWindowCrop: true, redactedCount: 0, cursorInImage: nil)

    @Test func readsRowBeforeColumnAndMapsRetinaCrop() {
        let response = "```json\n[{\"point\": [250, 500]}]\n```"
        #expect(frame.skyfallPoint(response) == CGPoint(x: -400, y: 190))
        #expect(frame.skyfallPoint("[0,0]") == CGPoint(x: -800, y: 40))
    }

    @Test func rejectsAmbiguousMalformedOrOutOfFrameResults() {
        for reply in ["", "[]", "[1000,1]", "[4,-1]", "[1.1,2]", "[1,2] click", "[1,2,3]",
                      #"[{"point":[1,2]},{"point":[3,4]}]"#] {
            #expect(frame.skyfallPoint(reply) == nil)
        }
    }

    @Test func mapsPointsBackToThePlannersCoordinates() {
        #expect(frame.modelPoint(for: CGPoint(x: -400, y: 190), space: .pixels) == CGPoint(x: 800, y: 300))
        #expect(frame.modelPoint(for: CGPoint(x: -400, y: 190), space: .normalized1000) == CGPoint(x: 500, y: 250))
        // Outside the picture, where `toImagePoint` gives nothing.
        #expect(frame.modelPoint(for: CGPoint(x: 100, y: 40), space: .pixels) == CGPoint(x: 1800, y: 0))
    }

    @Test func cropsToTheWindowAndKeepsGlobalPoints() throws {
        let image = try #require(Self.image(width: 1000, height: 500))
        let jpeg = try #require(NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [:]))
        let display = CapturedFrame(jpegData: jpeg, logicalBounds: CGRect(x: 0, y: 0, width: 2000, height: 1000),
                                    encodedSize: CGSize(width: 1000, height: 500), dHash: 0, captureMs: 0,
                                    isWindowCrop: false, redactedCount: 0, cursorInImage: nil)
        let window = try #require(display.cropped(to: CGRect(x: 400, y: 200, width: 800, height: 600)))
        #expect(window.encodedSize == CGSize(width: 400, height: 300))
        #expect(window.skyfallPoint("[500, 500]") == CGPoint(x: 800, y: 500))
        #expect(display.cropped(to: CGRect(x: 5000, y: 0, width: 800, height: 600)) == nil)
    }

    @Test func describesTheTargetForHolo() {
        #expect(HoloTarget.describe(nil, "  ", "Save\n button") == "Save button")
        #expect(HoloTarget.describe(nil, "") == nil)
        #expect(HoloTarget.pressed("Save", role: "button", near: "Draft") == "Save button next to Draft")
        #expect(HoloTarget.pressed("Save button", role: "button", near: nil) == "Save button")
        #expect(HoloTarget.describe(String(repeating: "x", count: 400))?.count == HoloTarget.maxLength)
    }

    @Test func anUnreadableScreenshotIsNeverPassedOn() throws {
        struct Failed: Error {}
        let image = try #require(Self.image(width: 40, height: 40))
        #expect(throws: Failed.self) { try PrivacyRedactor.maskedOrThrow(image) { throw Failed() } }
        var tries = 0
        let second = try PrivacyRedactor.maskedOrThrow(image, extraBlockedRects: [CGRect(x: 0, y: 0, width: 10, height: 10)]) {
            tries += 1
            if tries == 1 { throw Failed() }
            return []
        }
        #expect(tries == 2 && second.redactedCount == 1 && second.image !== image)
    }

    private static func image(width: Int, height: Int) -> CGImage? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
    }
}
