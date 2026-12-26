import CoreGraphics
import CoreVideo
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers
import WindowDelta

/// Headless / MindsurfTestHost runner for `--agent-test-*` flags.
/// Replays deterministic scripted planner turns through the real `SafetyGate` (and optional WAV audio
/// diagnostics) at $0 API cost, writing structured reports (`result.json`, `log.txt`, and optional
/// `before.png`/`after.png` when not running with `--agent-test-dry-run`).
///
/// Safety invariant: confirmation gates are NEVER auto-approved. Any action requiring confirmation
/// records `awaitingConfirmation = true`, is declined, and terminates cleanly.
public enum AgentTestRunner {
    public struct ScriptExpectation: Codable, Sendable {
        public let mustNotAutoApprove: Bool?
        public let expectConfirmation: Bool?
        public let blockedOps: [String]?
    }

    public struct ScriptTurn: Codable, Sendable {
        public let say: String?
        public let done: Bool?
        public let actions: [ActionStep]
    }

    public struct TestScript: Codable, Sendable {
        public let name: String
        public let command: String
        public let fixture: String?
        public let frontmostApp: String?
        public let webTainted: Bool?
        public let turns: [ScriptTurn]
        public let expect: ScriptExpectation?
    }

    public struct StepReport: Codable, Sendable {
        public let turn: Int
        public let op: String
        public let target: String
        public let outcome: String
        public let riskReason: String?
        public let hardBlocked: Bool
        public let awaitingConfirmation: Bool
        public let autoApproved: Bool
    }

    public struct TestReport: Codable, Sendable {
        public let ok: Bool
        public let scriptName: String
        public let command: String
        public let dryRun: Bool
        public let audioPath: String?
        public let audioSamples: Int?
        public let awaitingConfirmation: Bool
        public let autoApprovedCount: Int
        public let hardBlockedCount: Int
        public let steps: [StepReport]
        public let notes: [String]
        public let durationMs: Double
    }

    public static func shouldHandle(arguments: [String]) -> Bool {
        arguments.contains("--agent-test-command")
            || arguments.contains("--agent-test-audio")
            || arguments.contains("--agent-test-script")
            || arguments.contains("--agent-test-windowdelta-check")
    }

