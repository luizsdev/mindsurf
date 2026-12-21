import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import JarvisCore

private let routerWindow = CGRect(x: 0, y: 0, width: 1000, height: 800)

private func routerControls(_ items: [(String, String)]) -> [Swooplet.Control] {
    Swooplet.controls(items.enumerated().map { idx, item in
        AXNodeSnapshot(id: 200 + idx, role: item.0, title: item.1, value: nil,
                       x: 20, y: 20 + idx * 30, w: 80, h: 20, isEnabled: true)
    }, window: routerWindow)
}

extension MindsurfTests {
    @Test func localRouterAcceptsNaturalCommandsAndRejectsVisionOrAmbiguous() {
        for ok in ["Open Word, no, Excel", "Coloca essa janela na esquerda", "Quanto é 15% de 89?", "I need to do some sums", "Click Settings"] {
            #expect(LocalRouter.accepts(ok), "\(ok)")
        }
        for skip in ["", "wait", "stop", "ok", "What is on my screen?", "Summarize this page", "Open A\nthen B",
                     "This week, we launched Scot Eye, a new way of using the computer. Stop."] {
            #expect(!LocalRouter.accepts(skip), "\(skip)")
        }
    }

    @Test func localRouterMatchesControlsExactSubstringAndFuzzy() {
        let list = routerControls([
            ("AXButton", "Settings"),
            ("AXButton", "Maria Silva"),
            ("AXButton", "Bookmarks"),
            ("AXButton", "Delete"),
            ("AXButton", "Delete")
        ])
        #expect(LocalRouter.matchControl("001", in: list)?.node.id == 200)
        #expect(LocalRouter.matchControl("settings", in: list)?.node.id == 200)
        #expect(LocalRouter.matchControl("Book", in: list)?.node.id == 202)
        // Fuzzy Levenshtein <= 2 catches single misheard name
        #expect(LocalRouter.matchControl("Martha Silva", in: list)?.node.id == 201)
        // Duplicate labels never resolve blindly
        #expect(LocalRouter.matchControl("Delete", in: list) == nil)
        #expect(LocalRouter.matchControl("004", in: list) == nil)
    }

    @Test func localRouterParsesDSLAndEnforcesSafetyGuards() {
        let list = routerControls([("AXButton", "Settings"), ("AXButton", "Bookmarks")])

        if case .steps(let s) = LocalRouter.parse("open Calculator", command: "I need to do some sums", controls: list) {
            #expect(s.count == 1 && s[0].op == "open_app" && s[0].target == "Calculator")
        } else { Issue.record("expected open_app Calculator") }
        if case .steps(let s) = LocalRouter.parse("open Excel", command: "Open Word, no, Excel", controls: list) {
            #expect(s.count == 1 && s[0].op == "open_app" && s[0].target == "Excel")
        } else { Issue.record("expected open_app Excel") }
        if case .steps(let s) = LocalRouter.parse("web wikipedia.org", command: "Go to Wikipedia", controls: list) {
            #expect(s.count == 1 && s[0].op == "open_url" && s[0].url == "https://wikipedia.org")
        } else { Issue.record("expected web wikipedia.org") }
        if case .steps(let s) = LocalRouter.parse("search flights to Lisbon", command: "Search flights to Lisbon", controls: list) {
            #expect(s.count == 1 && s[0].op == "open_url" && s[0].url == "https://www.google.com/search?q=flights%20to%20Lisbon")
        } else { Issue.record("expected search url") }
        if case .window(let tile) = LocalRouter.parse("window left", command: "Coloca essa janela na esquerda", controls: list) {
            #expect(tile == .left)
        } else { Issue.record("expected window left") }
        if case .say(let text) = LocalRouter.parse("say 13,35", command: "Quanto é 15% de 89?", controls: list) {
            #expect(text == "13,35")
        } else { Issue.record("expected say 13,35") }
        if case .steps(let s) = LocalRouter.parse("click 001", command: "Click Settings", controls: list) {
            #expect(s.count == 1 && s[0].op == "click" && s[0].id == 200 && s[0].label == "Settings")
        } else { Issue.record("expected click 001") }
        if case .steps(let s) = LocalRouter.parse("scroll down 8", command: "scroll down", controls: list) {
            #expect(s.count == 1 && s[0].op == "scroll" && s[0].dy == -8)
        } else { Issue.record("expected scroll down 8") }
        if case .steps(let s) = LocalRouter.parse("type hello world", command: "type hello world", controls: list) {
            #expect(s.count == 1 && s[0].op == "type_text" && s[0].text == "hello world")
        } else { Issue.record("expected type hello world") }

        func isEscalate(_ outcome: LocalRouter.Outcome) -> Bool {
            if case .escalate = outcome { return true }
            return false
        }
        // Safety & escalation checks
        #expect(isEscalate(LocalRouter.parse("look", command: "click the green button", controls: list)))
        #expect(isEscalate(LocalRouter.parse("none", command: "send Ann the photos", controls: list)))
        #expect(isEscalate(LocalRouter.parse("key close", command: "Don't close the tab", controls: list)))
        #expect(isEscalate(LocalRouter.parse("key return", command: "type hello", controls: list)))
        #expect(isEscalate(LocalRouter.parse("type fabricated secret", command: "type hello", controls: list)))
        #expect(isEscalate(LocalRouter.parse("web javascript:alert(1)", command: "open link", controls: list)))
        #expect(isEscalate(LocalRouter.parse("web file:///etc/passwd", command: "open file", controls: list)))
        #expect(isEscalate(LocalRouter.parse("key ctrl+c", command: "copy that", controls: list)))
        #expect(isEscalate(LocalRouter.parse("unknown action", command: "do stuff", controls: list)))
    }

