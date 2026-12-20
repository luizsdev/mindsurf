import Combine
import CoreGraphics
import Foundation

/// Numbered control overlays (`"show numbers"` / `"click 3"` / `"hide numbers"`) inspired by OpenSky `app/controls/numbers.js`.
/// All parsing and layout are pure and tested; clicking always re-verifies identity via `AccessibilityEngine.press` and `SafetyGate`.
public enum ControlNumbers {
    public enum Command: Equatable, Sendable {
        case show
        case hide
        case click(Int)
        case invalidNumber
    }

    public struct Badge: Identifiable, Equatable, Sendable {
        public let id: Int
        public let axID: Int
        public let title: String
        public let role: String
        public let controlFrame: CGRect
        public let badgeCenter: CGPoint

        public init(id: Int, axID: Int, title: String, role: String, controlFrame: CGRect, badgeCenter: CGPoint) {
            self.id = id
            self.axID = axID
            self.title = title
            self.role = role
            self.controlFrame = controlFrame
            self.badgeCenter = badgeCenter
        }
    }

    public static let badgeSize = CGSize(width: 26, height: 20)
    public static let maxBadges = 48

    private static let showPhrases: Set<String> = [
        "show numbers", "show control numbers", "show the numbers", "number controls",
        "mostrar números", "mostrar numeros"
    ]

    private static let hidePhrases: Set<String> = [
        "hide numbers", "hide the numbers", "clear numbers", "remove numbers",
        "esconder números", "esconder numeros"
    ]

    private static let spokenNumbers: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
        "eighteen": 18, "nineteen": 19, "twenty": 20,
        "um": 1, "uma": 1, "dois": 2, "duas": 2, "três": 3, "tres": 3, "quatro": 4, "cinco": 5,
        "seis": 6, "sete": 7, "oito": 8, "nove": 9, "dez": 10
    ]

    public static func parse(_ text: String, active: Bool) -> Command? {
        guard text.utf8.count <= 64, !text.contains(where: \.isNewline),
              !LiveSpeech.hasNegation(text),
              !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(text) else {
            return nil
        }
        let req = LiveSpeech.request(text)
        if showPhrases.contains(req) { return .show }
        if hidePhrases.contains(req) { return .hide }
        guard active else { return nil }

        let numberPrefixes = ["click number ", "press number ", "número ", "numero "]
        for prefix in numberPrefixes where req.hasPrefix(prefix) {
            let tail = String(req.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            if let value = parseNumber(tail) { return .click(value) }
            return .invalidNumber
        }

        let clickPrefixes = ["click ", "press ", "select ", "number ", "clicar ", "clica "]
        for prefix in clickPrefixes where req.hasPrefix(prefix) {
            let tail = String(req.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            if let value = parseNumber(tail) { return .click(value) }
        }
        return nil
    }

    private static func parseNumber(_ token: String) -> Int? {
        guard !token.isEmpty else { return nil }
        let value = spokenNumbers[token] ?? Int(token)
        guard let value, (1...maxBadges).contains(value) else { return nil }
        return value
    }

    /// Computes non-overlapping badge centers adjacent to visible controls, sorted top-to-bottom then left-to-right.
    static func layout(controls: [Swooplet.Control], maxCount: Int = maxBadges) -> [Badge] {
        let valid = controls
            .map { control in
                (control: control, frame: CGRect(x: control.node.x, y: control.node.y, width: control.node.w, height: control.node.h))
            }
            .filter { $0.frame.width >= 6 && $0.frame.height >= 6 }
            .sorted { a, b in
                let rowA = Int((a.frame.minY / 12.0).rounded())
                let rowB = Int((b.frame.minY / 12.0).rounded())
                if rowA != rowB { return rowA < rowB }
                return a.frame.minX < b.frame.minX
            }
            .prefix(max(0, min(maxCount, maxBadges)))

        let allFrames = valid.map(\.frame)
        var placedRects: [CGRect] = []
        var badges: [Badge] = []
        let w = badgeSize.width
        let h = badgeSize.height
        let gap: CGFloat = 4

        for (idx, item) in valid.enumerated() {
            let f = item.frame
            let candidates: [CGPoint] = [
                CGPoint(x: f.minX - gap - w / 2, y: f.midY),
                CGPoint(x: f.maxX + gap + w / 2, y: f.midY),
                CGPoint(x: f.midX, y: f.maxY + gap + h / 2),
                CGPoint(x: f.midX, y: f.minY - gap - h / 2)
            ]
            var bestCenter: CGPoint?
            var bestScore = Int.max
            for center in candidates {
                let rect = CGRect(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
                if placedRects.contains(where: { $0.intersects(rect) }) { continue }
                let overlapCount = allFrames.reduce(0) { count, other in
                    count + (other.intersects(rect) ? 1 : 0)
                }
                if overlapCount < bestScore {
                    bestScore = overlapCount
                    bestCenter = center
                    if overlapCount == 0 { break }
                }
            }
            let chosen = bestCenter ?? CGPoint(x: f.minX + w / 2, y: f.minY + h / 2)
            placedRects.append(CGRect(x: chosen.x - w / 2, y: chosen.y - h / 2, width: w, height: h))
            badges.append(Badge(
                id: idx + 1,
                axID: item.control.node.id,
                title: item.control.node.title,
                role: item.control.node.role,
                controlFrame: f,
                badgeCenter: chosen
            ))
        }
        return badges
    }
}

/// Live overlay state for numbered controls, auto-expiring after 20 s.
@MainActor
public final class ControlNumberOverlayState: ObservableObject {
    public static let shared = ControlNumberOverlayState()

    @Published public private(set) var badges: [ControlNumbers.Badge] = []
    public private(set) var targetPID: pid_t = 0
    private var expiresAt: Date = .distantPast
    private var expiryTask: Task<Void, Never>?

    private init() {}

    public var isActive: Bool {
        !badges.isEmpty && Date() < expiresAt
    }

    public func show(_ badges: [ControlNumbers.Badge], pid: pid_t, ttlSeconds: TimeInterval = 20) {
        expiryTask?.cancel()
        self.badges = badges
        self.targetPID = pid
        self.expiresAt = Date().addingTimeInterval(ttlSeconds)
        expiryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(ttlSeconds))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    public func hide() {
        expiryTask?.cancel()
        expiryTask = nil
        if !badges.isEmpty { badges = [] }
        targetPID = 0
        expiresAt = .distantPast
    }

    public func badge(for number: Int) -> ControlNumbers.Badge? {
        guard isActive else { return nil }
        return badges.first { $0.id == number }
    }
}
