import Foundation
import os

/// One model request in numbers. Times are milliseconds after it was sent. Never any text.
public struct ModelCallTiming: Codable, Equatable, Sendable {
    public var headersMs: Int?
    /// First piece of the plan, and first complete action in it.
    public var firstInputMs: Int?
    public var firstActionMs: Int?
    public var totalMs: Int?
    public var uncachedTokens: Int?
    public var cachedTokens: Int?
    public var cacheWriteTokens: Int?
    public var outputTokens: Int?
    public var uploadKB: Int?
    public var image: Bool?
    public var reusedConnection: Bool?
    /// Sent during the speaker's pause, before the command was final.
    public var draft: Bool?
}

/// One voice or typed turn, timed stage by stage. Every stage is milliseconds after the moment
/// the user stopped speaking (or pressed Return for a typed command).
public struct VoiceTurnTiming: Codable, Equatable, Sendable {
    public var id: Int
    /// Wall-clock time of the end of speech.
    public var endedSpeakingAt: Date
    /// "live", "wake", "open", "manual", "ptt" or "typed".
    public var source: String
    /// Words in the command. The text itself is never stored.
    public var wordCount: Int
    /// Speech-to-text path that produced the final transcript.
    public var sttBackend: String?
    /// Whether a valid prestarted local pass was available at commit.
    public var earlyDecode: Bool?
    /// What answered: a model name, or the local step that needed no model.
    public var handledBy: String?
    /// A model that tried first and passed the request on, so its time is not blamed on the one that finished.
    public var passedBy: String?
    /// Endpoint decided the utterance was over.
    public var commitMs: Int?
    /// Final transcript ready.
    public var sttDoneMs: Int?
    /// Command handed to the agent.
    public var dispatchMs: Int?
    /// First streamed model output.
    public var firstTokenMs: Int?
    /// First action started executing.
    public var firstActionMs: Int?
    /// Task finished.
    public var firstClickMs: Int?
    public struct Attempt: Codable, Equatable, Sendable {
        public let ms: Int
        public let outcome: String
    }
    public var attempts: [Attempt]?
    public var build: String?
    public var clickCount: Int?
    public var verifiedMs: Int?
    public var doneMs: Int?
    /// Numeric spans only. They can overlap (e.g. streamed actions during a model call).
    public var spans: [String: [Int]]?
    public var omittedFrames: Int?
    public var calls: [ModelCallTiming]?
    /// What the user said about the previous turn that acted: "rejected" or "accepted". Never the words.
    public var feedback: String?
    /// The id of the turn that feedback is about.
    public var feedbackFor: Int?
    /// Which local intent the request matched, such as "post" or "tabsRight". Never the words.
    public var intent: String?
    /// Why each further look at the screen was needed, in order. `calls` has the model calls themselves.
    public var rounds: [String]?
}

/// Records per-stage timestamps for each turn (speech end, commit, STT done, first token, first
/// action, done) so latency claims can be checked instead of guessed. Thread-safe: the model
/// stream marks `firstToken` from a background thread.
public final class StageTimingRecorder: @unchecked Sendable {
    public static let shared = StageTimingRecorder(
        persistURL: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Mindsurf/stage-timings.jsonl")
    )

    public enum Stage: String, Sendable {
        case commit, sttDone, dispatch, firstToken, firstAction, done
    }

    var activeIsLive: Bool { state.withLock { $0.active?.source == "live" || $0.active?.source == "steer" } }
    var activeIsSteering: Bool { state.withLock { $0.active?.source == "steer" } }

    func endInterrupted(_ reason: Outcome) {
        guard hasDispatchedTurn else { return }
        outcome(reason)
        finishTurn()
    }

    func beginSteering(wordCount: Int, speechEnd: Double, commit: Double) {
        endInterrupted(.redirected)
        let elapsed = max(0, now() - speechEnd)
        beginTurn(source:"steer", wordCount:wordCount, silenceMsAlreadyElapsed:Int((elapsed * 1000).rounded()))
        state.withLock { $0.active?.commitMs = Int((max(0, commit - speechEnd) * 1000).rounded()) }
        mark(.sttDone)
        mark(.dispatch)
    }

