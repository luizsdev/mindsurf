import AppKit
import Foundation

/// Three plainly named effort levels for the main Settings view. The exact five-level setting
/// stays available under Advanced; on the recommended provider "Lowest" and "Low" are the same
/// thing, which made the old five-way picker confusing.
public enum SimpleEffortLevel: String, CaseIterable, Identifiable, Sendable {
    case fast
    case balanced
    case thorough

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fast: return "Fast"
        case .balanced: return "Balanced"
        case .thorough: return "Thorough"
        }
    }

    public var detail: String {
        switch self {
        case .fast: return "Acts right away. Best for everyday commands."
        case .balanced: return "Thinks a little before acting. Better on multi-step tasks."
        case .thorough: return "Thinks carefully before acting. Slower and costs more."
        }
    }

    /// The exact effort this level selects.
    public var effort: ReasoningEffortLevel {
        switch self {
        case .fast: return .lowest
        case .balanced: return .medium
        case .thorough: return .high
        }
    }

    /// The level that best describes an exact effort setting (including ones only reachable in Advanced).
    public init(effort: ReasoningEffortLevel) {
        switch effort {
        case .lowest, .low: self = .fast
        case .medium: self = .balanced
        case .high, .max: self = .thorough
        }
    }
}

/// Compatibility with phrase preferences from earlier releases. No voice trigger uses this type.
public enum WakePhraseChoice: Hashable, Sendable {
    case preset(String)
    case custom

    /// Which picker entry a stored wake word belongs to.
    public static func from(wakeWord: String, presets: [String] = VoiceLexicon.active.wake.selectablePhrases) -> WakePhraseChoice {
        let normalized = wakeWord.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        if presets.contains(normalized) { return .preset(normalized) }
        return .custom
    }

    public static func displayName(forPreset preset: String) -> String {
        preset.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}

/// The process's own memory use as the kernel accounts it. `footprint` is the number Activity
/// Monitor shows as "Memory" and the one macOS uses for memory pressure; the graphics and neural
/// figures are the parts of it tagged as GPU surfaces and Neural Engine buffers.
public struct ProcessMemorySnapshot: Sendable, Equatable {
    public var footprintBytes: UInt64
    public var footprintPeakBytes: UInt64
    public var residentBytes: UInt64
    public var compressedBytes: UInt64
    public var graphicsBytes: UInt64
    public var neuralBytes: UInt64

    public init(
        footprintBytes: UInt64,
        footprintPeakBytes: UInt64,
        residentBytes: UInt64,
        compressedBytes: UInt64,
        graphicsBytes: UInt64,
        neuralBytes: UInt64
    ) {
        self.footprintBytes = footprintBytes
        self.footprintPeakBytes = footprintPeakBytes
        self.residentBytes = residentBytes
        self.compressedBytes = compressedBytes
        self.graphicsBytes = graphicsBytes
        self.neuralBytes = neuralBytes
    }

    /// Reads the current figures, or nil if the kernel refuses.
    public static func current() -> ProcessMemorySnapshot? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kerr: kern_return_t = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard kerr == KERN_SUCCESS else { return nil }
        // Older kernels fill only part of the struct; a field past `count` stays unknown (0).
        let filledBytes = Int(count) * MemoryLayout<integer_t>.size
        func ledger(_ key: KeyPath<task_vm_info_data_t, Int64>) -> UInt64 {
            guard let offset = MemoryLayout<task_vm_info_data_t>.offset(of: key),
                  offset + MemoryLayout<Int64>.size <= filledBytes else { return 0 }
            return UInt64(max(0, info[keyPath: key]))
        }
        return ProcessMemorySnapshot(
            footprintBytes: info.phys_footprint,
            footprintPeakBytes: ledger(\.ledger_phys_footprint_peak),
            residentBytes: info.resident_size,
            compressedBytes: info.compressed,
            graphicsBytes: ledger(\.ledger_tag_graphics_footprint),
            neuralBytes: ledger(\.ledger_tag_neural_footprint)
        )
    }

