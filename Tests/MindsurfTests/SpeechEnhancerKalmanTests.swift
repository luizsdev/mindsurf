import Foundation
import Testing
@testable import JarvisCore

struct SpeechEnhancerKalmanTests {
    private func makeColoredNoise(count: Int, seed: UInt64 = 0xCAFE_BABE_1234_5678) -> [Float] {
        var state = seed
        var prev: Float = 0
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let white = Float(Int32(truncatingIfNeeded: state >> 32)) / Float(Int32.max)
            prev = 0.65 * prev + 0.35 * white
            out[i] = prev * 0.5
        }
        return out
    }

    private func rms(_ x: ArraySlice<Float>) -> Float {
        guard !x.isEmpty else { return 0 }
        let sq = x.reduce(Float(0)) { $0 + $1 * $1 }
        return sqrtf(sq / Float(x.count))
    }

    @Test func alignedKalmanBridgeSuppressesLoopbackEcho() {
        let count = 32_000
        let ref = makeColoredNoise(count: count)
        let delay = 480
        var mic = [Float](repeating: 0, count: count)
        for i in delay..<count {
            mic[i] = 0.70 * ref[i - delay]
            if i >= delay + 256 {
                mic[i] += 0.22 * ref[i - delay - 256]
            }
        }

        let aec = KalmanEchoCanceller(partitions: 12, hopSize: SpeechEnhancerController.hopSize)
        var out: [Float] = []
        let hop = SpeechEnhancerController.hopSize
        let windowCap = 4_096
        for start in stride(from: 0, to: count, by: hop) {
            let end = min(start + hop, count)
            let micChunk = Array(mic[start..<end])
            let winStart = max(0, end - windowCap)
            let refWindow = Array(ref[winStart..<end])
            let enhanced = SpeechEnhancerController.enhanceWithKalman(
                aec,
                mic: micChunk,
                referenceWindow: refWindow,
                delaySamples: delay
            )
            out.append(contentsOf: enhanced)
        }

        #expect(out.count == count)
        #expect(out.allSatisfy { $0.isFinite })
        let tail = (count - 8_000)..<count
        let erle = 20.0 * log10(Double(rms(mic[tail])) / Double(max(rms(out[tail]), 1e-9)))
        print(String(format: "SpeechEnhancerKalman bridge ERLE: %.2f dB", erle))
        #expect(erle >= 18.0)
    }
}
