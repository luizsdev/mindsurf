import CoreGraphics
import Foundation

/// When a turn gets a screenshot, how large it is, and what it costs (pure, testable).
public enum ScreenshotPolicy {
    public static let standardJPEGQuality: CGFloat = 0.65

    /// Anthropic's visual-token count for an image: one token per 28 x 28 pixel patch, rounded up per side.
    public static func estimatedImageTokens(width: Int, height: Int) -> Int {
        guard width > 0, height > 0 else { return 0 }
        return Int((Double(width) / 28.0).rounded(.up)) * Int((Double(height) / 28.0).rounded(.up))
    }

    /// A screenshot goes with every interactive turn (the default), or only where it used to: visual-first apps
    /// and turns that asked for one. A pure factual first-turn command never needs one.
    public static func turnWantsScreenshot(
        pureNonVisual: Bool,
        everyTurn: Bool,
        appIsVisual: Bool,
        forced: Bool
    ) -> Bool {
        guard !pureNonVisual else { return false }
        return everyTurn || appIsVisual || forced
    }

    private static let visualCommandCues: [String] = [
        "what's on", "what is on", "what's going on", "whats going on", "look at", "see on",
        "screen", "circle", "highlight", "point to", "arrow", "draw", "annotate", "describe",
        "explain this", "this page", "this screen", "this window", "this tab",
        "this image", "this graph", "this chart", "figma", "photoshop", "whatsapp", "twitter", " on x"
    ]

    /// Reading questions about what is in front of the user. They used to cost an extra round trip through
    /// `need_screenshot` in apps outside the visual-first list (Mail, Notes, Finder, Calendar, office apps).
    private static let readingCommandCues: [String] = [
        "what does", "what do ", "what did", "what's this say", "whats this say", "what is this say",
        "read this", "read the", "read me", "read out", "read it",
        "summarize", "summarise", "summary of", "tl;dr", "tldr",
        "what's in", "what is in", "whats in", "what's written", "what is written",
        "tell me what", "tell me about this", "what am i looking at",
        "translate", "proofread", "review this", "check this", "check my",
        "this email", "this message", "this mail", "this document", "this doc", "this article",
        "this pdf", "this note", "this file", "this error", "this code", "this text", "this paragraph",
        "this sentence", "this reply", "this thread", "this invoice", "this form", "this list", "this table",
        "who sent", "who wrote", "when is this", "how much is this", "is this correct", "what's wrong with this",
        "whats wrong with this", "what is wrong with this"
    ]

    /// True when the first turn should carry a screenshot because the command is about what is on screen.
    public static func commandWantsVision(_ command: String) -> Bool {
        let low = command.replacingOccurrences(of: "\u{2019}", with: "'").lowercased()
        return BrowserResearch.needsDisplay(low) || visualCommandCues.contains { low.contains($0) } || readingCommandCues.contains { low.contains($0) }
    }

    private static let verbalFollowUps: Set<String> = [
        "repeat that", "say that again", "what did you say", "what did you just say",
        "tell me more", "elaborate", "go deeper", "can you explain that", "explain that more",
        "repete", "repete isso", "o que você disse", "o que voce disse", "me explica melhor", "fala mais"
    ]

    /// Pure general questions and verbal follow-ups that do not need a screenshot (OpenSky `app/conversation.js`).
    public static func isConversationalBypass(_ command: String, hasHistory: Bool) -> Bool {
        guard !command.isEmpty, command.utf8.count <= 160, !command.contains(where: \.isNewline),
              !commandWantsVision(command), !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(command) else {
            return false
        }
        if GeminiLive.accepts(command) { return true }
        guard hasHistory else { return false }
        let normalized = LiveSpeech.request(command)
        return verbalFollowUps.contains(normalized)
    }

    /// One log line per attached screenshot, so sizes and timings can be compared between settings.
    public static func metricsLine(
        width: Int,
        height: Int,
        bytes: Int,
        captureMs: Int,
        encodeMs: Double?,
        reused: Bool
    ) -> String {
        let tokens = estimatedImageTokens(width: width, height: height)
        let kb = String(format: "%.0f", Double(bytes) / 1024.0)
        let encode = encodeMs.map { String(format: "encode %.0f ms", $0) } ?? "encode cached"
        let source = reused ? "reused" : "capture \(captureMs) ms"
        return "Screenshot \(width)x\(height) px, \(source), \(encode), \(kb) KB, about \(tokens) image tokens"
    }
}