    public static let maxHistory = 50
    private static let maxPersistedLines = 200

    private struct State {
        var nextID = 1
        var active: VoiceTurnTiming?
        var activeStart: Double = 0
        var history: [VoiceTurnTiming] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let persistURL: URL?
    private let now: @Sendable () -> Double
    private let writeQueue = DispatchQueue(label: "app.mindsurf.mac.stagetimings", qos: .utility)

    public init(
        persistURL: URL? = nil,
        now: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.persistURL = persistURL
        self.now = now
    }

    /// Starts timing a turn. `silenceMsAlreadyElapsed` is how long ago speech actually ended, so
    /// the endpoint wait is part of the measurement rather than hidden before it.
    public func beginTurn(source: String, wordCount: Int, silenceMsAlreadyElapsed: Int = 0) {
        let t = now()
        let back = Double(max(0, silenceMsAlreadyElapsed)) / 1000.0
        state.withLock { st in
            let id = st.nextID
            st.nextID += 1
            st.activeStart = t - back
            st.active = VoiceTurnTiming(
                id: id,
                endedSpeakingAt: Date().addingTimeInterval(-back),
                source: source,
                wordCount: max(0, wordCount)
            )
            st.active?.build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        }
    }

    /// Records the first occurrence of `stage` for the active turn. Later marks of the same stage are ignored.
    public func mark(_ stage: Stage, backend: String? = nil, wordCount: Int? = nil, earlyDecode: Bool? = nil) {
        let t = now()
        state.withLock { st in
            guard var turn = st.active else { return }
            let ms = max(0, Int(((t - st.activeStart) * 1000.0).rounded()))
            switch stage {
            case .commit: if turn.commitMs == nil { turn.commitMs = ms }
            case .sttDone: if turn.sttDoneMs == nil { turn.sttDoneMs = ms }
            case .dispatch: if turn.dispatchMs == nil { turn.dispatchMs = ms }
            case .firstToken: if turn.dispatchMs != nil, turn.firstTokenMs == nil { turn.firstTokenMs = ms }
            case .firstAction: if turn.dispatchMs != nil, turn.firstActionMs == nil { turn.firstActionMs = ms }
            case .done: if turn.dispatchMs != nil, turn.doneMs == nil { turn.doneMs = ms }
            }
            if let earlyDecode { turn.earlyDecode = earlyDecode }
            if let backend, turn.sttBackend == nil { turn.sttBackend = backend }
            if let wordCount { turn.wordCount = max(0, wordCount) }
            st.active = turn
        }
    }

    // AX timestamps are taken at call entry and committed only on success.
    func recordClick(at uptime: Double? = nil) {
        let t = uptime ?? now()
        state.withLock { st in
            guard var turn = st.active, let dispatch = turn.dispatchMs else { return }
            let ms = Int(((t - st.activeStart) * 1000).rounded())
            guard ms >= dispatch else { return }
            turn.firstClickMs = min(ms, turn.firstClickMs ?? ms)
            // An AX call can return after the mouse-down it produced. Its later
            // completion cannot be the first action if input has already been sent.
            if turn.source == "live" || turn.source == "steer" {
                turn.firstActionMs = min(ms, turn.firstActionMs ?? ms)
            }
            turn.clickCount = (turn.clickCount ?? 0) + 1
            var attempts = turn.attempts ?? []
            if attempts.count >= 48 { attempts.removeFirst() }
            attempts.append(.init(ms: ms, outcome: "sent"))
            turn.attempts = attempts
            st.active = turn
        }
    }

    enum Outcome: String {
        case redirected, expectedText, rejected, repeatBlocked, socialBlocked, destination, visualChange, unconfirmed, noProgress, selected, cancelled
        /// The click arrived, but the page is not the kind the user asked for (e.g. not a single post).
        case wrongKind
        case mediaUnavailable, mediaVerified, mediaBlocked, alreadyAtTarget, clarification, localMismatch
        /// The page address changed after a click with no known destination.
        case pageChanged
    }

