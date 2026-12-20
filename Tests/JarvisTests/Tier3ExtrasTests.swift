import Foundation
import XCTest
@testable import JarvisCore

final class Tier3ExtrasTests: XCTestCase {

    // MARK: - SpeakerVerifierController

    func testSpeakerVerifierMathAndEnforcementGate() {
        // l2Normalize
        let unit = SpeakerVerifierController.l2Normalize([3.0, 4.0])
        XCTAssertEqual(unit.count, 2)
        XCTAssertEqual(unit[0], 0.6, accuracy: 1e-5)
        XCTAssertEqual(unit[1], 0.8, accuracy: 1e-5)
        XCTAssertTrue(SpeakerVerifierController.l2Normalize([]).isEmpty)
        XCTAssertEqual(SpeakerVerifierController.l2Normalize([0.0, 0.0, 0.0]), [0.0, 0.0, 0.0])
        let sanitized = SpeakerVerifierController.l2Normalize([.nan, 5.0, .infinity])
        XCTAssertEqual(sanitized[0], 0.0, accuracy: 1e-5)
        XCTAssertEqual(sanitized[1], 1.0, accuracy: 1e-5)
        XCTAssertEqual(sanitized[2], 0.0, accuracy: 1e-5)

        // cosineSimilarity
        XCTAssertEqual(SpeakerVerifierController.cosineSimilarity([1, 2, 3], [1, 2, 3]), 1.0, accuracy: 1e-5)
        XCTAssertEqual(SpeakerVerifierController.cosineSimilarity([1, 2, 3], [4, 8, 12]), 1.0, accuracy: 1e-5)
        XCTAssertEqual(SpeakerVerifierController.cosineSimilarity([1, 0, 0], [0, 1, 0]), 0.0, accuracy: 1e-5)
        XCTAssertEqual(SpeakerVerifierController.cosineSimilarity([1, -2, 3], [-1, 2, -3]), -1.0, accuracy: 1e-5)
        XCTAssertEqual(SpeakerVerifierController.cosineSimilarity([1, 0], [1, 0, 0]), 0.0, accuracy: 1e-5)
        XCTAssertEqual(SpeakerVerifierController.cosineSimilarity([0, 0], [1, 0]), 0.0, accuracy: 1e-5)

        // emaBlend
        let blended = SpeakerVerifierController.emaBlend(current: [1, 0], sample: [0, 1], alpha: 0.05)
        let norm = sqrt(blended[0] * blended[0] + blended[1] * blended[1])
        XCTAssertEqual(norm, 1.0, accuracy: 1e-5)
        XCTAssertGreaterThan(blended[0], 0.99)
        XCTAssertGreaterThan(blended[1], 0.04)
        XCTAssertLessThan(blended[1], 0.06)

        let keepCurrent = SpeakerVerifierController.emaBlend(current: [3, 4], sample: [0, 1], alpha: 0.0)
        XCTAssertEqual(keepCurrent[0], 0.6, accuracy: 1e-5)
        XCTAssertEqual(keepCurrent[1], 0.8, accuracy: 1e-5)

        let takeSample = SpeakerVerifierController.emaBlend(current: [1, 0], sample: [0, 5], alpha: 1.0)
        XCTAssertEqual(takeSample[0], 0.0, accuracy: 1e-5)
        XCTAssertEqual(takeSample[1], 1.0, accuracy: 1e-5)

        let fromEmpty = SpeakerVerifierController.emaBlend(current: [], sample: [0, 2], alpha: 0.05)
        XCTAssertEqual(fromEmpty[1], 1.0, accuracy: 1e-5)

        // shouldEnforce (strictly >= 1.2s, non-PTT, non-manual, non-stop/scroll)
        XCTAssertTrue(SpeakerVerifierController.shouldEnforce(
            speechDurationSeconds: 1.2,
            isPTT: false,
            isManual: false,
            isStopOrScroll: false
        ))
        XCTAssertTrue(SpeakerVerifierController.shouldEnforce(
            speechDurationSeconds: 3.4,
            isPTT: false,
            isManual: false,
            isStopOrScroll: false
        ))
        XCTAssertFalse(SpeakerVerifierController.shouldEnforce(
            speechDurationSeconds: 1.19,
            isPTT: false,
            isManual: false,
            isStopOrScroll: false
        ))
        XCTAssertFalse(SpeakerVerifierController.shouldEnforce(
            speechDurationSeconds: 0.0,
            isPTT: false,
            isManual: false,
            isStopOrScroll: false
        ))
        XCTAssertFalse(SpeakerVerifierController.shouldEnforce(
            speechDurationSeconds: .nan,
            isPTT: false,
            isManual: false,
            isStopOrScroll: false
        ))
        XCTAssertFalse(SpeakerVerifierController.shouldEnforce(
            speechDurationSeconds: 2.0,
            isPTT: true,
            isManual: false,
            isStopOrScroll: false
        ))
        XCTAssertFalse(SpeakerVerifierController.shouldEnforce(
            speechDurationSeconds: 2.0,
            isPTT: false,
            isManual: true,
            isStopOrScroll: false
        ))
        XCTAssertFalse(SpeakerVerifierController.shouldEnforce(
            speechDurationSeconds: 2.0,
            isPTT: false,
            isManual: false,
            isStopOrScroll: true
        ))
    }

