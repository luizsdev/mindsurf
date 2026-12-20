import AppKit
import SwiftUI
import Testing
@testable import JarvisCore

extension MindsurfTests {
    @Test @MainActor func testListeningHandoff() {
        for compact in [true, false] {
            var pose = ListeningHandoff(progress: 0, compact: compact)
            for value in [0.0, 0.3, 0.7, 1.0, 0.7, 0.4, 0.0] {
                pose.animatableData = CGFloat(value)
                #expect(pose.progress == CGFloat(value))
                #expect((0...1).contains(pose.visibility))
                if value == 1 { #expect(pose.visibility == 1) }
                if value == 0 || (compact && value < 0.66) { #expect(pose.visibility == 0) }
            }
        }
    }

    /// Render layout only. Avoid settings and setup lifecycle hooks that query devices and credentials.
    @Test @MainActor func testRenderPagesAndMotion() async throws {
        guard let path = ProcessInfo.processInfo.environment["MINDSURF_RENDER_UI"] else { return }
        let folder = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stage = GlassStage()
        defer { stage.close() }
        func render<V: View>(_ view: V, _ name: String, _ width: Int, _ height: Int, popover: Bool = true) async throws {
            let size = CGSize(width: width, height: height)
            try await stage.capture(view.frame(width: size.width, height: size.height), size: size,
                              dark: !name.hasSuffix("Light"), popover: popover)
                .write(to: folder.appendingPathComponent(name + ".png"))
        }
        let state = AppState.shared
        let saved = (state.permissions, state.phase)
        let savedKey = state.hasAnthropicKey
        defer {
            state.isSessionAwake = false
            state.permissions = saved.0
            state.phase = saved.1
            state.hasAnthropicKey = savedKey
            PopoverMetricsState.shared.micLevel = 0
            PopoverMetricsState.shared.lastHeardPreview = ""
        }
        for step in 0...4 {
            let page = OnboardingRootView(appState: state, initialStep: step, onClose: {})
            try await render(page.setupContent, "step\(step)", 460, 536, popover: false)
            try await render(page.setupContent, "step\(step)Light", 460, 536, popover: false)
        }
        state.permissions.microphone = true
        let view = SettingsView(appState: state)
        try await render(view.settingsContent, "home", 444, 600)
        try await render(view.settingsContent, "homeLight", 444, 600)
        let partial = state.permissions
        state.permissions = PermissionStatus(microphone: true, speechRecognition: true, accessibility: true,
                                             screenRecording: true, inputMonitoring: true)
        state.hasAnthropicKey = true
        try await render(view.settingsContent, "homeReady", 444, 600)
        state.beginLiveSession()
        PopoverMetricsState.shared.micLevel = 0.42
        PopoverMetricsState.shared.lastHeardPreview = "open Notes and start a list"
        try await render(view.settingsContent, "homeLive", 444, 600)
        state.isSessionAwake = false
        state.permissions = partial
        state.hasAnthropicKey = savedKey
        for page in [SettingsView.Section.model, .settings, .advanced] {
            try await render(ScrollView {
                view.pageContent(page).padding(16)
            }.background(SkyBackdrop()), page.rawValue, 444, 760)
            try await render(ScrollView {
                view.pageContent(page).padding(16)
            }.background(SkyBackdrop()), page.rawValue + "Light", 444, 760)
        }
        try await render(CodexAccountView(state: state).padding().background(SkyBackdrop()), "codex", 400, 202)
        for light in [false, true] {
            try await render(TypewriterReplyCardView(
                fullText: "This is the **Displays** page in System Settings. You can change the resolution, brightness and arrangement here.",
                useLightSurface: light, actionLabel: "Show me", onAction: {}
            ).padding(20), light ? "replyPale" : "replyAzure", 400, 180, popover: false)
        }
        state.beginLiveSession()
        state.phase = .listening
        let widget = SkydiveStatusWidgetView(appState: state, visibility: StatusPillVisibilityState(), guideController: .shared)
        func frame(_ compact: Bool) -> some View {
            Group {
                if compact { widget.openMicIndicator } else { widget.expandedContent }
            }
            .frame(width: 230, height: 76, alignment: .top)
            .padding(.top, 12)
        }
        try await render(frame(true), "idle", 230, 88, popover: false)
        try await render(frame(false), "listening", 230, 88, popover: false)
        state.phase = .acting
        try await render(frame(false), "working", 230, 88, popover: false)
    }
}

/// Suspends instead of spinning a run loop, so the views' own tasks keep running.
@MainActor
private func wait(until end: Date) async throws {
    let left = end.timeIntervalSinceNow
    if left > 0 { try await Task.sleep(for: .seconds(left)) }
}

/// Photographs this process's own windows, because offscreen drawing leaves Liquid Glass blank.
@MainActor
private final class GlassStage {
    private let backdrop: NSWindow
    private let origin: CGPoint

    init() {
        NSApplication.shared.setActivationPolicy(.accessory)
        let area = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 900)
        origin = CGPoint(x: area.minX, y: area.minY)
        backdrop = NSWindow(contentRect: CGRect(origin: origin, size: CGSize(width: 560, height: min(area.height, 880))),
                            styleMask: .borderless, backing: .buffered, defer: false)
        backdrop.isReleasedWhenClosed = false
        backdrop.contentView = NSHostingView(rootView: ZStack {
            LinearGradient(colors: [Color(hex: 0x9CC9EE), Color(hex: 0xE9D9C8), Color(hex: 0x4F7FA8)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 18) {
                ForEach(0..<24, id: \.self) { Text("Window text behind the glass, line \($0)").font(.system(size: 17)) }
            }
            .foregroundStyle(.black)
        })
        backdrop.orderFrontRegardless()
    }

    func close() { backdrop.close() }

    func capture<V: View>(_ view: V, size: CGSize, dark: Bool, popover: Bool) async throws -> Data {
        try await present(view, size: size, dark: dark, popover: popover) { shown in
            try await wait(until: Date().addingTimeInterval(popover ? 0.6 : 1.5))
            return try png(photograph(shown))
        }
    }

    /// Frames of a real window in motion. `act` runs just before the first frame.
    func film<V: View>(_ view: V, size: CGSize, popover: Bool, settle: Double = 0.6, frames: Int, every: Double,
                       to folder: URL, _ name: String, act: (NSView) async throws -> Void = { _ in }) async throws {
        try await present(view.frame(width: size.width, height: size.height), size: size, dark: true, popover: popover) { shown in
            if settle > 0 { try await wait(until: Date().addingTimeInterval(settle)) }
            if let view = shown.contentViewController?.view ?? shown.contentView { try await act(view) }
            let start = Date()
            var shots: [CGImage] = []
            for frame in 0..<frames {
                try await wait(until: start.addingTimeInterval(Double(frame) * every))
                shots.append(try photograph(shown, onlyItsFrame: true))
            }
            for (index, shot) in shots.enumerated() {
                try png(shot).write(to: folder.appendingPathComponent(name + String(format: "%02d.png", index)))
            }
        }
    }

    private func present<V: View, R>(_ view: V, size: CGSize, dark: Bool, popover: Bool, _ body: (NSWindow) async throws -> R) async throws -> R {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingController(rootView: view)
        let shown: NSWindow
        let finish: () -> Void
        if popover {
            let pop = NSPopover()
            pop.contentViewController = host
            pop.contentSize = size
            pop.animates = false
            pop.appearance = appearance
            let content = try #require(backdrop.contentView)
            pop.show(relativeTo: CGRect(x: content.bounds.midX, y: content.bounds.maxY - 4, width: 1, height: 1), of: content, preferredEdge: .minY)
            shown = try #require(host.view.window)
            finish = { pop.close() }
        } else {
            let window = NSWindow(contentRect: CGRect(x: origin.x + 40, y: origin.y + 100, width: size.width, height: size.height),
                                  styleMask: size.height > 300 ? [.titled, .closable, .fullSizeContentView] : .borderless,
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = size.height > 300
            window.appearance = appearance
            window.contentViewController = host
            window.setContentSize(size)
            window.orderFrontRegardless()
            shown = window
            finish = { window.close() }
        }
        defer { finish() }
        return try await body(shown)
    }

    private func png(_ image: CGImage) throws -> Data {
        try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    }

    private func photograph(_ shown: NSWindow, onlyItsFrame: Bool = false) throws -> CGImage {
        // Removed from the SDK in favor of ScreenCaptureKit, which would need screen access.
        typealias Create = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        let symbol = try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray"))
        var ids: [UnsafeRawPointer?] = [shown.windowNumber, backdrop.windowNumber].map { UnsafeRawPointer(bitPattern: $0) }
        let list = try #require(CFArrayCreate(nil, &ids, ids.count, nil))
        var area = CGRect.null
        if onlyItsFrame, let height = NSScreen.screens.first?.frame.height {
            area = CGRect(x: shown.frame.minX, y: height - shown.frame.maxY, width: shown.frame.width, height: shown.frame.height)
        }
        return try #require(unsafeBitCast(symbol, to: Create.self)(area, list, 0)?.takeRetainedValue())
    }
}

@MainActor
private final class MotionDriver: ObservableObject {
    @Published var choice = 0
}

private struct DrivenSegments: View {
    @ObservedObject var driver: MotionDriver
    var body: some View {
        MindsurfSegments("Effort", selection: $driver.choice, options: [(0, "Fast"), (1, "Balanced"), (2, "Thorough")])
            .padding(12)
    }
}

/// Clicks inside one of the test's own views. The real pointer never moves. `point` counts from the top left.
@MainActor
private func click(_ point: CGPoint, in view: NSView) {
    let place = view.convert(view.isFlipped ? point : CGPoint(x: point.x, y: view.bounds.height - point.y), to: nil)
    view.window?.makeKey()
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        guard let window = view.window, let event = NSEvent.mouseEvent(
            with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
        window.sendEvent(event)
    }
}

extension MindsurfTests {
    @Test @MainActor func menuBarGlyphIsTintableAndShowsMicrophoneUse() throws {
        func ink(_ image: NSImage) throws -> Int {
            let bitmap = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil).map(NSBitmapImageRep.init(cgImage:)))
            return (0..<bitmap.pixelsWide).reduce(0) { sum, x in
                sum + (0..<bitmap.pixelsHigh).filter { (bitmap.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.5 }.count
            }
        }
        let off = MenuBarGlyph.image(filled: false), on = MenuBarGlyph.image(filled: true)
        // macOS only recolors template images for light and dark menu bars.
        #expect(off.isTemplate && on.isTemplate)
        #expect(off.size.height <= 18)
        #expect(try ink(off) > 0)
        #expect(try ink(on) > ink(off))
    }

    /// Opt-in frames for judging motion by eye.
    @Test @MainActor func testFilmMotion() async throws {
        guard let path = ProcessInfo.processInfo.environment["MINDSURF_RENDER_MOTION"] else { return }
        let folder = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stage = GlassStage()
        let state = AppState.shared
        let saved = (state.permissions, state.phase, state.hasAnthropicKey)
        let metrics = PopoverMetricsState.shared
        metrics.setPopoverVisible(true)
        defer {
            stage.close()
            metrics.setPopoverVisible(false)
            state.isSessionAwake = false
            (state.permissions, state.phase, state.hasAnthropicKey) = saved
        }
        state.permissions = PermissionStatus(microphone: true, speechRecognition: true, accessibility: true,
                                             screenRecording: true, inputMonitoring: true)
        state.hasAnthropicKey = true

        var welcome = OnboardingRootView(appState: state, initialStep: 0, onClose: {})
        welcome.queriesSystem = false
        try await stage.film(welcome, size: CGSize(width: 460, height: 536), popover: false, settle: 0, frames: 14, every: 0.12, to: folder, "welcome")
        try await stage.film(welcome, size: CGSize(width: 460, height: 536), popover: false, settle: 1.8, frames: 10, every: 0.06, to: folder, "setup") {
            click(CGPoint(x: 230, y: $0.bounds.height - 87), in: $0)
        }
        var panel = SettingsView(appState: state)
        panel.queriesSystem = false
        try await stage.film(panel, size: CGSize(width: 444, height: 600), popover: true, frames: 10, every: 0.05, to: folder, "tabs") {
            click(CGPoint(x: 273, y: 78), in: $0)
        }
        try await stage.film(panel, size: CGSize(width: 444, height: 600), popover: true, frames: 10, every: 0.06, to: folder, "live") { _ in
            state.beginLiveSession()
            metrics.micLevel = 0.45
        }
        state.isSessionAwake = false
        metrics.micLevel = 0
        let driver = MotionDriver()
        try await stage.film(DrivenSegments(driver: driver), size: CGSize(width: 320, height: 54), popover: false, frames: 12, every: 0.04, to: folder, "segments") { _ in
            driver.choice = 2
        }
        state.beginLiveSession()
        state.phase = .listening
        let visible = StatusPillVisibilityState()
        visible.isPresented = true
        let pill = SkydiveStatusWidgetView(appState: state, visibility: visible, guideController: .shared)
        try await stage.film(pill, size: CGSize(width: 300, height: 70), popover: false, frames: 12, every: 0.05, to: folder, "pill") { _ in
            state.phase = .thinking
        }
        state.phase = .sleeping
        let reply = TypewriterReplyCardView(fullText: "This is the **Displays** page in System Settings. You can change the resolution here.", useLightSurface: false)
        try await stage.film(reply.padding(20), size: CGSize(width: 400, height: 110), popover: false, settle: 0.05, frames: 10, every: 0.07, to: folder, "reply")

        // Cost of the idle cloud, the only motion that never ends by itself.
        func processorTime() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        }
        state.isSessionAwake = false
        var report = ""
        func measure<V: View>(_ name: String, _ view: V, _ size: CGSize) async throws {
            try await stage.film(view, size: size, popover: false, settle: 1.5, frames: 0, every: 0, to: folder, "cost") { _ in
                let before = processorTime()
                try await wait(until: Date().addingTimeInterval(2))
                report += "\(name) \(Int((processorTime() - before) / 2 * 100))%\n"
            }
        }
        let small = CGSize(width: 200, height: 160)
        try await measure("empty window", Color.clear, small)
        try await measure("cloud still", LivingCloud(size: 148, mood: .still), small)
        try await measure("cloud breathing", LivingCloud(size: 148, mood: .breathing), small)
        try await measure("pill cloud working", LivingCloud(size: 34, mood: .working), small)
        for open in [true, false] {
            metrics.setPopoverVisible(open)
            try await measure("panel \(open ? "open" : "closed")", panel, CGSize(width: 444, height: 600))
        }
        try report.write(to: folder.appendingPathComponent("cost.txt"), atomically: true, encoding: .utf8)
    }
}