    /// Megabytes with one decimal, e.g. "412.3 MB".
    public static func megabytes(_ bytes: UInt64) -> String {
        String(format: "%.1f MB", Double(bytes) / 1_048_576.0)
    }

    /// Rows for the "Memory" section of Copy Diagnostics.
    public var diagnosticsRows: [(String, String)] {
        var rows: [(String, String)] = [("footprint", Self.megabytes(footprintBytes))]
        if footprintPeakBytes > 0 {
            rows.append(("footprint peak since launch", Self.megabytes(footprintPeakBytes)))
        }
        rows.append(("resident", Self.megabytes(residentBytes)))
        rows.append(("compressed", Self.megabytes(compressedBytes)))
        rows.append(("graphics (in footprint)", Self.megabytes(graphicsBytes)))
        rows.append(("neural engine (in footprint)", Self.megabytes(neuralBytes)))
        return rows
    }
}

/// Builds the text behind "Copy Diagnostics": stage timings, model versions, non-secret settings
/// and the recent log. It is meant to be pasted into a public issue, so it never includes API
/// keys, and what was said or replied is reduced to word counts.
public enum DiagnosticsReport {

    /// Log prefixes whose remainder is something the user said, typed, or was told.
    private static let spokenPrefixes: [String] = [
        "User:", "Mindsurf:", "Mindsurf (hidden):", "Jarvis:", "Jarvis (hidden):", "Steer:", "STT", "Live dictated", "Live scrolled",
        "Mid-task triage", "Speculative"
    ]

    /// Replaces the spoken or replied part of a log line with a word count.
    public static func redactLogLine(_ line: String) -> String {
        // Lines look like "[12:34:56] User: open my bank statement".
        var stamp = ""
        var body = line
        if line.hasPrefix("["), let close = line.firstIndex(of: "]") {
            stamp = String(line[...close]) + " "
            body = String(line[line.index(after: close)...]).trimmingCharacters(in: .whitespaces)
        }
        for prefix in spokenPrefixes where body.hasPrefix(prefix) {
            guard let colon = body.range(of: ": ") else { break }
            // The head of an STT line can quote a rejected transcript ("clipped '...'"): drop it too.
            var head = String(body[..<colon.lowerBound])
            if let quote = head.firstIndex(of: "'") {
                head = String(head[..<quote]).trimmingCharacters(in: .whitespaces) + " [text])"
            }
            let text = body[colon.upperBound...]
            let words = text.split(whereSeparator: { $0.isWhitespace }).count
            return "\(stamp)\(head): [\(words) words]"
        }
        return stamp + body
    }

    public struct Snapshot: Sendable {
        public var appVersion: String
        public var build: String
        public var osVersion: String
        public var settings: [(String, String)]
        public var models: [(String, String)]
        public var permissions: [(String, String)]
        public var timings: [VoiceTurnTiming]
        public var lastError: String?
        public var recentLog: [String]
        /// Process memory at the moment of copying, plus what Mindsurf was doing then.
        public var memory: [(String, String)]

        public init(
            appVersion: String,
            build: String,
            osVersion: String,
            settings: [(String, String)],
            models: [(String, String)],
            permissions: [(String, String)],
            timings: [VoiceTurnTiming],
            lastError: String?,
            recentLog: [String],
            memory: [(String, String)] = []
        ) {
            self.appVersion = appVersion
            self.build = build
            self.osVersion = osVersion
            self.settings = settings
            self.models = models
            self.permissions = permissions
            self.timings = timings
            self.lastError = lastError
            self.recentLog = recentLog
            self.memory = memory
        }
    }

