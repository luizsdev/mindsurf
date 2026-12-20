import SwiftUI
import AppKit
import Testing
@testable import JarvisCore

extension MindsurfTests {
    @Test func explicitVoiceInput() {
        #expect(PushToTalkTrigger.savedChoice(nil) == .rightOption)
        #expect(PushToTalkTrigger.savedChoice("off") == .off)
        for mode in [VoiceInputMode.off, .live, .pushToTalk, .enrollment] {
            for live in [true, false] {
                #expect(!mode.canOpen(microphone: true, locked: true, live: live, confirming: false))
                #expect(!mode.canOpen(microphone: false, locked: false, live: live, confirming: false))
                #expect(!mode.canOpen(microphone: true, locked: false, live: live, confirming: true))
                #expect(mode.canOpen(microphone: true, locked: false, live: live, confirming: false)
                        == (mode != .off && (live == (mode == .live))))
                for held in [true, false] {
                    #expect(mode.acceptsTranscript(live: live, held: held) ==
                            (mode == .live && live || mode == .pushToTalk && held))
                }
            }
        }
        #expect(VoiceInputMode.releaseGraceMs(earlybird: true, hasText: true, quietSamples: 2880) == 0)
        #expect(VoiceInputMode.releaseGraceMs(earlybird: true, hasText: true, quietSamples: 2879) == 140)
        #expect(VoiceInputMode.releaseGraceMs(earlybird: false, hasText: false, quietSamples: 3200) == 180)
    }

    @MainActor @Test func renderCloudIcon() throws {
        guard let path = ProcessInfo.processInfo.environment["MINDSURF_RENDER_UI"] else { return }
        let folder = URL(fileURLWithPath: path).appendingPathComponent("Mindsurf.iconset")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Sample a complete rise and return for visual inspection.
        for i in 0...32 {
            let t = Double(i) / 32
            let amplitude = (1 - cos(2 * .pi * t)) / 2
            let preview = MindsurfCloud(size: 96, lift: 0.82 * amplitude)
                .rotationEffect(.degrees(-7 * amplitude))
                .frame(width: 160, height: 120).background(Color(white: 0.105))
            let renderer = ImageRenderer(content: preview)
            renderer.scale = 2
            let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: path).appendingPathComponent(String(format: "cloud%02d.png", i)))
        }
        for side in [16,32,128,256,512] {
            for scale in [1,2] {
                let icon = ZStack {
                    RoundedRectangle(cornerRadius: 208, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 0.10, green: 0.34, blue: 0.29), Color(red: 0.02, green: 0.08, blue: 0.10)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(RoundedRectangle(cornerRadius: 208, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 6))
                        .frame(width: 836,height: 836)
                        .shadow(color: .black.opacity(0.28), radius: 16, y: 12)
                    MindsurfCloud(size: 640).shadow(color: .mint.opacity(0.34), radius: 38, y: 6).offset(y: 20)
                }.frame(width: 1024, height: 1024)
                let renderer = ImageRenderer(content: icon)
                renderer.scale = CGFloat(side * scale) / 1024
                let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
                let png = try #require(bitmap.representation(using: .png, properties: [:]))
                let suffix = scale == 1 ? "" : "@2x"
                try png.write(to: folder.appendingPathComponent("icon_\(side)x\(side)\(suffix).png"))
            }
        }
    }
}
