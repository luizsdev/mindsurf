import Foundation
import os

/// Supplies privacy-preserving, local-only vocabulary hints (frequent browser domains and optional
/// user-edited `personal-words.txt`) to Parakeet Ultra's `setCustomVocabulary`.
/// Never makes network calls, never uploads history, and fails open to `[]` if unreadable.
public enum PersonalVocabulary {
    private static let cacheTTL: TimeInterval = 600.0 // 10 minutes
    private static let cacheLock = OSAllocatedUnfairLock(initialState: (timestamp: 0.0, terms: [String]()))

    private static let genericHostLabels: Set<String> = [
        "google", "apple", "icloud", "cloudfront", "googleapis", "gstatic", "googleusercontent",
        "jsdelivr", "unpkg", "cdnjs", "cloudflare", "amazonaws", "azureedge", "akamaized",
        "localhost", "auth", "login", "accounts", "oauth", "signin", "sso", "cdn", "static"
    ]

    private static let stripSubdomains: Set<String> = [
        "www", "m", "mobile", "app", "web", "beta", "docs", "mail"
    ]

    /// Extracts frequency-ranked brand labels from URLs (e.g. `https://app.excalidraw.com/...` -> `"Excalidraw"`).
    public static func extractDomainTerms(fromURLs urls: [String], maxTerms: Int = 40) -> [String] {
        guard maxTerms > 0, !urls.isEmpty else { return [] }
        var counts: [String: Int] = [:]
        var displayForm: [String: String] = [:]

        for raw in urls {
            guard let host = URL(string: raw)?.host?.lowercased(), !host.isEmpty else { continue }
            if host == "localhost" || host.hasSuffix(".local") { continue }
            // Skip raw IPv4/IPv6 addresses
            if host.allSatisfy({ $0.isNumber || $0 == "." || $0 == ":" || $0 == "[" || $0 == "]" }) { continue }

            var parts = host.split(separator: ".").map(String.init)
            while parts.count > 2, stripSubdomains.contains(parts[0]) {
                parts.removeFirst()
            }
            guard parts.count >= 2 else { continue }
            let brand: String
            // Handle common two-part public suffixes like `.co.uk`, `.com.br`
            if parts.count >= 3 && ["co", "com", "org", "net", "gov"].contains(parts[parts.count - 2]) && parts.last?.count == 2 {
                brand = parts[parts.count - 3]
            } else {
                brand = parts[parts.count - 2]
            }
            let clean = brand.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            guard clean.count >= 4, clean.count <= 28,
                  !genericHostLabels.contains(clean),
                  clean.contains(where: \.isLetter) else { continue }

            counts[clean, default: 0] += 1
            if displayForm[clean] == nil {
                displayForm[clean] = clean.prefix(1).uppercased() + clean.dropFirst()
            }
        }

        return counts
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .prefix(maxTerms)
            .compactMap { displayForm[$0.key] }
    }

    /// Parses one term per line from `personal-words.txt` (ignores blank lines and `#` comments).
    public static func parsePersonalWords(_ text: String, maxTerms: Int = 80) -> [String] {
        guard maxTerms > 0 else { return [] }
        var seen: Set<String> = []
        var out: [String] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            guard trimmed.count >= 3, trimmed.count <= 32 else { continue }
            let key = trimmed.lowercased()
            guard seen.insert(key).inserted else { continue }
            out.append(trimmed)
            if out.count >= maxTerms { break }
        }
        return out
    }

    public static func defaultPersonalWordsURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Mindsurf/personal-words.txt")
    }

    public static func loadPersonalWords(from url: URL? = nil, maxTerms: Int = 80) -> [String] {
        let target = url ?? defaultPersonalWordsURL()
        guard let text = try? String(contentsOf: target, encoding: .utf8) else { return [] }
        return parsePersonalWords(text, maxTerms: maxTerms)
    }

    /// Reads recent URLs from readable Chromium-family History DBs using a temporary copy + `sqlite3 -readonly`.
    /// Never triggers network calls or writes back to any browser database.
    public static func recentBrowserSiteTerms(maxTerms: Int = 30) -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/Library/Application Support/Google/Chrome/Default/History",
            "\(home)/Library/Application Support/BraveSoftware/Brave-Browser/Default/History",
            "\(home)/Library/Application Support/Arc/User Data/Default/History",
            "\(home)/Library/Application Support/Microsoft Edge/Default/History"
        ]
        var urls: [String] = []
        let fm = FileManager.default
        for dbPath in candidates where fm.isReadableFile(atPath: dbPath) {
            let tmpPath = NSTemporaryDirectory() + "mindsurf-hist-\(UUID().uuidString).sqlite"
            defer { try? fm.removeItem(atPath: tmpPath) }
            guard (try? fm.copyItem(atPath: dbPath, toPath: tmpPath)) != nil else { continue }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
            proc.arguments = ["-readonly", tmpPath, "SELECT url FROM urls ORDER BY last_visit_time DESC LIMIT 400;"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = FileHandle.nullDevice
            guard (try? proc.run()) != nil else { continue }
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { continue }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            if let text = String(data: data, encoding: .utf8) {
                urls.append(contentsOf: text.split(whereSeparator: \.isNewline).map(String.init))
            }
        }
        return extractDomainTerms(fromURLs: urls, maxTerms: maxTerms)
    }

    /// Cached combined extra names (personal words + recent browser site labels).
    public static func combinedExtraNames(maxTotal: Int = 60) -> [String] {
        let now = Date().timeIntervalSinceReferenceDate
        let cached = cacheLock.withLock { state -> [String]? in
            guard state.timestamp > 0, (now - state.timestamp) < cacheTTL else { return nil }
            return state.terms
        }
        if let cached { return cached }

        var seen: Set<String> = []
        var merged: [String] = []
        for term in loadPersonalWords() + recentBrowserSiteTerms() {
            let key = term.lowercased()
            if seen.insert(key).inserted {
                merged.append(term)
                if merged.count >= maxTotal { break }
            }
        }
        let finalMerged = merged
        cacheLock.withLock { state in
            state.timestamp = now
            state.terms = finalMerged
        }
        return finalMerged
    }
}
