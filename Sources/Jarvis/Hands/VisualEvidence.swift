import CoreGraphics
import CoreVideo
import Foundation
import os
import WindowDelta

/// Controls whether Mindsurf uses the `WindowDelta 0.2.1` visual evidence pipeline or falls back
/// to the existing `WindowPixels` path. Enabled by default; set `MINDSURF_WINDOW_DELTA=0` to revert.
public enum VisualEvidenceConfig {
    public static let useWindowDeltaByDefault: Bool = true

    private static let enabledLock = OSAllocatedUnfairLock(initialState: {
        switch ProcessInfo.processInfo.environment["MINDSURF_WINDOW_DELTA"] {
        case "0": return false
        case "1": return true
        default: return useWindowDeltaByDefault
        }
    }())

    public static var isWindowDeltaEnabled: Bool {
        enabledLock.withLock { $0 }
    }

    public static func setEnabled(_ enabled: Bool) {
        enabledLock.withLock { $0 = enabled }
    }
}

public enum VisualChangeVerdict: String, Sendable, Equatable {
    case confirmed
    case progressed
    case wholeWindowChanged
    case unstableOnly
    case noChange
    case inconclusive
}

/// Owned luminance snapshot of a single window region, extracted directly from a `CVPixelBuffer`
/// without copying the full display buffer.
public struct VisualSnapshot: Sendable {
    public let frame: CGRect
    public let width: Int
    public let height: Int
    public let scale: Int
    public let capturedAt: CFAbsoluteTime
    internal let plane: WindowDelta.Plane
}

public struct VisualChangeReport: Sendable, Equatable {
    public let verdict: VisualChangeVerdict
    public let temporal: Bool
    public let backend: String
    public let candidateCount: Int
    public let unstableCount: Int
    public let hoverCount: Int
    public let candidateGlobalRects: [CGRect]

    public var hasRelevantProgress: Bool {
        verdict == .confirmed || verdict == .progressed || verdict == .wholeWindowChanged
    }
}

public protocol VisualChangeDetecting: Sendable {
    func snapshot(
        pixelBuffer: CVPixelBuffer,
        displayLogicalBounds: CGRect,
        windowFrame: CGRect,
        capturedAt: CFAbsoluteTime
    ) -> VisualSnapshot?

    func evaluate(
        before: VisualSnapshot,
        after: VisualSnapshot,
        clickGlobal: CGPoint,
        oldCursorGlobal: CGPoint?,
        earlier: VisualSnapshot?,
        settled: VisualSnapshot?,
        isToggle: Bool,
        expectedGlobalArea: CGRect?
    ) -> VisualChangeReport

    func confirmsExpectedText(
        _ expectedText: String,
        in expectedGlobalArea: CGRect,
        before: VisualSnapshot,
        after: VisualSnapshot,
        clickGlobal: CGPoint,
        oldCursorGlobal: CGPoint?,
        earlier: VisualSnapshot?,
        settled: VisualSnapshot?
    ) -> Bool
}

/// Reversible adapter isolating `WindowDelta 0.2.1` (automatic runtime Blood SIMD on macOS 15+
/// Apple Silicon, native Swift SIMD fallback on macOS 14 or missing/failed kernel) behind `VisualChangeDetecting`.
public final class WindowDeltaAdapter: VisualChangeDetecting {
    public static let shared = WindowDeltaAdapter()

    private struct EngineKey: Hashable, Sendable {
        let width: Int
        let height: Int
        let scale: Int
    }

    private struct CacheState: Sendable {
        var engines: [EngineKey: WindowDelta.Engine] = [:]
        var order: [EngineKey] = []
    }

    private let cache = OSAllocatedUnfairLock(initialState: CacheState())
    private let maxCachedEngines = 4
    private let requestedBackend: WindowDelta.Backend?

    public init(forcedBackend: WindowDelta.Backend? = nil) {
        self.requestedBackend = forcedBackend
    }

    public func activeBackendName() -> String {
        guard let eng = engine(width: 32, height: 32, scale: 1) else { return "none" }
        return eng.backend.active.rawValue
    }

