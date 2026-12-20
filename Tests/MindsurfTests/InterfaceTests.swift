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
    @Test @MainActor func testRenderPagesAndMotion() throws {
        guard let path = ProcessInfo.processInfo.environment["MINDSURF_RENDER_UI"] else { return }
        let folder = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func render<V: View>(_ view: V, _ name: String, _ width: Int, _ height: Int) throws {
            let host = NSHostingView(rootView: view.frame(width: CGFloat(width), height: CGFloat(height)))
            host.frame = CGRect(x: 0, y: 0, width: width, height: height)
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: folder.appendingPathComponent(name + ".png"))
        }
        let state = AppState.shared
        let saved = (state.permissions, state.phase)
        defer {
            state.isSessionAwake = false
            state.permissions = saved.0
            state.phase = saved.1
        }
        for step in 0...4 {
            let page = OnboardingRootView(appState: state, initialStep: step, onClose: {})
            try render(page.setupContent.environment(\.colorScheme, step == 0 ? .dark : .light), "step\(step)", 460, 536)
        }
        state.permissions.microphone = true
        let view = SettingsView(appState: state)
        try render(view.settingsContent.background(Color(nsColor: .windowBackgroundColor)), "home", 444, 600)
        for page in [SettingsView.Section.model, .voice, .advanced] {
            try render(ScrollView {
                view.pageContent(page).padding(16)
            }.background(Color(nsColor: .windowBackgroundColor)), page.rawValue, 444, 500)
        }
        try render(CodexAccountView(state: state).padding().background(Color(nsColor: .windowBackgroundColor)), "account", 400, 202)
        state.beginLiveSession()
        state.phase = .listening
        let widget = SkydiveStatusWidgetView(appState: state, visibility: StatusPillVisibilityState(), guideController: .shared)
        func frame(_ compact: Bool) -> some View {
            Group {
                if compact { widget.openMicIndicator } else { widget.expandedContent }
            }
            .frame(width: 230, height: 76, alignment: .top)
            .padding(.top, 12)
            .background(Color(red: 0.89, green: 0.92, blue: 0.95))
        }
        try render(frame(true), "idle", 230, 88)
        try render(frame(false), "listening", 230, 88)
        state.phase = .acting
        try render(frame(false), "working", 230, 88)
    }
}
