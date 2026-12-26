import Foundation
import Testing
@testable import JarvisCore

struct DecisionGuardTests {
    @Test func jevVisionBoxSendsRawBase64WithoutDataURIPrefix() throws {
        let sample = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
        let body = JevClient.shared.buildVisionBoxRequestBody(targetDescription: "Save button", jpegData: sample)
        let assets = try #require(body["assets"] as? [String: Any])
        let img = try #require(assets["screen_img"] as? [String: Any])
        let b64 = try #require(img["data_base64"] as? String)
        #expect(!b64.hasPrefix("data:image/"))
        #expect(b64 == sample.base64EncodedString())
    }

    @Test func bothDecisionClientsIncludeParallelNoulExistenceGuard() throws {
        let criteria = ["none": "None match", "id_12": "AXButton: Save"]
        for questions in [
            JevClient.buildChooseAXNodeQuestions(criteria: criteria),
            GeminiDecisionClient.buildChooseAXNodeQuestions(criteria: criteria)
        ] {
            let choiceQ = try #require(questions["element_id"] as? [String: Any])
            let existsQ = try #require(questions["target_exists"] as? [String: Any])
            #expect(choiceQ["type"] as? String == "choice")
            #expect(existsQ["type"] as? String == "noul")
        }
    }

    @Test func existenceGuardBlocksMissingTargetHallucinations() {
        let highMatch: [String: Any] = [
            "element_id": ["choice": "id_12", "confidence": 0.91],
            "target_exists": ["noul": 0.92]
        ]
        let hallucinatedMissing: [String: Any] = [
            "element_id": ["choice": "id_12", "confidence": 0.72],
            "target_exists": ["noul": 0.20]
        ]
        let explicitNone: [String: Any] = [
            "element_id": ["choice": "none", "confidence": 0.85],
            "target_exists": ["noul": 0.90]
        ]
        let backwardCompat: [String: Any] = [
            "element_id": ["choice": "id_7", "confidence": 0.88]
        ]

        #expect(JevClient.resolveChooseAXNode(answers: highMatch)?.choice == "id_12")
        #expect(JevClient.resolveChooseAXNode(answers: hallucinatedMissing) == nil)
        #expect(JevClient.resolveChooseAXNode(answers: explicitNone) == nil)
        #expect(JevClient.resolveChooseAXNode(answers: backwardCompat)?.choice == "id_7")

        #expect(GeminiDecisionClient.resolveChooseAXNode(answers: highMatch)?.choice == "id_12")
        #expect(GeminiDecisionClient.resolveChooseAXNode(answers: hallucinatedMissing) == nil)
        #expect(GeminiDecisionClient.resolveChooseAXNode(answers: explicitNone) == nil)
        #expect(GeminiDecisionClient.resolveChooseAXNode(answers: backwardCompat)?.choice == "id_7")
    }
}