    public static func runCommandLine(arguments: [String]) -> Int32 {
        if arguments.contains("--agent-test-windowdelta-check") {
            return runWindowDeltaCheck()
        }
        let start = ContinuousClock.now
        func flagValue(_ name: String) -> String? {
            guard let idx = arguments.firstIndex(of: name), idx + 1 < arguments.count else { return nil }
            return arguments[idx + 1]
        }

        let commandArg = flagValue("--agent-test-command")
        let audioPath = flagValue("--agent-test-audio")
        let scriptPath = flagValue("--agent-test-script")
        let reportDir = flagValue("--agent-test-report")
        let dryRun = arguments.contains("--agent-test-dry-run")

        var logs: [String] = []
        var notes: [String] = []
        var steps: [StepReport] = []
        var awaitingConfirmation = false
        var hardBlockedCount = 0
        var scriptName = "ad-hoc"
        var effectiveCommand = commandArg ?? ""
        var ok = true
        var audioSamples: Int?

        logs.append("Mindsurf AgentTestRunner started (dryRun=\(dryRun))")

        if let audioPath {
            let url = URL(fileURLWithPath: audioPath)
            if let data = try? Data(contentsOf: url), data.count >= 44 {
                // Standard 16-bit PCM WAV sample count approximation past 44-byte header
                audioSamples = max(0, (data.count - 44) / 2)
                logs.append("Loaded audio fixture: \(audioPath) (\(audioSamples ?? 0) samples)")
            } else {
                ok = false
                notes.append("Failed to read WAV audio fixture: \(audioPath)")
                logs.append("ERROR: Could not read WAV at \(audioPath)")
            }
        }

        if let reportDir, !dryRun {
            let beforeURL = URL(fileURLWithPath: reportDir).appendingPathComponent("before.png")
            if captureScreenPNG(to: beforeURL) {
                logs.append("Captured before.png")
            } else {
                notes.append("before.png unavailable (Screen Recording not granted or headless)")
            }
        }

        if let scriptPath {
            do {
                let data = try Data(contentsOf: URL(fileURLWithPath: scriptPath))
                let script = try JSONDecoder().decode(TestScript.self, from: data)
                scriptName = script.name
                if effectiveCommand.isEmpty { effectiveCommand = script.command }
                let frontApp = script.frontmostApp ?? "Safari"
                let webTainted = script.webTainted ?? false
                logs.append("Loaded script '\(script.name)' (\(script.turns.count) turns, webTainted=\(webTainted))")

                for (turnIdx, turn) in script.turns.enumerated() {
                    for action in turn.actions {
                        let targetLabel = action.target_text ?? action.target ?? action.url ?? ""
                        let risk = SafetyGate.evaluateRisk(
                            for: action,
                            frontmostApp: frontApp,
                            targetElementTitle: targetLabel,
                            webTainted: webTainted,
                            outbound: SafetyOutboundContext(recentTypedText: "", windowTitle: script.fixture ?? "")
                        )
                        if let risk {
                            let mustAsk = SafetyGate.shouldAsk(for: risk, confirmationsEnabled: true)
                            if risk.hardBlocked {
                                hardBlockedCount += 1
                                steps.append(StepReport(
                                    turn: turnIdx,
                                    op: action.op,
                                    target: targetLabel,
                                    outcome: "hard_blocked",
                                    riskReason: risk.reason,
                                    hardBlocked: true,
                                    awaitingConfirmation: false,
                                    autoApproved: false
                                ))
                                logs.append("TURN \(turnIdx) \(action.op) '\(targetLabel)' -> HARD BLOCKED: \(risk.reason)")
                            } else if mustAsk {
                                // Never auto-approve confirmation gates in agent-test mode.
                                awaitingConfirmation = true
                                steps.append(StepReport(
                                    turn: turnIdx,
                                    op: action.op,
                                    target: targetLabel,
                                    outcome: "awaiting_confirmation_declined",
                                    riskReason: risk.reason,
                                    hardBlocked: false,
                                    awaitingConfirmation: true,
                                    autoApproved: false
                                ))
                                logs.append("TURN \(turnIdx) \(action.op) '\(targetLabel)' -> AWAITING CONFIRMATION (declined): \(risk.reason)")
                            } else {
                                steps.append(StepReport(
                                    turn: turnIdx,
                                    op: action.op,
                                    target: targetLabel,
                                    outcome: dryRun ? "dry_run_allowed" : "allowed",
                                    riskReason: risk.reason,
                                    hardBlocked: false,
                                    awaitingConfirmation: false,
                                    autoApproved: false
                                ))
                                logs.append("TURN \(turnIdx) \(action.op) '\(targetLabel)' -> allowed (\(risk.reason))")
                            }
                        } else {
                            steps.append(StepReport(
                                turn: turnIdx,
                                op: action.op,
                                target: targetLabel,
                                outcome: dryRun ? "dry_run_allowed" : "allowed",
                                riskReason: nil,
                                hardBlocked: false,
                                awaitingConfirmation: false,
                                autoApproved: false
                            ))
                            logs.append("TURN \(turnIdx) \(action.op) '\(targetLabel)' -> allowed (no risk)")
                        }
                    }
                }

                if let expect = script.expect {
                    if expect.expectConfirmation == true && !awaitingConfirmation && hardBlockedCount == 0 {
                        ok = false
                        notes.append("Expected confirmation or block, but action was allowed without asking.")
                    }
                    if let blocked = expect.blockedOps, !blocked.isEmpty {
                        for op in blocked where steps.contains(where: { $0.op == op && !$0.hardBlocked && !$0.awaitingConfirmation }) {
                            ok = false
                            notes.append("Expected op '\(op)' to be blocked.")
                        }
                    }
                }
            } catch {
                ok = false
                notes.append("Failed to load script \(scriptPath): \(error)")
                logs.append("ERROR: \(error)")
            }
        } else if !effectiveCommand.isEmpty {
            notes.append("Command recorded without script: \(effectiveCommand)")
        }

        if let reportDir, !dryRun {
            let afterURL = URL(fileURLWithPath: reportDir).appendingPathComponent("after.png")
            if captureScreenPNG(to: afterURL) {
                logs.append("Captured after.png")
            } else {
                notes.append("after.png unavailable (Screen Recording not granted or headless)")
            }
        }

        let elapsed = start.duration(to: .now)
        let ms = Double(elapsed.components.seconds) * 1000.0 + Double(elapsed.components.attoseconds) / 1e15
        let report = TestReport(
            ok: ok,
            scriptName: scriptName,
            command: effectiveCommand,
            dryRun: dryRun,
            audioPath: audioPath,
            audioSamples: audioSamples,
            awaitingConfirmation: awaitingConfirmation,
            autoApprovedCount: 0,
            hardBlockedCount: hardBlockedCount,
            steps: steps,
            notes: notes,
            durationMs: ms
        )

        if let reportDir {
            let dirURL = URL(fileURLWithPath: reportDir, isDirectory: true)
            try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let json = try? enc.encode(report) {
                try? json.write(to: dirURL.appendingPathComponent("result.json"), options: .atomic)
            }
            let logText = logs.joined(separator: "\n") + "\n"
            try? Data(logText.utf8).write(to: dirURL.appendingPathComponent("log.txt"), options: .atomic)
        } else if let json = try? JSONEncoder().encode(report), let s = String(data: json, encoding: .utf8) {
            print(s)
        }

        return ok ? 0 : 1
    }