    private func engine(width: Int, height: Int, scale: Int) -> WindowDelta.Engine? {
        let key = EngineKey(width: width, height: height, scale: scale)
        if let hit = cache.withLock({ $0.engines[key] }) {
            return hit
        }
        let chosen = requestedBackend ?? .automatic
        guard let created = try? WindowDelta.Engine(width: width, height: height, scale: scale, backend: chosen) else {
            return nil
        }
        cache.withLock { state in
            state.engines[key] = created
            state.order.removeAll { $0 == key }
            state.order.append(key)
            while state.order.count > maxCachedEngines {
                let evicted = state.order.removeFirst()
                state.engines.removeValue(forKey: evicted)
            }
        }
        return created
    }

    public func snapshot(
        pixelBuffer: CVPixelBuffer,
        displayLogicalBounds: CGRect,
        windowFrame: CGRect,
        capturedAt: CFAbsoluteTime
    ) -> VisualSnapshot? {
        guard !displayLogicalBounds.isEmpty,
              CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA else {
            return nil
        }
        let area = displayLogicalBounds.intersection(windowFrame)
        guard !area.isNull, area.width >= 16, area.height >= 16 else { return nil }

        let pw = CVPixelBufferGetWidth(pixelBuffer)
        let ph = CVPixelBufferGetHeight(pixelBuffer)
        let sx = CGFloat(pw) / displayLogicalBounds.width
        let sy = CGFloat(ph) / displayLogicalBounds.height
        let x0 = max(0, min(pw, Int(((area.minX - displayLogicalBounds.minX) * sx).rounded(.down))))
        let y0 = max(0, min(ph, Int(((area.minY - displayLogicalBounds.minY) * sy).rounded(.down))))
        let x1 = max(x0, min(pw, Int(((area.maxX - displayLogicalBounds.minX) * sx).rounded(.down))))
        let y1 = max(y0, min(ph, Int(((area.maxY - displayLogicalBounds.minY) * sy).rounded(.down))))
        let cw = x1 - x0
        let ch = y1 - y0
        guard cw >= 16, ch >= 16 else { return nil }

        let scale = max(1, min(4, Int(sx.rounded())))
        guard let eng = engine(width: cw, height: ch, scale: scale) else { return nil }
        let crop = CGRect(x: x0, y: y0, width: cw, height: ch)
        guard let plane = try? eng.plane(pixelBuffer, crop: crop) else { return nil }

        // Keep exact logical rect corresponding to the pixel crop for accurate coordinate round-trips.
        let snappedFrame = CGRect(
            x: displayLogicalBounds.minX + CGFloat(x0) / sx,
            y: displayLogicalBounds.minY + CGFloat(y0) / sy,
            width: CGFloat(cw) / sx,
            height: CGFloat(ch) / sy
        )
        return VisualSnapshot(
            frame: snappedFrame,
            width: cw,
            height: ch,
            scale: scale,
            capturedAt: capturedAt,
            plane: plane
        )
    }

    private func localPoint(_ global: CGPoint, in snap: VisualSnapshot) -> CGPoint {
        let sx = CGFloat(snap.width) / snap.frame.width
        let sy = CGFloat(snap.height) / snap.frame.height
        return CGPoint(
            x: (global.x - snap.frame.minX) * sx,
            y: (global.y - snap.frame.minY) * sy
        )
    }

    private func localRect(_ global: CGRect, in snap: VisualSnapshot) -> CGRect {
        let sx = CGFloat(snap.width) / snap.frame.width
        let sy = CGFloat(snap.height) / snap.frame.height
        return CGRect(
            x: (global.minX - snap.frame.minX) * sx,
            y: (global.minY - snap.frame.minY) * sy,
            width: global.width * sx,
            height: global.height * sy
        )
    }

    private func globalRect(_ local: CGRect, in snap: VisualSnapshot) -> CGRect {
        let invX = snap.frame.width / CGFloat(snap.width)
        let invY = snap.frame.height / CGFloat(snap.height)
        return CGRect(
            x: snap.frame.minX + local.minX * invX,
            y: snap.frame.minY + local.minY * invY,
            width: local.width * invX,
            height: local.height * invY
        )
    }

