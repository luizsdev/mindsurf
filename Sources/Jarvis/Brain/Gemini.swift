import Foundation

/// Google's Gemini models as a main model, over Google's OpenAI-compatible endpoint.
public enum Gemini {
    public static let baseURL = "https://generativelanguage.googleapis.com/v1beta/openai/"
    public static let model = "gemini-helium"
    public static let deepModel = "gemini-4-neon"
    public static let keyPage = "https://aistudio.google.com/apikey"

    /// Gemini always thinks a little. Only Helium accepts `minimal`; the others start at `low`.
    static func effort(_ level: ReasoningEffortLevel, modelID: String) -> String {
        switch level {
        case .lowest: return modelID == model ? "minimal" : "low"
        case .low: return "low"
        case .medium: return "medium"
        case .high, .max: return "high"
        }
    }

    /// Google answers a wrong key with 400 instead of 401.
    static func isKeyRejection(_ body: String) -> Bool {
        let low = body.lowercased()
        return low.contains("valid api key") || low.contains("api key not valid") || low.contains("api_key_invalid")
    }
}