    // MARK: - SpeechEnhancerController & SystemAudioLoopback

    func testSpeechEnhancerDelayEstimationAndAlignment() {
        // 1. Equal-length synthetic swept-tone + pulse signal delayed by 320 samples (20 ms at 16 kHz)
        let length = 2_400
        let trueDelay = 320
        var reference = [Float](repeating: 0, count: length)
        for i in 200..<1_600 {
            let t = Float(i - 200) / 16_000.0
            let env = sinf(.pi * Float(i - 200) / 1_400.0)
            // Linear chirp 300 Hz -> 2100 Hz has a sharp unique cross-correlation peak.
            let phase = 2.0 * .pi * (300.0 * t + 10_000.0 * t * t)
            reference[i] = env * sinf(phase)
        }
        var mic = [Float](repeating: 0, count: length)
        for i in trueDelay..<length {
            mic[i] = 0.65 * reference[i - trueDelay]
        }

        let estimated = SpeechEnhancerController.estimateDelaySamples(
            mic: mic,
            reference: reference,
            minLag: 160,
            maxLag: 1120
        )
        XCTAssertEqual(estimated, trueDelay)

        let alignedEqual = SpeechEnhancerController.alignedReference(
            reference: reference,
            delaySamples: trueDelay,
            count: length
        )
        XCTAssertEqual(alignedEqual.count, length)
        XCTAssertEqual(alignedEqual[0], 0.0, accuracy: 1e-6)
        XCTAssertEqual(alignedEqual[trueDelay - 1], 0.0, accuracy: 1e-6)
        XCTAssertEqual(alignedEqual[trueDelay + 400], reference[400], accuracy: 1e-6)
        XCTAssertEqual(alignedEqual[length - 1], reference[length - 1 - trueDelay], accuracy: 1e-6)

        // 2. Narrow pulse at an odd lag (417 samples)
        let pulseDelay = 417
        var refPulse = [Float](repeating: 0, count: 1_800)
        var micPulse = [Float](repeating: 0, count: 1_800)
        refPulse[353] = 0.9
        micPulse[353 + pulseDelay] = 0.45
        XCTAssertEqual(
            SpeechEnhancerController.estimateDelaySamples(mic: micPulse, reference: refPulse, minLag: 160, maxLag: 1120),
            pulseDelay
        )

        // 3. Longer ring-buffer reference ending at the same "now" as a shorter mic chunk
        let ringRef = (0..<1_000).map { Float($0) }
        let slice = SpeechEnhancerController.alignedReference(reference: ringRef, delaySamples: 200, count: 100)
        XCTAssertEqual(slice.count, 100)
        XCTAssertEqual(slice.first ?? -1, 700.0, accuracy: 1e-6)
        XCTAssertEqual(slice.last ?? -1, 799.0, accuracy: 1e-6)
        XCTAssertTrue(SpeechEnhancerController.alignedReference(reference: ringRef, delaySamples: 200, count: 0).isEmpty)

        // 4. Loopback ring buffer wrap-around & RMS calculation
        let loopback = SystemAudioLoopback()
        let emptySnap = loopback.readRecent(count: 128)
        XCTAssertTrue(emptySnap.samples.isEmpty)
        XCTAssertEqual(emptySnap.rms, 0.0, accuracy: 1e-6)

        loopback._testWriteSamples([Float](repeating: 0.25, count: SystemAudioLoopback.ringCapacity - 4))
        loopback._testWriteSamples([0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5])
        let wrapped = loopback.readRecent(count: 8)
        XCTAssertEqual(wrapped.samples.count, 8)
        XCTAssertEqual(wrapped.samples[0], 0.5, accuracy: 1e-6)
        XCTAssertEqual(wrapped.rms, 0.5, accuracy: 1e-6)
    }

