import AppKit
import SwiftUI
import Foundation
import Testing
@testable import JarvisCore

extension MollusTests {
    /// Opt-in offline rendering. Does not start capture, create a panel, or dispatch a command.
    @Test @MainActor func testRenderControls() throws {
        guard let path = ProcessInfo.processInfo.environment["MOLLUS_RENDER_CONTROLS"] else { return }
        let state = AppState.shared
        let saved = state.permissions
        defer {
            state.isSessionAwake = false
            state.permissions = saved
        }
        state.permissions.microphone = true
        let bar = NotchBarViewModel()
        bar.isExpanded = true
        bar.inputText = "Summarize this page"
        let visible = StatusPillVisibilityState()
        visible.isPresented = true
        state.beginLiveSession()
        let stack = VStack(spacing: 0) {
            NotchCommandBarView(viewModel: bar, onSubmit: { _ in }, onVoiceTap: {},
                                onDismiss: {}, onHistoryUp: {}, onHistoryDown: {})
                .frame(width: NotchBarLayout.barWidth + 2 * NotchBarLayout.sidePadding, height: 112)
            SkydiveStatusWidgetView(appState: state, visibility: visible, guideController: .shared)
                .frame(width: 368, height: 65)
        }.background(Color(red: 0.90, green: 0.93, blue: 0.96))
        let hosting = NSHostingView(rootView: stack)
        hosting.frame = CGRect(origin: .zero, size: hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: path))
    }
}
