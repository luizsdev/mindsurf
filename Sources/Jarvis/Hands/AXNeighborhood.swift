import CoreGraphics
import Foundation

/// Lightweight snapshot of a single node in an accessibility ancestor chain (`[leaf, parent, ...]`).
public struct AXElementSummary: Sendable, Equatable {
    public let role: String
    public let title: String
    public let description: String
    public let value: String
    public let frame: CGRect

    public init(
        role: String,
        title: String = "",
        description: String = "",
        value: String = "",
        frame: CGRect = .zero
    ) {
        self.role = role
        self.title = title
        self.description = description
        self.value = value
        self.frame = frame
    }

    public var bestLabel: String {
        for raw in [title, description, value] {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return ""
    }

    public var area: CGFloat {
        guard frame.width > 0, frame.height > 0 else { return 0 }
        return frame.width * frame.height
    }
}

/// Resolved semantic identity for an accessibility leaf + its owning interactive ancestor chain.
public struct AXNeighborhoodContext: Sendable, Equatable {
    public let effectiveRole: String
    public let effectiveLabel: String
    public let effectiveFrame: CGRect
    public let leafRole: String
    public let isVoteControl: Bool
    public let isSendOrSubmitControl: Bool
    public let ancestorRoles: [String]
    public let ancestorLabels: [String]

    /// True when the target role & label agree with either the leaf or its owning interactive wrapper.
    /// Handles nested `AXStaticText`/`AXImage` inside `AXLink`/`AXButton` consistently.
    public func wrapperChainAgrees(with targetRole: String, targetLabel: String) -> Bool {
        let reqRole = targetRole.trimmingCharacters(in: .whitespacesAndNewlines)
        let roleMatches = reqRole.isEmpty
            || reqRole == effectiveRole
            || reqRole == leafRole
            || ancestorRoles.contains(reqRole)
        guard roleMatches else { return false }

        let reqLabel = targetLabel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if reqLabel.isEmpty { return true }
        let effLow = effectiveLabel.lowercased()
        if effLow == reqLabel || effLow.contains(reqLabel) || reqLabel.contains(effLow) && !effLow.isEmpty {
            return true
        }
        return ancestorLabels.contains { label in
            let low = label.lowercased()
            return !low.isEmpty && (low == reqLabel || low.contains(reqLabel) || reqLabel.contains(low))
        }
    }
}

/// Walks up to 6 accessibility ancestors to resolve owning interactive control identity,
/// vote/social safety signals, and send/submit semantics — replacing fragmented wrapper checks.
public enum AXNeighborhood {
    public static let maxAncestorDepth = 6
    public static let maxContainmentAreaRatio: CGFloat = 6.0

    public static let interactiveRoles: Set<String> = [
        "AXButton",
        "AXLink",
        "AXMenuItem",
        "AXCheckBox",
        "AXRadioButton",
        "AXPopUpButton",
        "AXTab",
        "AXTextField",
        "AXTextArea",
        "AXComboBox"
    ]

    private static let voteKeywords: [String] = [
        "upvote", "downvote", "up vote", "down vote", "like", "dislike", "curtir", "votar"
    ]

    private static let sendKeywords: [String] = [
        "send", "enviar", "submit", "post", "publicar", "reply", "responder"
    ]

    /// Resolves semantic context from `[leaf, parent, grandparent, ...]`.
    public static func resolve(chain rawChain: [AXElementSummary]) -> AXNeighborhoodContext {
        let chain = Array(rawChain.prefix(maxAncestorDepth))
        guard let leaf = chain.first else {
            return AXNeighborhoodContext(
                effectiveRole: "",
                effectiveLabel: "",
                effectiveFrame: .zero,
                leafRole: "",
                isVoteControl: false,
                isSendOrSubmitControl: false,
                ancestorRoles: [],
                ancestorLabels: []
            )
        }

        let leafArea = leaf.area
        var owner: AXElementSummary = leaf

        if !interactiveRoles.contains(leaf.role) {
            for candidate in chain.dropFirst() {
                guard interactiveRoles.contains(candidate.role) else { continue }
                if leafArea > 0, candidate.area > 0, candidate.area > leafArea * maxContainmentAreaRatio {
                    continue
                }
                owner = candidate
                break
            }
        }

        var effectiveLabel = leaf.bestLabel
        if effectiveLabel.isEmpty {
            effectiveLabel = owner.bestLabel
        }
        if effectiveLabel.isEmpty {
            for candidate in chain.dropFirst() {
                if leafArea > 0, candidate.area > 0, candidate.area > leafArea * maxContainmentAreaRatio {
                    continue
                }
                let label = candidate.bestLabel
                if !label.isEmpty {
                    effectiveLabel = label
                    break
                }
            }
        }

        let nearLabels = chain.prefix(3).map { $0.bestLabel }.filter { !$0.isEmpty }
        let nearLower = nearLabels.map { $0.lowercased() }
        let isVote = nearLower.contains { label in
            voteKeywords.contains { matchesWholeToken($0, in: label) }
        }

        let ownerLabelLower = owner.bestLabel.lowercased()
        let effectiveLower = effectiveLabel.lowercased()
        let isSend = (interactiveRoles.contains(owner.role) || interactiveRoles.contains(leaf.role))
            && sendKeywords.contains {
                matchesWholeToken($0, in: ownerLabelLower) || matchesWholeToken($0, in: effectiveLower)
            }

        let effectiveFrame = owner.frame == .zero ? leaf.frame : owner.frame

        return AXNeighborhoodContext(
            effectiveRole: owner.role,
            effectiveLabel: effectiveLabel,
            effectiveFrame: effectiveFrame,
            leafRole: leaf.role,
            isVoteControl: isVote,
            isSendOrSubmitControl: isSend,
            ancestorRoles: chain.map(\.role),
            ancestorLabels: nearLabels
        )
    }

    private static func matchesWholeToken(_ token: String, in text: String) -> Bool {
        guard !text.isEmpty else { return false }
        if text == token { return true }
        let parts = text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if token.contains(" ") {
            return text.contains(token)
        }
        return parts.contains(token)
    }
}
