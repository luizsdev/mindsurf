import Foundation
import JarvisCore

/// Offline comparison with the same speech at different trailing-pad lengths.
/// Only synthetic audio. Never opens a mic, observes the desktop or executes the text.
@main struct LiveBench {
    static let phrases = [
        "Next tab", "Zoom in", "Go forward", "Go back a page", "Find on this page",
        "Please open Notes", "What time is it", "What am I looking at",
        "What is going on", "What is this", "Summarize this page",
        "Open Safari and find the weather", "Find my meeting tomorrow morning",
        "Can you tell me what this says", "Turn the volume down a little",
        "Read the last sentence out loud", "Which tab did I just open",
        "What is this button for", "Take a screenshot", "Switch to the previous tab",
        "Open the folder and show me the latest file", "Why did that happen",
        "Scroll down half a page", "Show me the messages I got today"
    ]

    @MainActor static func main() async throws {
        let model = try EarlybirdModel(directory: URL(fileURLWithPath: "Resources/Earlybird"))
        let local = ParakeetLocalSTT.isModelDownloaded(.englishV2)
        let voice = CommandLine.arguments.dropFirst().first ?? "Samantha"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MollusBench-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let ctx = VoiceEndpointPolicy.Context(usingEarlybird: true, isLiveSession: true)
        var delays = [Int](), lags = [Int](), compute = [Int]()
        var mismatches = 0
        func normalize(_ s: String) -> String { WakeAndSTTManager.normalizeForTimerComparison(s) }
        func report(_ label: String, _ values: [Int]) {
            let sorted = values.sorted()
            guard !sorted.isEmpty else { return }
            print(label, "n", sorted.count, "p50", sorted[(sorted.count-1)/2], "p95", sorted[Int(ceil(Double(sorted.count)*0.95))-1], "ms")
        }
        for (i, text) in phrases.enumerated() {
            guard let raw = VoiceRegressionHarness.synthesize(text, voice: voice, directory: dir) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let audio = raw + [Float](repeating: 0, count: 16_000)
            let end = Int((VoiceRegressionHarness.speechEndSeconds(in: audio) * 1_000).rounded())
            guard end > 0 else { throw CocoaError(.fileReadCorruptFile) }
            let partials = VoiceRegressionHarness.streamPartials(model: model, samples: audio, dormantWakeBias: nil)
            let final = normalize(partials.last?.text ?? "")
            let stable = partials.lastIndex { normalize($0.text) != final }.map { $0 + 1 } ?? 0
            let lag = Int((partials[stable].time * 1_000).rounded()) - end
            let delay = VoiceEndpointPolicy.targetSilenceMs(for: text, context: ctx)
            lags.append(lag)
            delays.append(delay)
            print(i, text, "target", delay, "last change", lag)
            if local {
                let pcm = audio.map { Int16(clamping: Int($0 * 32768)) }
                var early = ""
                for pad in [180, 520] {
                    let outcome = await ParakeetLocalSTT.shared.transcribeOutcome(
                        pcm16k: Array(pcm.prefix((end + pad) * 16)), wakeWord: "Mollus", capturedViaWakeWord: false)
                    guard case let .text(transcript, ms) = outcome else { throw CocoaError(.fileReadUnknown) }
                    if pad == 180 {
                        early = normalize(transcript)
                    } else {
                        compute.append(ms)
                        if early != normalize(transcript) {
                            mismatches += 1
                            print("  tail difference", early, "/", normalize(transcript))
                        }
                    }
                }
            }
        }
        report("Live policy, reference phrases", delays)
        report("Earlybird final words relative to speech end", lags)
        report("Warm Parakeet v2", compute)
        print("Parakeet tail differences", mismatches, "of", compute.count)
    }
}
