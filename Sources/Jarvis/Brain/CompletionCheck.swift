import Foundation

/// Checking a finished task after the fact. "Done" is shown immediately, then one settled look at the screen
/// decides whether to say anything more: a local text match when the model named what should be visible,
/// or (behind a setting) one small model call with a fresh screenshot and the goal.
public enum CompletionCheck {
    public enum Mode: Equatable, Sendable {
        case none
        /// Look for this text on screen locally (no model call).
        case local(String)
    }

    /// What Retry sends. It is a normal command, so the session history tells the model what was attempted.
    public static let retryCommand = "Check whether the last task actually finished, and finish it if it did not."

    public static let localTimeoutMs = 2500

    /// Only tasks that changed something are checked, and only when the model said what to look for.
    public static func mode(
        planDone: Bool,
        expect: String?,
        taskChangedSomething: Bool,
        localEnabled: Bool
    ) -> Mode {
        guard planDone, taskChangedSomething else { return .none }
        let expected = (expect ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if localEnabled, !expected.isEmpty { return .local(expected) }
        return .none
    }

    /// Text to look for, most specific first. On-screen text is matched within one line, so a long expectation
    /// is also tried by its opening words.
    public static func searchTerms(for expected: String) -> [String] {
        let flat = expected
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard !flat.isEmpty else { return [] }
        var terms: [String] = []
        let full = flat.joined(separator: " ")
        if full.count <= 60 { terms.append(full) }
        if flat.count > 4 {
            terms.append(flat.prefix(4).joined(separator: " "))
        }
        if terms.isEmpty { terms.append(String(full.prefix(60))) }
        return terms
    }

    public static func unconfirmedReply(expected: String) -> String {
        let shown = expected.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60)
        return "I could not confirm that worked: I do not see \"\(shown)\" on screen. Check it, or have me retry."
    }
}
