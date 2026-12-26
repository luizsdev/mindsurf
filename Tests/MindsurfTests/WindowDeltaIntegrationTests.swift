import AppKit
import CoreGraphics
import CoreVideo
import Foundation
import Testing
@testable import JarvisCore

struct WindowDeltaIntegrationTests {
    private func makeBGRA(
        width: Int,
        height: Int,
        background: (r: UInt8, g: UInt8, b: UInt8) = (24, 24, 28),
        rects: [(CGRect, UInt8, UInt8, UInt8)] = []
    ) -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pb
        )
        precondition(status == kCVReturnSuccess, "CVPixelBufferCreate failed")
        let buffer = pb!
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            let row = y * stride
            for x in 0..<width {
                let o = row + x * 4
                base[o] = background.b
                base[o + 1] = background.g
                base[o + 2] = background.r
                base[o + 3] = 255
            }
        }
        for (rect, r, g, b) in rects {
            let x0 = max(0, Int(rect.minX)), x1 = min(width, Int(rect.maxX))
            let y0 = max(0, Int(rect.minY)), y1 = min(height, Int(rect.maxY))
            guard x1 > x0, y1 > y0 else { continue }
            for y in y0..<y1 {
                let row = y * stride
                for x in x0..<x1 {
                    let o = row + x * 4
                    base[o] = b
                    base[o + 1] = g
                    base[o + 2] = r
                    base[o + 3] = 255
                }
            }
        }
        return buffer
    }

    private func makeTextBGRA(width: Int, height: Int, lines: [(String, CGRect)]) -> CVPixelBuffer {
        let buffer = makeBGRA(width: width, height: height, background: (250, 250, 252))
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let base = CVPixelBufferGetBaseAddress(buffer)!
        let ctx = CGContext(
            data: base,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: stride,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )!
        let graphics = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        let font = NSFont.systemFont(ofSize: 22, weight: .semibold)
        for (text, topLeftRect) in lines {
            // Convert top-left rect into AppKit bottom-left drawing coords
            let drawRect = NSRect(
                x: topLeftRect.minX,
                y: CGFloat(height) - topLeftRect.maxY,
                width: topLeftRect.width,
                height: topLeftRect.height
            )
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.black
            ]
            NSString(string: text).draw(in: drawRect, withAttributes: attrs)
        }
        NSGraphicsContext.restoreGraphicsState()
        return buffer
    }

    private func scalarWindowPixels(from buffer: CVPixelBuffer, rect: CGRect, displayBounds: CGRect) -> WindowPixels {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let pw = CVPixelBufferGetWidth(buffer), ph = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let area = displayBounds.intersection(rect)
        let sx = CGFloat(pw) / displayBounds.width, sy = CGFloat(ph) / displayBounds.height
        let x0 = Int((area.minX - displayBounds.minX) * sx), x1 = Int((area.maxX - displayBounds.minX) * sx)
        let y0 = Int((area.minY - displayBounds.minY) * sy), y1 = Int((area.maxY - displayBounds.minY) * sy)
        var luma = [UInt8]()
        luma.reserveCapacity((x1 - x0) * (y1 - y0))
        for y in y0..<y1 {
            for x in x0..<x1 {
                let o = y * stride + x * 4
                luma.append(UInt8((29 &* UInt32(bytes[o]) &+ 150 &* UInt32(bytes[o &+ 1]) &+ 77 &* UInt32(bytes[o &+ 2])) >> 8))
            }
        }
        return WindowPixels(frame: area, width: x1 - x0, height: y1 - y0, luma: luma)
    }

    @Test func featureFlagDefaultsOnWithReversibleRollback() {
        let previous = VisualEvidenceConfig.isWindowDeltaEnabled
        defer { VisualEvidenceConfig.setEnabled(previous) }
        #expect(VisualEvidenceConfig.useWindowDeltaByDefault)
        VisualEvidenceConfig.setEnabled(false)
        #expect(!VisualEvidenceConfig.isWindowDeltaEnabled)
        VisualEvidenceConfig.setEnabled(true)
        #expect(VisualEvidenceConfig.isWindowDeltaEnabled)
    }

    @Test func filtersBrowserVideoAnimationAndDetectsRealClickAlongsideIt() throws {
        let adapter = WindowDeltaAdapter()
        let bounds = CGRect(x: 0, y: 0, width: 640, height: 400)
        let videoArea = CGRect(x: 40, y: 40, width: 120, height: 80)
        let badgeArea = CGRect(x: 420, y: 260, width: 40, height: 22)

        let pbEarlier = makeBGRA(width: 640, height: 400, rects: [(videoArea, 60, 60, 60)])
        let pbBefore = makeBGRA(width: 640, height: 400, rects: [(videoArea, 200, 200, 200)])
        let pbVideoOnly = makeBGRA(width: 640, height: 400, rects: [(videoArea, 110, 110, 110)])
        let pbVideoPlusClick = makeBGRA(width: 640, height: 400, rects: [(videoArea, 110, 110, 110), (badgeArea, 240, 240, 240)])

        let sEarlier = try #require(adapter.snapshot(pixelBuffer: pbEarlier, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0.0))
        let sBefore = try #require(adapter.snapshot(pixelBuffer: pbBefore, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0.2))
        let sVideoOnly = try #require(adapter.snapshot(pixelBuffer: pbVideoOnly, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0.4))
        let sVideoPlusClick = try #require(adapter.snapshot(pixelBuffer: pbVideoPlusClick, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0.4))

        let missed = adapter.evaluate(
            before: sBefore, after: sVideoOnly, clickGlobal: CGPoint(x: 200, y: 270), earlier: sEarlier
        )
        #expect(missed.temporal)
        #expect(missed.verdict == .unstableOnly)
        #expect(!missed.hasRelevantProgress)
        #expect(missed.unstableCount >= 1)

        let valid = adapter.evaluate(
            before: sBefore, after: sVideoPlusClick, clickGlobal: CGPoint(x: 200, y: 270), earlier: sEarlier
        )
        #expect(valid.verdict == .progressed)
        #expect(valid.hasRelevantProgress)
        #expect(valid.candidateCount >= 1)
        #expect(valid.unstableCount >= 1)
    }

    @Test func cropsRetinaWindowAndMapsCandidateGlobalCoordinates() throws {
        let adapter = WindowDeltaAdapter()
        // 2x Retina display 800x600 logical (1600x1200 px), window at logical (200, 100, 300, 200)
        let displayBounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        let winFrame = CGRect(x: 200, y: 100, width: 300, height: 200)
        // Display digit inside window at pixel (520, 260, 40, 32) -> logical (260, 130, 20, 16)
        let digitPx = CGRect(x: 520, y: 260, width: 40, height: 32)

        let pbBefore = makeBGRA(width: 1600, height: 1200)
        let pbAfter = makeBGRA(width: 1600, height: 1200, rects: [(digitPx, 240, 240, 240)])
        let sBefore = try #require(adapter.snapshot(pixelBuffer: pbBefore, displayLogicalBounds: displayBounds, windowFrame: winFrame, capturedAt: 1.0))
        let sAfter = try #require(adapter.snapshot(pixelBuffer: pbAfter, displayLogicalBounds: displayBounds, windowFrame: winFrame, capturedAt: 1.2))

        #expect(sBefore.scale == 2)
        #expect(sBefore.width == 600 && sBefore.height == 400)
        let report = adapter.evaluate(before: sBefore, after: sAfter, clickGlobal: CGPoint(x: 350, y: 260))
        #expect(report.verdict == .progressed)
        let hit = try #require(report.candidateGlobalRects.first)
        #expect(abs(hit.minX - 260) <= 2 && abs(hit.minY - 130) <= 2)
    }

    @Test func distinguishesWideHoverFromToggleAndInlineCounter() throws {
        let adapter = WindowDeltaAdapter()
        let bounds = CGRect(x: 0, y: 0, width: 700, height: 300)
        let click = CGPoint(x: 200, y: 100)

        let pbBase = makeBGRA(width: 700, height: 300)
        let pbWideHover = makeBGRA(width: 700, height: 300, rects: [(CGRect(x: 20, y: 82, width: 600, height: 36), 120, 120, 130)])
        let pbToggle = makeBGRA(width: 700, height: 300, rects: [(CGRect(x: 170, y: 86, width: 60, height: 28), 220, 220, 220)])
        let pbCounter = makeBGRA(width: 700, height: 300, rects: [(CGRect(x: 300, y: 92, width: 22, height: 18), 220, 220, 220)])

        let sBase = try #require(adapter.snapshot(pixelBuffer: pbBase, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0))
        let sHover = try #require(adapter.snapshot(pixelBuffer: pbWideHover, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0.2))
        let sToggle = try #require(adapter.snapshot(pixelBuffer: pbToggle, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0.2))
        let sCounter = try #require(adapter.snapshot(pixelBuffer: pbCounter, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0.2))

        let hoverRep = adapter.evaluate(before: sBase, after: sHover, clickGlobal: click)
        #expect(hoverRep.hoverCount >= 1)
        #expect(!hoverRep.hasRelevantProgress)

        let toggleRep = adapter.evaluate(before: sBase, after: sToggle, clickGlobal: click, isToggle: true)
        #expect(toggleRep.verdict == .progressed)

        let counterRep = adapter.evaluate(before: sBase, after: sCounter, clickGlobal: click)
        #expect(counterRep.verdict == .progressed)
    }

    @Test func rejectsCursorAndCaretAndHandlesWholeWindowScroll() throws {
        let adapter = WindowDeltaAdapter()
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        let pbBase = makeBGRA(width: 400, height: 300)
        let pbCursor = makeBGRA(width: 400, height: 300, rects: [(CGRect(x: 80, y: 80, width: 14, height: 20), 220, 220, 220)])
        let pbCaret = makeBGRA(width: 400, height: 300, rects: [(CGRect(x: 200, y: 120, width: 2, height: 20), 240, 240, 240)])

        // Checkerboard forces >8192 connected components -> .wholeWindowChanged (never throws)
        var checkerRects: [(CGRect, UInt8, UInt8, UInt8)] = []
        for y in stride(from: 0, to: 260, by: 2) {
            for x in stride(from: 0, to: 260, by: 2) {
                checkerRects.append((CGRect(x: x, y: y, width: 1, height: 1), 240, 240, 240))
            }
        }
        let pbDense = makeBGRA(width: 400, height: 300, rects: checkerRects)

        let sBase = try #require(adapter.snapshot(pixelBuffer: pbBase, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0))
        let sCursor = try #require(adapter.snapshot(pixelBuffer: pbCursor, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0.2))
        let sCaret = try #require(adapter.snapshot(pixelBuffer: pbCaret, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0.2))
        let sDense = try #require(adapter.snapshot(pixelBuffer: pbDense, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0.2))

        #expect(!adapter.evaluate(before: sBase, after: sCursor, clickGlobal: CGPoint(x: 300, y: 200), oldCursorGlobal: CGPoint(x: 86, y: 88)).hasRelevantProgress)
        #expect(!adapter.evaluate(before: sBase, after: sCaret, clickGlobal: CGPoint(x: 50, y: 50)).hasRelevantProgress)
        #expect(adapter.evaluate(before: sBase, after: sDense, clickGlobal: CGPoint(x: 50, y: 50)).verdict == .wholeWindowChanged)
    }

    @Test func ocrDistinguishesConfirmationFromUnrelatedInPageReminder() throws {
        let adapter = WindowDeltaAdapter()
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 220)
        let savedArea = CGRect(x: 40, y: 40, width: 320, height: 50)
        let reminderArea = CGRect(x: 40, y: 120, width: 380, height: 50)

        let pbBefore = makeTextBGRA(width: 600, height: 220, lines: [])
        let pbAfter = makeTextBGRA(width: 600, height: 220, lines: [
            ("Saved successfully", savedArea),
            ("Reminder: meeting in 5m", reminderArea)
        ])

        let sBefore = try #require(adapter.snapshot(pixelBuffer: pbBefore, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0))
        let sAfter = try #require(adapter.snapshot(pixelBuffer: pbAfter, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0.3))

        #expect(adapter.confirmsExpectedText("Saved", in: savedArea, before: sBefore, after: sAfter, clickGlobal: CGPoint(x: 500, y: 180)))
        #expect(!adapter.confirmsExpectedText("Saved", in: reminderArea, before: sBefore, after: sAfter, clickGlobal: CGPoint(x: 500, y: 180)))
    }

    @Test func unprovenSendRemainsBlockedRegardlessOfVisualState() {
        var guardState = LiveGuard(strict: true, command: "send the message")
        guardState.rememberSend(pid: 42, point: CGPoint(x: 200, y: 200))
        let isBlocked = guardState.blockRepeat(pid: 42, point: CGPoint(x: 200, y: 200))
        #expect(isBlocked)
    }

    @Test func automaticAndSwiftBackendsAgreeOnFixtures() throws {
        let autoAdapter = WindowDeltaAdapter(forcedBackend: .automatic)
        let swiftAdapter = WindowDeltaAdapter(forcedBackend: .swift)
        let bounds = CGRect(x: 0, y: 0, width: 640, height: 400)
        let videoArea = CGRect(x: 40, y: 40, width: 120, height: 80)
        let badgeArea = CGRect(x: 420, y: 260, width: 40, height: 22)
        let hoverBar = CGRect(x: 20, y: 82, width: 600, height: 36)

        let pbEarlier = makeBGRA(width: 640, height: 400, rects: [(videoArea, 60, 60, 60)])
        let pbBefore = makeBGRA(width: 640, height: 400, rects: [(videoArea, 200, 200, 200)])
        let pbVideoPlus = makeBGRA(width: 640, height: 400, rects: [(videoArea, 110, 110, 110), (badgeArea, 240, 240, 240)])
        let pbHover = makeBGRA(width: 640, height: 400, rects: [(videoArea, 200, 200, 200), (hoverBar, 120, 120, 130)])

        let sEarlier = try #require(autoAdapter.snapshot(pixelBuffer: pbEarlier, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0))
        let sBefore = try #require(autoAdapter.snapshot(pixelBuffer: pbBefore, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0.2))
        let sVideoPlus = try #require(autoAdapter.snapshot(pixelBuffer: pbVideoPlus, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0.4))
        let sHover = try #require(autoAdapter.snapshot(pixelBuffer: pbHover, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0.4))

        let autoVid = autoAdapter.evaluate(before: sBefore, after: sVideoPlus, clickGlobal: CGPoint(x: 200, y: 270), earlier: sEarlier)
        let swiftVid = swiftAdapter.evaluate(before: sBefore, after: sVideoPlus, clickGlobal: CGPoint(x: 200, y: 270), earlier: sEarlier)
        #expect(autoVid.backend == "blood" || autoVid.backend == "swift")
        #expect(swiftVid.backend == "swift")
        #expect(autoVid.verdict == swiftVid.verdict)
        #expect(autoVid.candidateCount == swiftVid.candidateCount)
        #expect(autoVid.unstableCount == swiftVid.unstableCount)
        #expect(autoVid.candidateGlobalRects == swiftVid.candidateGlobalRects)

        let autoHov = autoAdapter.evaluate(before: sBefore, after: sHover, clickGlobal: CGPoint(x: 200, y: 100), earlier: sEarlier)
        let swiftHov = swiftAdapter.evaluate(before: sBefore, after: sHover, clickGlobal: CGPoint(x: 200, y: 100), earlier: sEarlier)
        #expect(autoHov.verdict == swiftHov.verdict)
        #expect(autoHov.hoverCount == swiftHov.hoverCount)
    }

    @Test func lightweightDebugTimingCheck() throws {
        // Full 1920x1080 & 3024x1964 Release (-O) benchmark lives in `--agent-test-windowdelta-check`.
        let adapter = WindowDeltaAdapter()
        let bounds = CGRect(x: 0, y: 0, width: 640, height: 400)
        let pbEarlier = makeBGRA(width: 640, height: 400)
        let pbBefore = makeBGRA(width: 640, height: 400)
        let pbAfter = makeBGRA(width: 640, height: 400, rects: [(CGRect(x: 320, y: 200, width: 160, height: 24), 240, 240, 240)])
        let sEarlier = try #require(adapter.snapshot(pixelBuffer: pbEarlier, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0))
        let sBefore = try #require(adapter.snapshot(pixelBuffer: pbBefore, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0.2))
        let sAfter = try #require(adapter.snapshot(pixelBuffer: pbAfter, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0.4))
        let report = adapter.evaluate(before: sBefore, after: sAfter, clickGlobal: CGPoint(x: 100, y: 100), earlier: sEarlier)
        #expect(report.verdict == .progressed)
        print("WindowDelta active backend (Debug): \(report.backend)")
    }
}
