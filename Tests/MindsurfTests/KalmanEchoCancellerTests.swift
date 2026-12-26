import Foundation
import Testing
@testable import JarvisCore

struct KalmanEchoCancellerTests {
    private func makeColoredNoise(count: Int, seed: UInt64 = 0x1234_5678_9ABC_DEF0) -> [Float] {
        var state = seed
        var prev: Float = 0
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let white = Float(Int32(truncatingIfNeeded: state >> 32)) / Float(Int32.max)
            // Mild low-pass to resemble music/speech spectral tilt
            prev = 0.65 * prev + 0.35 * white
            out[i] = prev * 0.5
        }
        return out
    }

    private func convolve(signal: [Float], rir: [Float]) -> [Float] {
        var out = [Float](repeating: 0, count: signal.count)
        for i in 0..<signal.count {
            var sum: Float = 0
            for j in 0..<rir.count where i >= j {
                sum += rir[j] * signal[i - j]
            }
            out[i] = sum
        }
        return out
    }

    private func rms(_ x: ArraySlice<Float>) -> Float {
        guard !x.isEmpty else { return 0 }
        let sq = x.reduce(Float(0)) { $0 + $1 * $1 }
        return sqrtf(sq / Float(x.count))
    }

    @Test func suppressesMultiTapRoomEchoByAtLeast18dB() {
        let count = 32_000 // 2.0 seconds @ 16 kHz
        let ref = makeColoredNoise(count: count)
        var rir = [Float](repeating: 0, count: 1100)
        rir[480] = 0.72   // 30 ms direct reflection
        rir[1040] = 0.28  // 65 ms secondary reflection
        let mic = convolve(signal: ref, rir: rir)

        let aec = KalmanEchoCanceller(partitions: 12, hopSize: 256)
        let out = aec.process(mic: mic, ref: ref)
        #expect(out.count >= count - 256)

        // Measure steady-state ERLE over last 0.5 seconds
        let tailStart = out.count - 8_000
        let micRMS = rms(mic[tailStart..<out.count])
        let outRMS = rms(out[tailStart..<out.count])
        let erleDB = 20.0 * log10(Double(micRMS) / Double(max(outRMS, 1e-9)))
        print(String(format: "KalmanEchoCanceller steady-state ERLE: %.2f dB", erleDB))
        #expect(erleDB >= 18.0)
    }

    @Test func preservesNearEndDoubleTalkBurst() {
        let count = 32_000
        let ref = makeColoredNoise(count: count, seed: 0xDEAD_BEEF_CAFE_BABE)
        var rir = [Float](repeating: 0, count: 600)
        rir[480] = 0.65
        var mic = convolve(signal: ref, rir: rir)

        let burstStart = 20_000
        let burstEnd = 24_000
        for i in burstStart..<burstEnd {
            let t = Float(i) / 16_000.0
            mic[i] += 0.35 * sinf(2.0 * .pi * 440.0 * t) + 0.20 * sinf(2.0 * .pi * 880.0 * t)
        }

        let aec = KalmanEchoCanceller()
        let out = aec.process(mic: mic, ref: ref)
        let speechRMS = rms(out[burstStart..<burstEnd])
        let quietEchoRMS = rms(out[28_000..<out.count])
        #expect(speechRMS > quietEchoRMS * 3.0)
        #expect(out.allSatisfy { $0.isFinite })
    }

    @Test func processesBlocksWellUnderBudget() {
        let hop = 256
        let blocks = 100
        let mic = makeColoredNoise(count: hop * blocks, seed: 7)
        let ref = makeColoredNoise(count: hop * blocks, seed: 11)
        let aec = KalmanEchoCanceller(partitions: 12, hopSize: hop)

        let start = ContinuousClock.now
        for b in 0..<blocks {
            let s = b * hop
            _ = aec.processBlock(mic: Array(mic[s..<(s + hop)]), ref: Array(ref[s..<(s + hop)]))
        }
        let elapsed = start.duration(to: .now)
        let totalUs = Double(elapsed.components.seconds) * 1e6 + Double(elapsed.components.attoseconds) / 1e12
        let avgUs = totalUs / Double(blocks)
        print(String(format: "KalmanEchoCanceller avg block: %.1f us", avgUs))
        #expect(avgUs < 500.0)
    }

    @Test func estimatesKnownDelayWithinFourSamples() {
        let n = 8_192
        let trueLag = 480
        let ref = makeColoredNoise(count: n, seed: 99)
        var mic = [Float](repeating: 0, count: n)
        for i in trueLag..<n {
            mic[i] = 0.8 * ref[i - trueLag]
        }
        let est = KalmanEchoCanceller.estimateDelaySamples(mic: mic, ref: ref, maxLag: 2_000)
        #expect(abs(est - trueLag) <= 4)
    }
}
