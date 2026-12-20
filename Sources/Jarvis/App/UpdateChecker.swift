import Foundation

/// Version parsing retained for future signed Mindsurf releases. No background network checks.
public enum UpdateChecker: Sendable {
    /// How often a running app looks for a newer release.
    public static let checkInterval: TimeInterval = 24 * 60 * 60
    private static let lastCheckKey = "jarvis.lastUpdateCheckAt"

    /// Pure schedule decision: check when never checked, when the interval has passed, or when the
    /// clock moved backwards (so a bad timestamp can never suppress checks forever).
    public static func shouldCheck(now: Date, lastCheckedAt: Date?, interval: TimeInterval = checkInterval) -> Bool {
        guard let last = lastCheckedAt else { return true }
        let elapsed = now.timeIntervalSince(last)
        return elapsed < 0 || elapsed >= interval
    }

    public static var lastCheckedAt: Date? {
        get {
            let raw = UserDefaults.standard.double(forKey: lastCheckKey)
            return raw > 0 ? Date(timeIntervalSince1970: raw) : nil
        }
        set {
            if let newValue {
                UserDefaults.standard.set(newValue.timeIntervalSince1970, forKey: lastCheckKey)
            } else {
                UserDefaults.standard.removeObject(forKey: lastCheckKey)
            }
        }
    }

    private static let maxResponseBytes = 262_144

    private struct LatestReleasePayload: Decodable {
        let tag_name: String?
        let draft: Bool?
        let prerelease: Bool?
    }

    public static func parseVersion(_ raw: String, allowSuffix: Bool = false) -> [Int]? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        if allowSuffix, let cut = s.firstIndex(where: { $0 == "-" || $0 == "+" }) {
            s = String(s[..<cut])
        } else if s.contains("-") || s.contains("+") {
            return nil
        }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...4).contains(parts.count) else { return nil }
        var nums: [Int] = []
        nums.reserveCapacity(parts.count)
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(part) else {
                return nil
            }
            nums.append(n)
        }
        return nums
    }

    public static func isNewerVersion(latest: String, current: String) -> Bool {
        guard let l = parseVersion(latest),
              let c = parseVersion(current, allowSuffix: true) else {
            return false
        }
        let count = max(l.count, c.count)
        for i in 0..<count {
            let lv = i < l.count ? l[i] : 0
            let cv = i < c.count ? c[i] : 0
            if lv != cv { return lv > cv }
        }
        return false
    }

    public static func extractNewerTag(from data: Data, currentVersion: String) -> String? {
        guard !data.isEmpty, data.count <= maxResponseBytes,
              let payload = try? JSONDecoder().decode(LatestReleasePayload.self, from: data),
              payload.draft != true,
              payload.prerelease != true,
              let rawTag = payload.tag_name?.trimmingCharacters(in: .whitespacesAndNewlines),
              isNewerVersion(latest: rawTag, current: currentVersion) else {
            return nil
        }
        let stripped = (rawTag.hasPrefix("v") || rawTag.hasPrefix("V")) ? String(rawTag.dropFirst()) : rawTag
        return "v\(stripped)"
    }
}