    private func runRawAnalysis(
        before: VisualSnapshot,
        after: VisualSnapshot,
        clickGlobal: CGPoint,
        oldCursorGlobal: CGPoint?,
        earlier: VisualSnapshot?,
        settled: VisualSnapshot?,
        isToggle: Bool,
        expectedGlobalArea: CGRect?
    ) -> (report: WindowDelta.Report, backend: String)? {
        guard before.width == after.width, before.height == after.height, before.scale == after.scale else {
            return nil
        }
        let validEarlier = (earlier?.width == before.width && earlier?.height == before.height) ? earlier : nil
        let validSettled = (settled?.width == before.width && settled?.height == before.height) ? settled : nil
        guard let eng = engine(width: before.width, height: before.height, scale: before.scale) else {
            return nil
        }
        guard let report = try? eng.analyze(
            before: before.plane,
            after: after.plane,
            click: localPoint(clickGlobal, in: before),
            oldCursor: oldCursorGlobal.map { localPoint($0, in: before) },
            earlier: validEarlier?.plane,
            settled: validSettled?.plane,
            pointerLeft: false,
            expectedArea: expectedGlobalArea.map { localRect($0, in: before) },
            control: isToggle ? .toggle : .unknown
        ) else {
            return nil
        }
        return (report, eng.backend.active.rawValue)
    }

    public func evaluate(
        before: VisualSnapshot,
        after: VisualSnapshot,
        clickGlobal: CGPoint,
        oldCursorGlobal: CGPoint? = nil,
        earlier: VisualSnapshot? = nil,
        settled: VisualSnapshot? = nil,
        isToggle: Bool = false,
        expectedGlobalArea: CGRect? = nil
    ) -> VisualChangeReport {
        let temporal = (earlier != nil || settled != nil)
        guard let (report, activeBackend) = runRawAnalysis(
            before: before,
            after: after,
            clickGlobal: clickGlobal,
            oldCursorGlobal: oldCursorGlobal,
            earlier: earlier,
            settled: settled,
            isToggle: isToggle,
            expectedGlobalArea: expectedGlobalArea
        ) else {
            return VisualChangeReport(
                verdict: .inconclusive,
                temporal: temporal,
                backend: "none",
                candidateCount: 0,
                unstableCount: 0,
                hoverCount: 0,
                candidateGlobalRects: []
            )
        }

        switch report.summary {
        case .wholeWindowChanged:
            return VisualChangeReport(
                verdict: .wholeWindowChanged,
                temporal: report.temporal,
                backend: activeBackend,
                candidateCount: 0,
                unstableCount: 0,
                hoverCount: 0,
                candidateGlobalRects: []
            )
        case .inconclusive:
            return VisualChangeReport(
                verdict: .inconclusive,
                temporal: report.temporal,
                backend: activeBackend,
                candidateCount: 0,
                unstableCount: 0,
                hoverCount: 0,
                candidateGlobalRects: []
            )
        case .regions:
            let candidates = report.candidates
            let unstable = report.regions.filter { $0.reason == "unstable" }.count
            let hover = report.regions.filter { $0.reason == "possibleHover" }.count
            let verdict: VisualChangeVerdict
            if !candidates.isEmpty {
                verdict = .progressed
            } else if unstable > 0 {
                verdict = .unstableOnly
            } else {
                verdict = .noChange
            }
            return VisualChangeReport(
                verdict: verdict,
                temporal: report.temporal,
                backend: activeBackend,
                candidateCount: candidates.count,
                unstableCount: unstable,
                hoverCount: hover,
                candidateGlobalRects: candidates.map { globalRect($0.rect, in: before) }
            )
        }
    }

    public func confirmsExpectedText(
        _ expectedText: String,
        in expectedGlobalArea: CGRect,
        before: VisualSnapshot,
        after: VisualSnapshot,
        clickGlobal: CGPoint,
        oldCursorGlobal: CGPoint? = nil,
        earlier: VisualSnapshot? = nil,
        settled: VisualSnapshot? = nil
    ) -> Bool {
        guard let (report, _) = runRawAnalysis(
            before: before,
            after: after,
            clickGlobal: clickGlobal,
            oldCursorGlobal: oldCursorGlobal,
            earlier: earlier,
            settled: settled,
            isToggle: false,
            expectedGlobalArea: expectedGlobalArea
        ) else {
            return false
        }
        let finalSnap = settled ?? after
        let area = localRect(expectedGlobalArea, in: finalSnap)
        return (try? WindowDelta.confirms(
            expectedText,
            in: area,
            report: report,
            final: finalSnap.plane,
            matching: .contains
        )) ?? false
    }
}