    /// Renders a snapshot as plain text (pure, so the redaction is testable).
    public static func render(_ snapshot: Snapshot, logLineLimit: Int = 40, timingLimit: Int = 10) -> String {
        var out: [String] = []
        out.append("Mindsurf diagnostics")
        out.append("Version: \(snapshot.appVersion) (\(snapshot.build))")
        out.append("macOS: \(snapshot.osVersion)")
        out.append("")

        func section(_ title: String, _ rows: [(String, String)]) {
            guard !rows.isEmpty else { return }
            out.append("\(title):")
            for (key, value) in rows {
                out.append("  \(key): \(value)")
            }
            out.append("")
        }
        section("Settings", snapshot.settings)
        section("Models", snapshot.models)
        section("Memory", snapshot.memory)
        section("Permissions", snapshot.permissions)

        out.append("Stage timings (ms after end of speech):")
        if snapshot.timings.isEmpty {
            out.append("  none recorded yet")
        } else {
            for stage in [StageTimingRecorder.Stage.commit, .sttDone, .firstToken, .firstAction, .done] {
                if let stats = StageTimingRecorder.percentiles(snapshot.timings, stage: stage) {
                    out.append("  \(stage.rawValue): p50 \(stats.p50), p95 \(stats.p95) (n=\(snapshot.timings.count))")
                }
            }
            for timing in snapshot.timings.suffix(max(0, timingLimit)) {
                out.append("  \(StageTimingRecorder.summaryLine(timing))")
            }
        }
        out.append("")

        if let lastError = snapshot.lastError, !lastError.isEmpty {
            out.append("Last problem: \(lastError)")
            out.append("")
        }

        out.append("Recent log (what was said or replied is shown as word counts):")
        let lines = snapshot.recentLog.suffix(max(0, logLineLimit))
        if lines.isEmpty {
            out.append("  empty")
        } else {
            for line in lines {
                out.append("  " + redactLogLine(line))
            }
        }
        return out.joined(separator: "\n") + "\n"
    }

    /// Pure provider setup/readiness summary for diagnostics (never exposes API keys or private custom URLs).
    public static func providerReadinessSummary(
        providerChoice: LLMProviderChoice,
        hasAnthropicKey: Bool,
        hasOpenAIKey: Bool,
        hasOpenRouterKey: Bool,
        hasGeminiKey: Bool = false,
        hasCustomKey: Bool,
        openRouterModelID: String,
        customBaseURL: String,
        customModelID: String
    ) -> String {
        switch providerChoice {
        case .codex: return "ChatGPT plan via Codex CLI"
        case .anthropic, .auto:
            return hasAnthropicKey ? "ready" : "missing key"
        case .openAI:
            return hasOpenAIKey ? "ready" : "missing key"
        case .gemini:
            return hasGeminiKey ? "ready" : "missing key"
        case .openRouter:
            if !hasOpenRouterKey { return "missing key" }
            let model = openRouterModelID.trimmingCharacters(in: .whitespacesAndNewlines)
            return model.isEmpty ? "missing model" : "ready (\(model))"
        case .custom:
            let model = customModelID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !model.isEmpty else { return "missing model" }
            let isLocal = CustomOpenAIClient.resolvedEndpointURL(from: customBaseURL)
                .map(CustomOpenAIClient.isLocalEndpoint) ?? false
            if hasCustomKey || isLocal {
                return isLocal ? "ready (local)" : "ready"
            }
            return "missing key"
        }
    }

    @MainActor
    public static func snapshot(from state: AppState) -> Snapshot {
        func onOff(_ value: Bool) -> String { value ? "on" : "off" }
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String) ?? "dev"
        let build = (info?["CFBundleVersion"] as? String) ?? "dev"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let lexicon = VoiceLexicon.active
        let providerSetup = providerReadinessSummary(
            providerChoice: state.providerChoice,
            hasAnthropicKey: state.hasAnthropicKey,
            hasOpenAIKey: state.hasOpenAIKey,
            hasOpenRouterKey: state.hasOpenRouterKey,
            hasGeminiKey: state.hasGeminiKey,
            hasCustomKey: state.hasCustomKey,
            openRouterModelID: state.openRouterModelID,
            customBaseURL: state.customBaseURL,
            customModelID: state.customModelID
        )

