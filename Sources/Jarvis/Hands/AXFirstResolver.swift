import CoreGraphics
import Foundation

/// Resolves unambiguous accessibility targets BEFORE calling local pixel grounding (Holo).
/// Returns `nil` whenever zero candidates match, multiple candidates tie without a disambiguating
/// planner hint, or a short target could collide with a neighbour — deferring safely to vision.
public enum AXFirstResolver {
    /// Maximum distance (points) from a planner hint to break an exact-title tie.
    public static let hintBreakMaxDistance: CGFloat = 48.0
    /// Minimum separation (points) the runner-up tied candidate must be from the planner hint.
    public static let hintBreakRunnerUpMinDistance: CGFloat = 96.0

    public static func uniqueMatch(
        wanted rawWanted: String,
        in nodes: [AXNodeSnapshot],
        hint: CGPoint? = nil
    ) -> AXNodeSnapshot? {
        let wanted = rawWanted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty, !nodes.isEmpty else { return nil }

        let isShort = wanted.count <= 2
        var scored: [(node: AXNodeSnapshot, score: Int, exact: Bool)] = []
        for node in nodes {
            let title = node.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            let exact = title.caseInsensitiveCompare(wanted) == .orderedSame
            if isShort {
                guard exact else { continue }
                scored.append((node, 100, true))
            } else {
                let fit = NamedPlace.fit(wanted, title)
                guard fit > 0 else { continue }
                scored.append((node, fit, exact))
            }
        }
        guard !scored.isEmpty else { return nil }

        // Prefer exact case-insensitive matches whenever any exist.
        let exactMatches = scored.filter(\.exact)
        let pool = exactMatches.isEmpty ? scored : exactMatches

        let sorted = pool.sorted { $0.score > $1.score }
        if sorted.count == 1 {
            return sorted[0].node
        }
        if sorted[0].score > sorted[1].score {
            return sorted[0].node
        }

        // Tied top score: only break the tie when a planner hint sits squarely on one candidate
        // and clearly far from every other tied candidate.
        guard let hint else { return nil }
        let topScore = sorted[0].score
        let tied = sorted.filter { $0.score == topScore }
        let byDistance = tied.map { (node: $0.node, dist: hypot($0.node.center.x - hint.x, $0.node.center.y - hint.y)) }
            .sorted { $0.dist < $1.dist }
        guard byDistance.count >= 2,
              byDistance[0].dist <= hintBreakMaxDistance,
              byDistance[1].dist > hintBreakRunnerUpMinDistance else {
            return nil
        }
        return byDistance[0].node
    }
}