    // MARK: - OpenAIClient & AnthropicClient

    func testOpenAIRequestBodyFastModeAndDetail() throws {
        let client = OpenAIClient()
        XCTAssertFalse(client.useFastMode)
        XCTAssertEqual(OpenAIClient.fastModeMultiplier(enabled: false), 1.0, accuracy: 1e-9)
        XCTAssertEqual(OpenAIClient.fastModeMultiplier(enabled: true), 2.0, accuracy: 1e-9)

        let dummyJPEG = Data([0xFF, 0xD8, 0xFF, 0xD9])
        let msg1 = ConversationMessage(role: .user, text: "Click Export", imageJPEG: dummyJPEG)

        let payload = LLMRequestPayload(
            systemPrompt: "You are Mindsurf.",
            messages: [msg1],
            tier: .vision,
            modelID: "gpt-6.1-terra",
            apiKey: "test-key",
            reasoningEffort: .lowest
        )

        // Default request body: store == false, detail == "original", no service_tier
        let defaultBody = client.buildRequestBody(payload)
        XCTAssertEqual(defaultBody["store"] as? Bool, false)
        XCTAssertNil(defaultBody["service_tier"])

        let inputItems = try XCTUnwrap(defaultBody["input"] as? [[String: Any]])
        XCTAssertEqual(inputItems.count, 1)
        let content = try XCTUnwrap(inputItems[0]["content"] as? [[String: Any]])
        let imageBlock = try XCTUnwrap(content.first(where: { ($0["type"] as? String) == "input_image" }))
        XCTAssertEqual(imageBlock["detail"] as? String, "original")

        // Fallback detail override ("high")
        let highBody = client.buildRequestBody(payload, imageDetailOverride: "high")
        let highItems = try XCTUnwrap(highBody["input"] as? [[String: Any]])
        let highContent = try XCTUnwrap(highItems[0]["content"] as? [[String: Any]])
        let highImage = try XCTUnwrap(highContent.first(where: { ($0["type"] as? String) == "input_image" }))
        XCTAssertEqual(highImage["detail"] as? String, "high")

        // Fast mode toggles service_tier == "fast"
        client.useFastMode = true
        let fastBody = client.buildRequestBody(payload)
        XCTAssertEqual(fastBody["service_tier"] as? String, "fast")
        client.useFastMode = false

        // Anthropic 5-minute message-breakpoint TTL constant
        XCTAssertEqual(AnthropicClient.messageCacheTTLSeconds, 300, accuracy: 1e-9)
    }
}