        // Never the endpoint URL or model ID of a custom provider: both can carry private hostnames.
        let settings: [(String, String)] = [
            ("provider", state.providerChoice.rawValue),
            ("provider setup", providerSetup),
            ("effort", state.reasoningEffort.rawValue),
            ("live", onOff(state.isLiveMode)),
            ("push to talk active", onOff(state.isHoldingToTalk)),
            ("stt mode", state.sttMode.rawValue),
            ("voice reply", state.voiceReplyChoice.rawValue),
            ("voice reply engine", String(describing: DarianTTSPlayer.resolvedEngine(for: state.voiceReplyChoice))),
            ("barge-in", onOff(state.enableTTSBargeIn)),
            ("silero vad", onOff(state.useSileroVAD)),
            ("smart turn", onOff(state.useSmartTurn)),
            ("voice id", onOff(state.useSpeakerVerification)),
            ("echo cancellation", onOff(state.useSpeechEnhancement)),
            ("local addressee filter", onOff(state.useLocalAddresseeFilter)),
            ("pause live during media", onOff(state.requireWakeWordDuringMedia)),
            ("microphone", state.preferredInputDeviceUID.isEmpty ? "system default" : "pinned"),
            ("prefer built-in mic with bluetooth", onOff(state.preferBuiltInMicWithBluetooth)),
            ("push to talk", state.pushToTalkTrigger.rawValue),
            ("abort hotkey", state.abortHotkey.rawValue),
            ("command bar hotkey", state.notchBarHotkey.rawValue),
            ("swooplet", state.swoopletMode.rawValue),
            ("gemini live", onOff(state.geminiLive)),
            ("gemini live actions", onOff(state.geminiLiveActs)),
            ("dock icon", onOff(state.showInDock)),
            ("pill placement", state.statusPillPlacement.rawValue),
            ("privacy shield", onOff(state.enablePrivacyShield)),
            ("confirm risky actions", onOff(state.requireVoiceConfirmation)),
            ("background mode", onOff(state.backgroundModeEnabled)),
            ("cdp", onOff(state.enableBrowserCDP)),
            ("chimes", onOff(state.enableChimes)),
            ("locale packs", lexicon.activeLanguages.isEmpty ? "none" : lexicon.activeLanguages.joined(separator: ",")),
            ("power", VoicePowerPolicy.current.summary)
        ]
        let models: [(String, String)] = [
            ("earlybird", state.isEarlybirdAvailable ? "bundled" : "missing"),
            ("parakeet", "\(state.parakeetModelChoice.rawValue) \(state.isParakeetInstalled ? "installed" : "not installed")\(state.isParakeetLoadedInRAM ? ", loaded" : "")"),
            ("silero vad", state.isSileroVADInstalled ? "installed" : "not installed"),
            ("smart turn", state.isSmartTurnInstalled ? "installed" : "not installed"),
            ("voice id", "\(state.isSpeakerModelInstalled ? "installed" : "not installed")\(state.isSpeakerEnrolled ? ", enrolled" : "")"),
            ("echo cancellation", state.isEnhancerModelInstalled ? "installed" : "not installed"),
            ("voice lexicon schema", "\(lexicon.lexicon.schemaVersion)")
        ]
        let permissions: [(String, String)] = [
            ("microphone", onOff(state.permissions.microphone)),
            ("accessibility", onOff(state.permissions.accessibility)),
            ("screen recording", onOff(state.permissions.screenRecording)),
            ("input monitoring", onOff(state.permissions.inputMonitoring)),
            ("event tap", InputInjector.shared.eventTapHealth.rawValue),
            ("microphone failure", state.micFailureNote == nil ? "none" : "yes")
        ]
        // What was on screen and loaded at the moment of copying, so two reports can be compared.
        var memory: [(String, String)] = ProcessMemorySnapshot.current()?.diagnosticsRows
            ?? [("footprint", "unavailable")]
        memory.append(("phase", state.phase.rawValue))
        memory.append(("session awake", onOff(state.isSessionAwake)))
        memory.append(("parakeet in RAM", onOff(state.isParakeetLoadedInRAM)))
        memory.append(("reply card", onOff(!(state.replyText?.isEmpty ?? true))))
        memory.append(("drawings", "\(state.drawings.count)"))
        memory.append(("background preview", onOff(state.backgroundPiPThumbnail != nil)))
        return Snapshot(
            appVersion: version,
            build: build,
            osVersion: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            settings: settings,
            models: models,
            permissions: permissions,
            timings: StageTimingRecorder.shared.recent(),
            lastError: state.lastErrorSummary,
            recentLog: state.recentLog,
            memory: memory
        )
    }

    /// Copies the report to the clipboard and returns it.
    @MainActor
    @discardableResult
    public static func copyToClipboard(from state: AppState) -> String {
        let text = render(snapshot(from: state))
        NSPasteboard.general.clearContents()
        _ = NSPasteboard.general.setString(text, forType: .string)
        return text
    }
}

