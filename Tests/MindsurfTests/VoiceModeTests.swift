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
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: path), withIntermediateDirectories: true)
        let renderer = ImageRenderer(content: MindsurfCloud(size: 96).frame(width: 160, height: 120)
            .background(MindsurfTheme.chromeBottom).environment(\.colorScheme, .dark))
        renderer.scale = 2
        let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: path).appendingPathComponent("cloud.png"))
    }

    @MainActor @Test func liveCloudHandlesInterruptedPhases() {
        let motion = CloudMotion()
        let phases: [CloudMotion.Mood] = [.voice(1), .working, .executing, .voice(0), .executing]
        var pose = motion.step(to: 0, mood: .still)
        for frame in 1...120 {
            let next = motion.step(to: Double(frame) / 60, mood: phases[(frame / 3) % phases.count])
            for (old, new) in zip(pose.lifts, next.lifts) {
                #expect(abs(old - new) < 0.2)
            }
            #expect(next.orbit == 1)
            pose = next
        }
    }

    @MainActor @Test func cloudMotionStaysSmoothAndSettles() {
        let motion = CloudMotion(entrance: true)
        #expect(motion.pose.orbit == 0)
        var now = 0.0
        var previous = motion.step(to: now, mood: .breathing)
        let moods: [CloudMotion.Mood] = [.breathing, .voice(1), .voice(0), .working, .executing, .still]
        for mood in moods {
            for _ in 0..<150 {
                now += 1.0 / 60
                let pose = motion.step(to: now, mood: mood)
                for i in 0..<3 {
                    #expect((-0.5...1.6).contains(pose.lifts[i]))
                    // A full-height jump in one frame would read as a flicker.
                    #expect(abs(pose.lifts[i] - previous.lifts[i]) < 0.2)
                    #expect(pose.pops[i] < 1.25)
                }
                previous = pose
            }
        }
        #expect(previous.orbit == 1)
        #expect(previous.glint == nil)
        #expect(motion.isAtRest)
        #expect(previous.lifts.allSatisfy { abs($0) < 0.01 } && abs(previous.tilt) < 0.1)
        // A hidden window must not make it leap when it returns.
        let resumed = motion.step(to: now + 600, mood: .still)
        #expect(abs(resumed.lifts[1] - previous.lifts[1]) < 0.01)
    }
}