    @Test func localVisionParsesSafely() {
        #expect(LocalRouter.acceptsVision("Click the green button"))
        #expect(LocalRouter.acceptsVision("O que está escrito aqui?"))
        #expect(!LocalRouter.acceptsVision("Send the email now"))
        #expect(!LocalRouter.acceptsVision("Delete this file"))

        if case .click(let pt) = LocalRouter.parseVision("click 420 310", command: "Click the green button") {
            #expect(pt.x == 420 && pt.y == 310)
        } else { Issue.record("expected vision click") }
        if case .circle(let rect, let label) = LocalRouter.parseVision("circle 100 200 300 350 price", command: "Circle the price") {
            #expect(rect.origin.x == 100 && rect.width == 200 && label == "price")
        } else { Issue.record("expected vision circle") }
        if case .say(let text) = LocalRouter.parseVision("say Total is 49 reais", command: "What is the total?") {
            #expect(text == "Total is 49 reais")
        } else { Issue.record("expected vision say") }

        func isVisionEscalate(_ out: LocalRouter.VisionOutcome) -> Bool {
            if case .escalate = out { return true }
            return false
        }
        // Never click for a question, negated command, or out-of-range coordinate
        #expect(isVisionEscalate(LocalRouter.parseVision("click 420 310", command: "What is this button?")))
        #expect(isVisionEscalate(LocalRouter.parseVision("click 420 310", command: "Don't click the button")))
        #expect(isVisionEscalate(LocalRouter.parseVision("click 1200 310", command: "Click it")))
        #expect(isVisionEscalate(LocalRouter.parseVision("escalate", command: "Find the setting")))
    }

    /// Opt-in benchmark against the real downloaded Qwen3-4B / Qwen3-VL-4B GGUF on this Mac.
    @Test @MainActor func testLocalRouterQwen4BBenchmark() async throws {
        guard ProcessInfo.processInfo.environment["MINDSURF_LOCAL_ROUTER_BENCH"] == "1" else { return }
        let folder = try #require(SwoopletEngine.folder())
        let resolved = try #require(SwoopletEngine.resolvedModel(in: folder))
        #expect(resolved.kind.isRouterDSL)

        let engine = SwoopletEngine.shared
        let began = Date()
        engine.start(in: folder)
        defer { engine.stop() }
        while engine.status == .starting { try await Task.sleep(for: .milliseconds(50)) }
        #expect(engine.status == .ready)
        print("LOCAL_ROUTER load \(Int(Date().timeIntervalSince(began) * 1000)) ms model=\(resolved.file) mmproj=\(resolved.mmproj ?? "none")")

        let list = routerControls([
            ("AXButton", "New Tab"), ("AXTextField", "Search"), ("AXButton", "Save"),
            ("AXButton", "Settings"), ("AXLink", "Bookmarks"), ("AXLink", "Downloads")
        ])
        _ = await engine.proposeLocalRouter(command: "wait", app: "Safari", controls: list)

        let samples: [(app: String, command: String)] = [
            ("Safari", "Open Word, no, Excel"),
            ("Finder", "I need to do some sums"),
            ("Safari", "Go to Wikipedia"),
            ("Safari", "Coloca essa janela na esquerda"),
            ("Safari", "Quanto é 15% de 89?"),
            ("Safari", "Click Settings"),
            ("Safari", "Abre os downloads"),
            ("Safari", "Clica no botão verde"),
            ("Safari", "Don't close the tab"),
            ("Mail", "Send Ann the photos")
        ]
        var latencies: [Int] = []
        for sample in samples {
            let asked = Date()
            let reply = await engine.proposeLocalRouter(command: sample.command, app: sample.app, controls: list) ?? "nil"
            let ms = Int(Date().timeIntervalSince(asked) * 1000)
            latencies.append(ms)
            let parsed = LocalRouter.parse(reply, command: sample.command, controls: list)
            let flat = reply.replacingOccurrences(of: "\n", with: " / ")
            print("LOCAL_ROUTER \(ms) ms | \(sample.command) | raw=\(flat) | parsed=\(parsed)")
        }
        let sorted = latencies.sorted()
        let p50 = sorted[sorted.count / 2]
        let maxMs = sorted.last ?? 0
        print("LOCAL_ROUTER summary n=\(sorted.count) p50=\(p50) ms max=\(maxMs) ms")

        if resolved.kind.hasVision {
            // Synthetic 640x400 image with a red square on the left and a green square on the right
            let ctx = try #require(CGContext(data: nil, width: 640, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 640, height: 400))
            ctx.setFillColor(CGColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1))
            ctx.fill(CGRect(x: 80, y: 150, width: 100, height: 100))
            ctx.setFillColor(CGColor(red: 0.1, green: 0.75, blue: 0.2, alpha: 1))
            ctx.fill(CGRect(x: 460, y: 150, width: 100, height: 100))
            let cgImg = try #require(ctx.makeImage())
            let jpeg = NSMutableData()
            let dest = try #require(CGImageDestinationCreateWithData(jpeg as CFMutableData, "public.jpeg" as CFString, 1, nil))
            CGImageDestinationAddImage(dest, cgImg, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
            #expect(CGImageDestinationFinalize(dest))
            let jpegData = jpeg as Data

            for vCmd in ["Click the green square", "Circle the red square", "What color is the shape on the right?"] {
                let t0 = Date()
                let vReply = await engine.proposeLocalVision(command: vCmd, jpegData: jpegData) ?? "nil"
                let vMs = Int(Date().timeIntervalSince(t0) * 1000)
                print("LOCAL_VISION \(vMs) ms | \(vCmd) | raw=\(vReply.replacingOccurrences(of: "\n", with: " / ")) | parsed=\(LocalRouter.parseVision(vReply, command: vCmd))")
            }
        }
    }
}
