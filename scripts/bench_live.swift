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

    struct Replay {
        let updates: [EarlybirdUpdate]
        let elapsedUs: Int
        let guessSteps: Int
    }

    /// Replay an awake session. Both runs start without predictions. The old
    /// gate enabled them after the first text, regardless of what was said.
    static func replay(model: EarlybirdModel, samples: [Float], selective: Bool) -> Replay {
        let stream = model.makeStream(guessWords: 2)
        let step = EarlybirdModel.stepSamples
        var updates = [EarlybirdUpdate]()
        var active = false, predict = false, previous = ""
        var offset = 0, guesses = 0
        let start = DispatchTime.now().uptimeNanoseconds
        while offset < samples.count {
            let end = min(offset + step, samples.count)
            if predict && end - offset == step { guesses += 1 }
            for update in stream.feed(Array(samples[offset..<end]), includeGuess: predict) {
                updates.append(update)
                if update.text != previous {
                    previous = update.text
                    if !previous.isEmpty { active = true }
                    predict = active && (!selective || WakeAndSTTManager.canPredictNavigation(after: previous))
                }
            }
            offset = end
        }
        updates.append(stream.finish())
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        return Replay(updates: updates, elapsedUs: Int(elapsed / 1000), guessSteps: guesses)
    }

    @MainActor static func main() async throws {
        let model = try EarlybirdModel(directory: URL(fileURLWithPath: "Resources/Earlybird"))
        let local = ParakeetLocalSTT.isModelDownloaded(.englishV2)
        let voice = CommandLine.arguments.dropFirst().first ?? "Samantha"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MindsurfBench-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let ctx = VoiceEndpointPolicy.Context(usingEarlybird: true, isLiveSession: true)
        var stableTargets = [Int]()
        var delays = [Int](), lags = [Int](), compute = [Int]()
        var mismatches = 0, compared = 0, oldGuesses = 0, newGuesses = 0
        var all = [Int](), selective = [Int](), heard = [Int]()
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
            // Alternate run order to spread thermal and first-run effects.
            let first = replay(model: model, samples: audio, selective: i.isMultiple(of: 2))
            let second = replay(model: model, samples: audio, selective: !i.isMultiple(of: 2))
            let (old, new) = i.isMultiple(of: 2) ? (second, first) : (first, second)
            guard old.updates.count == new.updates.count else { throw CocoaError(.fileReadCorruptFile) }
            for (a,b) in zip(old.updates, new.updates) {
                guard a.time == b.time, a.text == b.text, a.words == b.words else {
                    print("Committed transcript or confidence changed at", i, a.time)
                    throw CocoaError(.fileReadCorruptFile)
                }
                compared += 1
            }
            all.append(old.elapsedUs)
            selective.append(new.elapsedUs)
            oldGuesses += old.guessSteps
            newGuesses += new.guessSteps
            let partials = new.updates
            heard.append(VoiceEndpointPolicy.targetSilenceMs(for: partials.last!.text, context: ctx))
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
                        pcm16k: Array(pcm.prefix((end + pad) * 16)), wakeWord: "Mindsurf", capturedViaWakeWord: false)
                    guard case let .text(transcript, ms) = outcome else { throw CocoaError(.fileReadUnknown) }
                    if pad == 180 {
                        early = normalize(transcript)
                        stableTargets.append(VoiceEndpointPolicy.stableLiveTarget(
                            partials.last!.text, refined: transcript, context: ctx))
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
        report("Live policy, recognized phrases", heard)
        if !stableTargets.isEmpty {
            report("Stable Live policy, early refinement available", stableTargets)
            print("Lower targets", zip(heard, stableTargets).filter { $0.0 > $0.1 }.count,
                  "aggregate ms saved", heard.reduce(0, +) - stableTargets.reduce(0, +))
        }
        report("Earlybird final words relative to speech end", lags)
        report("Earlybird all active guesses", all.map { $0 / 1000 })
        report("Earlybird navigation guesses only", selective.map { $0 / 1000 })
        print("Earlybird total ms", all.reduce(0, +) / 1000, "to", selective.reduce(0, +) / 1000,
              "prediction steps", oldGuesses, "to", newGuesses)
        print("Identical text, timestamps and committed word probabilities", compared, "updates")
        report("Warm Parakeet v2", compute)
        if local {
            print("Parakeet tail differences", mismatches, "of", compute.count)
        } else {
            print("Parakeet v2 is absent, skipped tail comparison")
        }
    }
}