    func outcome(_ result: Outcome) {
        let t = now()
        state.withLock { st in
            guard var turn = st.active, turn.dispatchMs != nil else { return }
            var attempts = turn.attempts ?? []
            if attempts.count >= 48 { attempts.removeFirst() }
            attempts.append(.init(ms: Int(max(0,t - st.activeStart) * 1000), outcome: result.rawValue))
            turn.attempts = attempts
            st.active = turn
        }
    }

    func recordArrival() {
        let t = now()
        state.withLock { st in
            guard var turn = st.active, turn.firstClickMs != nil, turn.verifiedMs == nil else { return }
            turn.verifiedMs = Int(((t - st.activeStart) * 1000).rounded())
            st.active = turn
        }
    }

    enum Work: String {
        case ax, screenshot, planner, httpHeaders, action, verifyClick, settle, media
        case ocr, encode, triage, frameRate, clickResult, pageLoad
        /// Holo looking for one target.
        case grounding
    }

    struct Span: Sendable {
        let turnID: Int
        let work: Work
        let start: Double
    }

    func start(_ work: Work) -> Span? {
        let stamp = now()
        return state.withLock { st in
            guard let turn = st.active, turn.dispatchMs != nil else { return nil }
            return Span(turnID: turn.id, work: work, start: stamp)
        }
    }

    func end(_ span: Span?) {
        guard let span else { return }
        let elapsed = max(0, Int(((now() - span.start) * 1000).rounded()))
        state.withLock { st in
            guard st.active?.id == span.turnID else { return }
            if st.active?.spans == nil { st.active?.spans = [:] }
            let key = span.work.rawValue
            if (st.active?.spans?[key]?.count ?? 0) < 64 {
                st.active?.spans?[key, default: []].append(elapsed)
            }
        }
    }

    var activeTurnID: Int? { state.withLock { $0.active?.id } }

    /// `turnID` is the turn that was active when the request was made, so a late answer never lands on the next one.
    func record(_ call: ModelCallTiming?, draft: Bool, turnID: Int?) {
        guard var call, let turnID else { return }
        call.draft = draft
        state.withLock { [call] st in
            guard var turn = st.active, turn.id == turnID, (turn.calls?.count ?? 0) < 64 else { return }
            turn.calls = (turn.calls ?? []) + [call]
            st.active = turn
        }
    }

    func omittedFrame() {
        state.withLock { st in
            let total = (st.active?.omittedFrames ?? 0) + 1
            st.active?.omittedFrames = total
        }
    }

    /// Links the user's verdict to the last turn that clicked, if it ended within the last minute.
    func noteFeedback(_ verdict: String) {
        state.withLock { st in
            guard st.active != nil, let last = st.history.last, (last.clickCount ?? 0) > 0,
                  Date().timeIntervalSince(last.endedSpeakingAt) < 60 else { return }
            st.active?.feedback = verdict
            st.active?.feedbackFor = last.id
        }
    }

    func noteRound(_ reason: String) {
        state.withLock { st in
            guard var turn = st.active, (turn.rounds?.count ?? 0) < 64 else { return }
            turn.rounds = (turn.rounds ?? []) + [reason]
            st.active = turn
        }
    }

    func noteIntent(_ name: String) {
        state.withLock { $0.active?.intent = name }
    }

    /// Records what is answering the active turn. The last one wins, so a local step that passes a request on is replaced.
    public func noteHandler(_ name: String) {
        state.withLock { $0.active?.handledBy = name }
    }

    public func notePassed(by name: String) {
        state.withLock { $0.active?.passedBy = name }
    }

    /// True while a dispatched turn is waiting for its `done` mark.
    public var hasDispatchedTurn: Bool {
        state.withLock { $0.active?.dispatchMs != nil }
    }

    /// Drops a turn that never reached the agent (noise, empty transcript, rejected speaker).
    public func discardActiveTurn() {
        state.withLock { $0.active = nil }
    }