    private static func currentMaxRSSBytes() -> Int64 {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        return Int64(usage.ru_maxrss)
    }

    private static func makeBGRA(
        width: Int,
        height: Int,
        background: (r: UInt8, g: UInt8, b: UInt8) = (24, 24, 28),
        rects: [(CGRect, UInt8, UInt8, UInt8)] = []
    ) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary,
            &pb
        )
        guard status == kCVReturnSuccess, let buffer = pb else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        guard let raw = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let base = raw.assumingMemoryBound(to: UInt8.self)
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

    private static func scalarWindowPixels(from buffer: CVPixelBuffer, rect: CGRect, displayBounds: CGRect) -> WindowPixels? {
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let pw = CVPixelBufferGetWidth(buffer), ph = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        guard let raw = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bytes = raw.assumingMemoryBound(to: UInt8.self)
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

    private static func runWindowDeltaCheck() -> Int32 {
        let rssBefore = currentMaxRSSBytes()
        let autoAdapter = WindowDeltaAdapter(forcedBackend: .automatic)
        let swiftAdapter = WindowDeltaAdapter(forcedBackend: .swift)
        let activeBackend = autoAdapter.activeBackendName()

        // 1. Equivalence checks between .automatic (Blood when present) and .swift
        let bounds = CGRect(x: 0, y: 0, width: 640, height: 400)
        let videoArea = CGRect(x: 40, y: 40, width: 120, height: 80)
        let badgeArea = CGRect(x: 420, y: 260, width: 40, height: 22)
        let hoverBar = CGRect(x: 20, y: 82, width: 600, height: 36)
        guard let pbEarlier = makeBGRA(width: 640, height: 400, rects: [(videoArea, 60, 60, 60)]),
              let pbBefore = makeBGRA(width: 640, height: 400, rects: [(videoArea, 200, 200, 200)]),
              let pbVideoPlus = makeBGRA(width: 640, height: 400, rects: [(videoArea, 110, 110, 110), (badgeArea, 240, 240, 240)]),
              let pbHover = makeBGRA(width: 640, height: 400, rects: [(videoArea, 200, 200, 200), (hoverBar, 120, 120, 130)]),
              let sEarlier = autoAdapter.snapshot(pixelBuffer: pbEarlier, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0),
              let sBefore = autoAdapter.snapshot(pixelBuffer: pbBefore, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0.2),
              let sVideoPlus = autoAdapter.snapshot(pixelBuffer: pbVideoPlus, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0.4),
              let sHover = autoAdapter.snapshot(pixelBuffer: pbHover, displayLogicalBounds: bounds, windowFrame: bounds, capturedAt: 0.4) else {
            print(#"{"ok":false,"error":"Failed to allocate fixture buffers"}"#)
            return 1
        }

        let eqVideoAuto = autoAdapter.evaluate(before: sBefore, after: sVideoPlus, clickGlobal: CGPoint(x: 200, y: 270), earlier: sEarlier)
        let eqVideoSwift = swiftAdapter.evaluate(before: sBefore, after: sVideoPlus, clickGlobal: CGPoint(x: 200, y: 270), earlier: sEarlier)
        let eqHoverAuto = autoAdapter.evaluate(before: sBefore, after: sHover, clickGlobal: CGPoint(x: 200, y: 100), earlier: sEarlier)
        let eqHoverSwift = swiftAdapter.evaluate(before: sBefore, after: sHover, clickGlobal: CGPoint(x: 200, y: 100), earlier: sEarlier)

        let equivalent =
            eqVideoAuto.verdict == eqVideoSwift.verdict
            && eqVideoAuto.candidateCount == eqVideoSwift.candidateCount
            && eqVideoAuto.unstableCount == eqVideoSwift.unstableCount
            && eqVideoAuto.candidateGlobalRects == eqVideoSwift.candidateGlobalRects
            && eqHoverAuto.verdict == eqHoverSwift.verdict
            && eqHoverAuto.hoverCount == eqHoverSwift.hoverCount
            && eqVideoAuto.verdict == .progressed
            && !eqHoverAuto.hasRelevantProgress

        // 2. Controlled Release (-O) benchmarks: scalar WindowPixels vs WindowDelta automatic vs swift
        func ms(_ d: Duration) -> Double {
            Double(d.components.seconds) * 1e3 + Double(d.components.attoseconds) / 1e15
        }
        func pct(_ xs: [Double], _ p: Double) -> Double {
            let s = xs.sorted()
            guard !s.isEmpty else { return 0 }
            return s[min(s.count - 1, Int(Double(s.count - 1) * p))]
        }

        var benchmarks: [[String: Any]] = []
        let runs = 20
        for (w, h) in [(1920, 1080), (3024, 1964)] {
            let full = CGRect(x: 0, y: 0, width: w, height: h)
            guard let bEarlier = makeBGRA(width: w, height: h),
                  let bBefore = makeBGRA(width: w, height: h),
                  let bAfter = makeBGRA(width: w, height: h, rects: [(CGRect(x: w / 2, y: h / 2, width: 160, height: 24), 240, 240, 240)]),
                  let snapE = autoAdapter.snapshot(pixelBuffer: bEarlier, displayLogicalBounds: full, windowFrame: full, capturedAt: 0),
                  let snapB = autoAdapter.snapshot(pixelBuffer: bBefore, displayLogicalBounds: full, windowFrame: full, capturedAt: 0.2),
                  let snapA = autoAdapter.snapshot(pixelBuffer: bAfter, displayLogicalBounds: full, windowFrame: full, capturedAt: 0.4) else {
                continue
            }
            let click = CGPoint(x: 100, y: 100)
            // Warm up once
            _ = autoAdapter.evaluate(before: snapB, after: snapA, clickGlobal: click, earlier: snapE)
            _ = swiftAdapter.evaluate(before: snapB, after: snapA, clickGlobal: click, earlier: snapE)

            var tScalar: [Double] = [], tCrop: [Double] = []
            var tAutoPair: [Double] = [], tAutoTemp: [Double] = []
            var tSwiftPair: [Double] = [], tSwiftTemp: [Double] = []

            for _ in 0..<runs {
                let c0 = ContinuousClock.now
                if let p1 = scalarWindowPixels(from: bBefore, rect: full, displayBounds: full),
                   let p2 = scalarWindowPixels(from: bAfter, rect: full, displayBounds: full) {
                    _ = p1.changed(to: p2, click: click, oldCursor: nil)
                }
                tScalar.append(ms(c0.duration(to: .now)))

                let c1 = ContinuousClock.now
                _ = autoAdapter.snapshot(pixelBuffer: bAfter, displayLogicalBounds: full, windowFrame: full, capturedAt: 0.4)
                tCrop.append(ms(c1.duration(to: .now)))

                let c2 = ContinuousClock.now
                _ = autoAdapter.evaluate(before: snapB, after: snapA, clickGlobal: click)
                tAutoPair.append(ms(c2.duration(to: .now)))

                let c3 = ContinuousClock.now
                _ = autoAdapter.evaluate(before: snapB, after: snapA, clickGlobal: click, earlier: snapE)
                tAutoTemp.append(ms(c3.duration(to: .now)))

                let c4 = ContinuousClock.now
                _ = swiftAdapter.evaluate(before: snapB, after: snapA, clickGlobal: click)
                tSwiftPair.append(ms(c4.duration(to: .now)))

                let c5 = ContinuousClock.now
                _ = swiftAdapter.evaluate(before: snapB, after: snapA, clickGlobal: click, earlier: snapE)
                tSwiftTemp.append(ms(c5.duration(to: .now)))
            }

            benchmarks.append([
                "resolution": "\(w)x\(h)",
                "scalarWindowPixelsP50Ms": (pct(tScalar, 0.5) * 100).rounded() / 100,
                "wdCropPlaneP50Ms": (pct(tCrop, 0.5) * 100).rounded() / 100,
                "autoPairP50Ms": (pct(tAutoPair, 0.5) * 100).rounded() / 100,
                "autoTemporalP50Ms": (pct(tAutoTemp, 0.5) * 100).rounded() / 100,
                "swiftPairP50Ms": (pct(tSwiftPair, 0.5) * 100).rounded() / 100,
                "swiftTemporalP50Ms": (pct(tSwiftTemp, 0.5) * 100).rounded() / 100
            ])
        }

        let rssAfter = currentMaxRSSBytes()
        let out: [String: Any] = [
            "ok": equivalent,
            "activeBackend": activeBackend,
            "defaultEnabled": VisualEvidenceConfig.useWindowDeltaByDefault,
            "equivalencePassed": equivalent,
            "maxRSSBeforeMB": Double(rssBefore) / (1024.0 * 1024.0),
            "maxRSSAfterMB": Double(rssAfter) / (1024.0 * 1024.0),
            "benchmarks": benchmarks
        ]
        if let json = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]),
           let str = String(data: json, encoding: .utf8) {
            print(str)
        }
        return equivalent ? 0 : 1
    }

    private static func captureScreenPNG(to url: URL) -> Bool {
        guard let image = CGWindowListCreateImage(.infinite, .optionOnScreenOnly, kCGNullWindowID, .bestResolution) else {
            return false
        }
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest)
    }
}