/// Detects the provider for a pasted API key from its documented prefix (OpenSky `app/ai.js`).
public enum APIKeyAutoDetect {
    public static func provider(for rawKey: String) -> LLMProviderChoice? {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        if key.hasPrefix("sk-ant-") { return .anthropic }
        if key.hasPrefix("sk-or-") { return .openRouter }
        if key.hasPrefix("AIza") || key.hasPrefix("AQ.") { return .gemini }
        if key.hasPrefix("sk-proj-") || key.hasPrefix("sk-") { return .openAI }
        return nil
    }
}

/// Checks whether a Mindsurf command bar shortcut collides with common macOS system shortcuts
/// stored in `com.apple.symbolichotkeys` (OpenSky `app/hotkey.js`).
public enum SystemHotkeyConflicts {
    private static let cmdMask = 1_048_576
    private static let optMask = 524_288
    private static let ctrlMask = 262_144
    private static let shiftMask = 131_072
    private static let relevantMask = cmdMask | optMask | ctrlMask | shiftMask

    private static let knownShortcuts: [(id: String, name: String)] = [
        ("64", "macOS Spotlight"),
        ("65", "Finder search"),
        ("60", "Select previous input source"),
        ("61", "Select next input source")
    ]

    public static func warning(for hotkey: NotchBarHotkey) -> String? {
        guard let entries = UserDefaults(suiteName: "com.apple.symbolichotkeys")?
            .dictionary(forKey: "AppleSymbolicHotKeys") else {
            return nil
        }
        return warning(for: hotkey, symbolicHotKeys: entries)
    }

    public static func warning(for hotkey: NotchBarHotkey, symbolicHotKeys: [String: Any]) -> String? {
        let target = signature(for: hotkey)
        for shortcut in knownShortcuts {
            guard let entry = symbolicHotKeys[shortcut.id] as? [String: Any],
                  (entry["enabled"] as? Bool) == true,
                  let value = entry["value"] as? [String: Any],
                  let params = value["parameters"] as? [Any],
                  params.count >= 3,
                  let keyCode = (params[1] as? NSNumber)?.intValue,
                  let flags = (params[2] as? NSNumber)?.intValue else {
                continue
            }
            if keyCode == target.keyCode && (flags & relevantMask) == target.modifiers {
                return "Conflicts with \(shortcut.name). Change one of them in System Settings → Keyboard Shortcuts."
            }
        }
        return nil
    }

    private static func signature(for hotkey: NotchBarHotkey) -> (keyCode: Int, modifiers: Int) {
        switch hotkey {
        case .optionSpace: return (49, optMask)
        case .cmdShiftSpace: return (49, cmdMask | shiftMask)
        case .ctrlSpace: return (49, ctrlMask)
        case .optionJ: return (38, optMask)
        }
    }
}