    /// Marks the turn done, moves it to history and returns it.
    @discardableResult
    public func finishTurn() -> VoiceTurnTiming? {
        mark(.done)
        let finished: VoiceTurnTiming? = state.withLock { st in
            guard let turn = st.active, turn.doneMs != nil else { return nil }
            st.active = nil
            st.history.append(turn)
            if st.history.count > Self.maxHistory {
                st.history.removeFirst(st.history.count - Self.maxHistory)
            }
            return turn
        }
        if let finished { persist(finished) }
        return finished
    }

    public func recent(_ limit: Int = StageTimingRecorder.maxHistory) -> [VoiceTurnTiming] {
        state.withLock { Array($0.history.suffix(max(0, limit))) }
    }

    public var latest: VoiceTurnTiming? {
        state.withLock { $0.history.last }
    }

    public func reset() {
        state.withLock { st in
            st.active = nil
            st.history.removeAll()
        }
    }

    // MARK: - Formatting

    private static func format(_ ms: Int?) -> String {
        guard let ms else { return "n/a" }
        return ms >= 1000 ? String(format: "%.1f s", Double(ms) / 1000.0) : "\(ms) ms"
    }

    /// "wake 5w: commit 460 ms, STT 560 ms (Parakeet), first token 1.0 s, first action 1.2 s, done 2.4 s"
    public static func summaryLine(_ t: VoiceTurnTiming) -> String {
        var parts: [String] = []
        if t.source != "typed" {
            parts.append("commit \(format(t.commitMs))")
            let backend = t.sttBackend.map { " (\($0))" } ?? ""
            parts.append("STT \(format(t.sttDoneMs))\(backend)")
        }
        if let first = t.firstTokenMs { parts.append("first token \(format(first))") }
        if let action = t.firstActionMs { parts.append("first action \(format(action))") }
        if let click = t.firstClickMs { parts.append("sent \(click) ms x\(t.clickCount ?? 1)") }
        if let verified = t.verifiedMs { parts.append("verified \(verified) ms") }
        parts.append("done \(format(t.doneMs))")
        if let handler = t.handledBy { parts.append("handled by \(handler)" + (t.passedBy.map { " after \($0)" } ?? "")) }
        return "\(t.source) \(t.wordCount)w: " + parts.joined(separator: ", ")
    }

    /// Median and 95th percentile of a stage across `turns`, for diagnostics.
    public static func percentiles(_ turns: [VoiceTurnTiming], stage: Stage) -> (p50: Int, p95: Int)? {
        let values: [Int] = turns.compactMap { t in
            switch stage {
            case .commit: return t.commitMs
            case .sttDone: return t.sttDoneMs
            case .dispatch: return t.dispatchMs
            case .firstToken: return t.firstTokenMs
            case .firstAction: return t.firstActionMs
            case .done: return t.doneMs
            }
        }.sorted()
        guard !values.isEmpty else { return nil }
        func pick(_ q: Double) -> Int {
            let idx = min(values.count - 1, max(0, Int((Double(values.count - 1) * q).rounded())))
            return values[idx]
        }
        return (pick(0.5), pick(0.95))
    }

    // MARK: - Persistence (JSON lines, owner-only)

    private func persist(_ turn: VoiceTurnTiming) {
        guard let persistURL else { return }
        writeQueue.async {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            guard let data = try? encoder.encode(turn), let line = String(data: data, encoding: .utf8) else { return }
            let fm = FileManager.default
            let dir = persistURL.deletingLastPathComponent()
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var lines: [String] = []
            if let existing = try? String(contentsOf: persistURL, encoding: .utf8) {
                lines = existing.split(whereSeparator: \.isNewline).map(String.init)
            }
            lines.append(line)
            if lines.count > Self.maxPersistedLines {
                lines.removeFirst(lines.count - Self.maxPersistedLines)
            }
            let content = lines.joined(separator: "\n") + "\n"
            try? Data(content.utf8).write(to: persistURL, options: [.atomic])
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: persistURL.path)
        }
    }
}
