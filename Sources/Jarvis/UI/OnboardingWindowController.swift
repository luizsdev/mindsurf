import AppKit
import AVFoundation
import Security
import ServiceManagement
import Speech
import SwiftUI

/// Neutral first-run & voice-pack setup window matching macOS Light/Dark appearance automatically.
@MainActor
public final class OnboardingWindowController: NSObject, NSWindowDelegate {
    public static let shared = OnboardingWindowController()

    private var window: NSWindow?

    private override init() {
        super.init()
    }

    /// Returns `true` when required voice-pack downloads are still missing for the selected STT and VAD settings.
    /// Earlybird and Parakeet require Parakeet; Apple Speech and cloud modes do not.
    /// Silero VAD is only required when Smart Speech Detection (`useSileroVAD`) is enabled.
    public nonisolated static func needsVoicePack(
        sttMode: STTProviderMode,
        isParakeetInstalled: Bool,
        isSileroVADInstalled: Bool,
        useSileroVAD: Bool = true
    ) -> Bool {
        let needsSilero = useSileroVAD && !isSileroVADInstalled
        let needsParakeet: Bool
        switch sttMode {
        case .earlybird, .parakeet:
            needsParakeet = !isParakeetInstalled
        case .appleLocal, .openAI, .groq:
            needsParakeet = false
        }
        return needsSilero || needsParakeet
    }

    /// Title of the voice step's main button. Bundled Earlybird can hear the first command,
    /// so setup finishes without waiting for the optional voice pack (Benson does the same).
    public nonisolated static func voiceStepPrimaryTitle(
        sttMode: STTProviderMode,
        isParakeetInstalled: Bool,
        isSileroVADInstalled: Bool,
        useSileroVAD: Bool = true,
        isDownloading: Bool,
        hasDownloadError: Bool = false
    ) -> String {
        _ = (sttMode, isParakeetInstalled, isSileroVADInstalled, useSileroVAD, isDownloading, hasDownloadError)
        return "Finish Setup"
    }

    private nonisolated static let pendingVoicePackKey = "mindsurf.onboarding.voicePackPending"

    public nonisolated static var isVoicePackPendingFromSetup: Bool {
        get { UserDefaults.standard.bool(forKey: pendingVoicePackKey) }
        set { UserDefaults.standard.set(newValue, forKey: pendingVoicePackKey) }
    }

    /// Starts missing voice-pack downloads. Voice keeps using Earlybird until they finish.
    public static func startMissingVoicePackDownloads(_ state: AppState) {
        let missing = needsVoicePack(
            sttMode: state.sttMode,
            isParakeetInstalled: state.isParakeetInstalled,
            isSileroVADInstalled: state.isSileroVADInstalled,
            useSileroVAD: state.useSileroVAD
        )
        guard missing else {
            isVoicePackPendingFromSetup = false
            return
        }
        isVoicePackPendingFromSetup = true
        if state.useSileroVAD && !state.isSileroVADInstalled && !state.isSileroVADDownloading {
            SileroVADController.shared.downloadAndLoad()
        }
        if (state.sttMode == .earlybird || state.sttMode == .parakeet) && !state.isParakeetInstalled && !state.isParakeetDownloading {
            ParakeetLocalSTT.shared.downloadModel()
        }
    }

    public static func resumeBackgroundVoicePackIfNeeded(_ state: AppState) {
        guard state.hasCompletedOnboarding, isVoicePackPendingFromSetup else { return }
        state.appendLog("Voice pack: resuming the download started during setup")
        startMissingVoicePackDownloads(state)
    }

    /// Returns the initial onboarding step to auto-present on launch (`0` = Welcome, `3` = Voice Pack),
    /// or `nil` when onboarding should stay hidden.
    /// Never reopens onboarding once `hasCompletedOnboarding` is true.
    public nonisolated static func autoPresentStep(
        hasCompletedOnboarding: Bool,
        needsSetup: Bool,
        needsVoicePack: Bool
    ) -> Int? {
        if hasCompletedOnboarding { return nil }
        if needsSetup { return 0 }
        if needsVoicePack { return 3 }
        return nil
    }

    public func show(startStep: Int = 0) {
        if let existing = window {
            existing.delegate = nil
            existing.close()
            window = nil
        }

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 600),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isMovableByWindowBackground = true
        win.isOpaque = false
        win.backgroundColor = .clear
        win.isReleasedWhenClosed = false
        win.standardWindowButton(.miniaturizeButton)?.isHidden = true
        win.standardWindowButton(.zoomButton)?.isHidden = true
        win.delegate = self

        let rootView = OnboardingRootView(
            appState: AppState.shared,
            initialStep: startStep,
            onClose: { [weak self] in
                self?.close()
            }
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(x: 0, y: 0, width: 460, height: 600)
        win.contentView = hosting
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate()
        self.window = win
    }

    public func close() {
        window?.close()
        window = nil
    }

    public func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

// MARK: - Setup palette, mapped to MindsurfTheme

private struct OnboardingPalette {
    var surface: Color { MindsurfTheme.card }
    var fieldBg: Color { MindsurfTheme.well }

    var border: Color { Color.clear }
    var borderStrong: Color { Color.primary.opacity(0.28) }

    var textPrimary: Color { Color.primary }
    var textSecondary: Color { MindsurfTheme.textSecondary }
    var textTertiary: Color { MindsurfTheme.textSecondary }

    var primaryFg: Color { Color.white }
    var primaryMutedFg: Color { Color.primary.opacity(0.85) }

    var secondaryFg: Color { Color.primary.opacity(0.85) }

    var segmentTrack: Color { Color.primary.opacity(0.06) }
    var segmentSelectedFg: Color { Color.white }

    var dotActive: Color { MindsurfTheme.accent }
    var dotInactive: Color { Color.primary.opacity(0.18) }

    var badgeBg: Color { Color.primary.opacity(0.07) }
    var badgeFg: Color { MindsurfTheme.textSecondary }

    var iconTileBg: Color { MindsurfTheme.accent.opacity(0.12) }
    var iconTileFg: Color { MindsurfTheme.accent }

    var replyCardBg: Color { MindsurfTheme.card }
    var replyCardShadow: Color { Color.clear }
}

private enum OnboardingProvider: String, CaseIterable, Identifiable {
    case anthropic = "Anthropic"
    case openAI = "OpenAI"
    case gemini = "Gemini"
    case openRouter = "OpenRouter"
    case codex = "Codex"
    case local = "Local"
    var id: String { rawValue }
}

private enum OnboardingCloudSTT: String, CaseIterable, Identifiable {
    case openAI = "OpenAI"
    case groq = "Groq"
    var id: String { rawValue }
}

private enum OnboardingPreviewStage: Equatable {
    case idle, listening, thinking, opening, replied
}

// MARK: - Root View

struct OnboardingRootView: View {
    @ObservedObject var appState: AppState
    let initialStep: Int
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step: Int
    @State private var goingForward: Bool = true

    // Step 0 preview
    @State private var previewStage: OnboardingPreviewStage = .idle
    @State private var previewTask: Task<Void, Never>?

    // Step 1 provider / API key
    @State private var provider: OnboardingProvider
    @State private var apiKeyInput: String = ""
    @State private var localHostInput: String
    @State private var localModelInput: String
    @State private var localKeyInput: String = ""
    @State private var keyError: String? = nil
    @State private var isCheckingKey: Bool = false
    /// Set after a key was rejected once, so a second press continues anyway.
    @State private var allowContinueDespiteKeyProblem: Bool = false
    @State private var lastRejectedKey: String? = nil
    @State private var keyValidationGeneration: Int = 0

    // Step 3 voice pack
    @State private var useCloudSTT: Bool
    @State private var voiceModeEditedByUser: Bool = false
    @State private var cloudSTT: OnboardingCloudSTT
    @State private var groqKeyInput: String = ""
    @State private var downloadError: String? = nil
    @State private var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)
    @State private var launchAtLoginNote: String? = nil

    init(appState: AppState, initialStep: Int, onClose: @escaping () -> Void) {
        self.appState = appState
        self.initialStep = initialStep
        self.onClose = onClose
        self._step = State(initialValue: initialStep)
        let initialProv: OnboardingProvider = {
            switch appState.providerChoice {
            case .openAI: return .openAI
            case .openRouter: return .openRouter
            case .gemini: return .gemini
            case .codex: return .codex
            case .custom: return .local
            case .anthropic, .auto: return .anthropic
            }
        }()
        self._provider = State(initialValue: initialProv)
        let savedURL = appState.customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let isLocal = CustomOpenAIClient.resolvedEndpointURL(from: savedURL).map(CustomOpenAIClient.isLocalEndpoint) ?? false
        self._localHostInput = State(initialValue: isLocal ? savedURL : "http://localhost:11434/v1")
        let savedModel = appState.customModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        self._localModelInput = State(initialValue: isLocal && !savedModel.isEmpty ? savedModel : "qwen3.5:9b")
        let startsCloud = (appState.sttMode == .openAI || appState.sttMode == .groq)
        self._useCloudSTT = State(initialValue: startsCloud)
        self._cloudSTT = State(initialValue: appState.sttMode == .groq ? .groq : .openAI)
    }

    private var isDark: Bool { colorScheme == .dark }
    private var p: OnboardingPalette { OnboardingPalette() }

    private var selectedKeySaved: Bool {
        switch provider {
        case .anthropic: return appState.hasAnthropicKey
        case .openAI: return appState.hasOpenAIKey
        case .openRouter: return appState.hasOpenRouterKey
        case .gemini: return appState.hasGeminiKey
        case .codex: return appState.codexEnabled
        case .local:
            let modelOK = !localModelInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let endpointOK = CustomOpenAIClient.resolvedEndpointURL(from: localHostInput).map(CustomOpenAIClient.isLocalEndpoint) ?? false
            return modelOK && endpointOK
        }
    }

    private var hasKeyOrLocalReady: Bool {
        if selectedKeySaved { return true }
        if provider == .local || provider == .codex { return false }
        return apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).count >= 6
    }

    private var allPermsGranted: Bool {
        appState.permissions.microphone && appState.permissions.accessibility
            && appState.permissions.screenRecording && appState.permissions.inputMonitoring
    }

    private var effectiveSTTMode: STTProviderMode {
        guard voiceModeEditedByUser else { return appState.sttMode }
        if useCloudSTT { return cloudSTT == .groq ? .groq : .openAI }
        return EarlybirdLocalSTT.isAvailableOnDisk() ? .earlybird : .parakeet
    }

    private var requiresParakeet: Bool {
        effectiveSTTMode == .earlybird || effectiveSTTMode == .parakeet
    }

    private var requiresSilero: Bool {
        appState.useSileroVAD
    }

    private var cloudKeyReady: Bool {
        guard effectiveSTTMode == .openAI || effectiveSTTMode == .groq else { return true }
        switch effectiveSTTMode {
        case .openAI: return appState.hasOpenAIKey
        case .groq:
            return appState.hasGroqKey || groqKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).count >= 6
        default:
            return true
        }
    }

    private func go(to next: Int) {
        keyValidationGeneration &+= 1
        isCheckingKey = false
        previewTask?.cancel()
        previewTask = nil
        previewStage = .idle
        goingForward = next >= step
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // Reduce Motion: swap steps without the sliding spring (HIG "Motion").
            step = next
        } else {
            withAnimation(MindsurfMotion.settle) {
                step = next
            }
        }
    }

    private func stepTransition() -> AnyTransition {
        MindsurfMotion.page(from: goingForward ? 26 : -26, reduced: reduceMotion)
    }

    var setupContent: some View {
        ZStack {
            SkyBackdrop(ownGlass: true)

            VStack(spacing: 0) {
                topBar

                ZStack {
                    switch step {
                    case 0:
                        welcomeStep.transition(stepTransition())
                    case 1:
                        apiKeyStep.transition(stepTransition())
                    case 2:
                        permissionsStep.transition(stepTransition())
                    case 3:
                        voicePackStep.transition(stepTransition())
                    default:
                        doneStep.transition(stepTransition())
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Clip at the window's edge, so a sliding page is not cut at the margin.
                .padding(.horizontal, 28)
                .clipped()
                .padding(.horizontal, -28)
            }
            .padding(.horizontal, 28)
            .padding(.top, 10)
            .padding(.bottom, 26)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }

    /// False only in render tests, which must not read devices or credentials.
    var queriesSystem = true

    @ViewBuilder
    var body: some View {
        if queriesSystem { connectedContent } else { setupContent }
    }

    private var connectedContent: some View {
        setupContent
        .onAppear {
            appState.refreshKeychainStatus()
            appState.isSileroVADInstalled = SileroVADController.isModelCachedOnDisk()
            ParakeetLocalSTT.shared.refreshInstallState()
            refreshPermissions()
        }
        .onDisappear {
            previewTask?.cancel()
        }
        .task(id: step) {
            guard step == 2 else { return }
            while !Task.isCancelled {
                refreshPermissions()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 6) {
            if (1...3).contains(step) && initialStep == 0 {
                ForEach(1...3, id: \.self) { idx in
                    Capsule()
                        .fill(idx <= step ? p.dotActive : p.dotInactive)
                        .frame(width: idx == step ? 20 : 6, height: 5)
                }
            }
        }
        .frame(height: 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(step) of 3")
        .accessibilityHidden(!(1...3).contains(step) || initialStep != 0)
    }

    // MARK: - Step 0: Welcome

    private var welcomeStep: some View {
        VStack(spacing: 0) {
            Spacer()

            LivingCloud(size: 128, mood: .breathing, entrance: true)
                .padding(.bottom, 16)

            Text("Meet Mindsurf")
                .font(.system(size: 27, weight: .semibold))
                .tracking(-0.5)
                .foregroundStyle(p.textPrimary)
                .arrives(6)

            Text("Hold your shortcut to speak once.\nStart Live for hands-free conversation.")
                .font(.system(size: 14))
                .foregroundStyle(p.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .padding(.top, 8)
                .padding(.horizontal, 12)
                .arrives(8)

            ZStack {
                if previewStage == .idle {
                    HStack(spacing: 7) {
                        Image(systemName: "waveform")
                            .foregroundStyle(MindsurfTheme.accent)
                        Text("“Open Notes”")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(p.textPrimary)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 9)
                    .background(GlassFace(radius: 99))
                } else {
                    miniPreviewCard
                        .transition(.scale(scale: 0.96).combined(with: .opacity))
                }
            }
            .frame(height: 88)
            .padding(.top, 12)
            .animation(reduceMotion ? nil : MindsurfMotion.settle, value: previewStage)
            .arrives(10)

            Spacer(minLength: 12)
                .frame(maxHeight: 20)

            VStack(spacing: 8) {
                Button { go(to: 1) } label: {
                    Text("Get Started")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(p.primaryFg)
                        .frame(maxWidth: .infinity)
                        .frame(height: 41)
                        .background(AzureFace())
                }
                .buttonStyle(PressStyle())

                Button { runMiniPreview() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: previewStage == .idle ? "play.fill" : "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                        Text(previewStage == .idle ? "Play preview" : "Replay preview")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(p.textSecondary)
                    .frame(height: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .arrives(12)

            Spacer()
        }
    }

    @ViewBuilder
    private var miniPreviewCard: some View {
        switch previewStage {
        case .idle:
            EmptyView()
        case .listening, .thinking, .opening:
            let label = previewStage == .listening ? "Listening" : (previewStage == .thinking ? "Thinking" : "Opening")
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    MorphText(label)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                    ZStack {
                        Circle().fill(Color.white).frame(width: 17, height: 17)
                        RoundedRectangle(cornerRadius: 2).fill(Color.black).frame(width: 6, height: 6)
                    }
                }
                .padding(.leading, 12)
                .padding(.trailing, 5)
                .padding(.vertical, 4.5)
                .background(
                    Capsule()
                        .fill(Color.black.opacity(0.90))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
                )
                .shadow(color: Color.black.opacity(isDark ? 0.45 : 0.16), radius: 10, y: 4)

                Text(previewStage == .listening ? "\"Open Notes\"" : "Handled locally")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.textTertiary)
            }
        case .replied:
            VStack(alignment: .leading, spacing: 3) {
                Text("Mindsurf")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(p.textSecondary)
                Text("Opened Notes. You can keep talking while Live is on.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(p.textPrimary)
                    .lineSpacing(2)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: 310, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(p.replyCardBg)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(p.border, lineWidth: 0.8))
            )
            .shadow(color: p.replyCardShadow, radius: 12, y: 5)
        }
    }

    private func runMiniPreview() {
        previewTask?.cancel()
        previewTask = Task { @MainActor in
            previewStage = .listening
            try? await Task.sleep(nanoseconds: 950_000_000)
            guard !Task.isCancelled else { return }
            previewStage = .thinking
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled else { return }
            previewStage = .opening
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled else { return }
            previewStage = .replied
        }
    }

    // MARK: - Step 1: API Key

    private var apiKeyStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            stepHeader(
                title: "Connect a model",
                subtitle: "Use your ChatGPT plan through Codex, an API key or a local model."
            )
            .padding(.top, 22)

            HStack(spacing: 3) {
                ForEach(OnboardingProvider.allCases) { item in
                    let selected = provider == item
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86)) {
                            keyValidationGeneration &+= 1
                            isCheckingKey = false
                            provider = item
                            apiKeyInput = ""
                            keyError = nil
                            allowContinueDespiteKeyProblem = false
                            lastRejectedKey = nil
                        }
                    } label: {
                        Text(item.rawValue)
                            .font(.system(size: 12, weight: selected ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.88)
                            .foregroundStyle(selected ? p.segmentSelectedFg : p.textSecondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 30)
                    }
                    .buttonStyle(.plain)
                    .disabled(isCheckingKey)
                }
            }
            .background {
                SlidingHighlight(index: OnboardingProvider.allCases.firstIndex(of: provider)!, count: OnboardingProvider.allCases.count,
                                 spacing: 3) { AzureFace() }
            }
            .padding(3)
            .background(MindsurfTheme.well, in: Capsule())
            .opacity(isCheckingKey ? 0.65 : 1.0)
            .padding(.top, 24)

            if provider == .codex {
                CodexAccountView(state: appState)
                    .padding(.top, 20)
            } else if provider == .local {
                let isGemini = localHostInput.lowercased().contains("googleapis.com")
                    || localHostInput.lowercased().contains("gemini")
                    || localModelInput.lowercased().contains("gemini")
                VStack(alignment: .leading, spacing: 12) {
                    inputField(label: "Endpoint URL", placeholder: "http://localhost:11434/v1", text: $localHostInput, isSecure: false)
                    inputField(label: "Model ID", placeholder: "qwen3.5:9b", text: $localModelInput, isSecure: false)
                    inputField(label: "API Key (optional)", placeholder: "Only if your server requires one", text: $localKeyInput, isSecure: true)
                    // With three fields the page is full, so an error takes the hint's place.
                    if keyError == nil {
                        Text(isGemini
                             ? "Experimental. Gemini uses 0-1000 click coordinates automatically. Mindsurf is tuned best for Claude Haiku 5.5."
                             : "Experimental. Ollama, LM Studio and MLX need no key. Smaller local models miss clicks more often than Haiku 5.5.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.textTertiary)
                    }
                }
                .padding(.top, 20)
            } else {
                let (placeholder, modelHint) = cloudKeyDetails
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(provider.rawValue) API key")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(p.textSecondary)

                    if selectedKeySaved && apiKeyInput.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(MindsurfTheme.success)
                            Text("Saved in macOS Keychain")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(p.textPrimary)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                        .background(MindsurfTheme.well, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    } else {
                        HStack(spacing: 8) {
                            SecureField(placeholder, text: $apiKeyInput)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(p.textPrimary)
                                .disabled(isCheckingKey)
                                .onChange(of: apiKeyInput) { _, _ in
                                    keyValidationGeneration &+= 1
                                    allowContinueDespiteKeyProblem = false
                                    lastRejectedKey = nil
                                    keyError = nil
                                }
                            if isCheckingKey {
                                ProgressView()
                                    .controlSize(.small)
                                    .accessibilityLabel("Checking key")
                            }
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                        .background(MindsurfTheme.well, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    Text(modelHint)
                        .font(.system(size: 12))
                        .foregroundStyle(p.textTertiary)
                        .padding(.top, 2)
                }
                .padding(.top, 22)
            }

            if let err = keyError {
                Text(err)
                    .font(.system(size: 12))
                    .foregroundStyle(MindsurfTheme.warning)
                    .padding(.top, 10)
            }

            Spacer()

            HStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(p.textTertiary)
                Text(provider == .codex ? "Codex manages your sign-in. Mindsurf never copies your login." : "Stored in macOS Keychain. Sent only to your chosen provider.")
                    .font(.system(size: 11))
                    .foregroundStyle(p.textTertiary)
            }
            .padding(.bottom, 16)

            footerNav(
                backStep: 0,
                backDisabled: isCheckingKey,
                primaryTitle: isCheckingKey
                    ? "Checking key…"
                    : (allowContinueDespiteKeyProblem ? "Continue anyway" : (hasKeyOrLocalReady ? "Continue" : "Skip for now")),
                primaryHighlighted: hasKeyOrLocalReady && !isCheckingKey,
                primaryDisabled: isCheckingKey,
                primaryAction: { commitProviderAndContinue() }
            )
        }
    }

    private var cloudKeyDetails: (String, String) {
        switch provider {
        case .anthropic: return ("sk-ant-api03-...", "Recommended. Mindsurf is tuned for Claude Haiku 5.5.")
        case .openAI: return ("sk-proj-...", "Uses GPT-6 Luna. Mindsurf is tuned best for Claude Haiku 5.5.")
        case .openRouter: return ("sk-or-v1-...", "Uses \(appState.openRouterModelID). Change models from the Mindsurf menu.")
        case .gemini: return ("Google AI Studio key", "Uses Gemini Helium. On Google's free tier, requests may be used to improve its products.")
        case .codex, .local: return ("", "")
        }
    }

    private func commitProviderAndContinue() {
        keyError = nil
        switch provider {
        case .codex:
            if appState.codexEnabled { appState.providerChoice = .codex }
            go(to: 2)
        case .anthropic, .openAI, .openRouter, .gemini:
            let account: KeychainStore.Account
            let choice: LLMProviderChoice
            let validatorProvider: APIKeyValidator.Provider
            switch provider {
            case .anthropic:
                account = .anthropic
                choice = .anthropic
                validatorProvider = .anthropic
            case .openAI:
                account = .openAI
                choice = .openAI
                validatorProvider = .openAI
            case .openRouter:
                account = .openRouter
                choice = .openRouter
                validatorProvider = .openRouter
            case .gemini:
                account = .gemini
                choice = .gemini
                validatorProvider = .gemini
            case .codex, .local:
                return
            }

            let trimmed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
            appState.providerChoice = choice
            guard !trimmed.isEmpty else {
                go(to: 2)
                return
            }
            if allowContinueDespiteKeyProblem && lastRejectedKey == trimmed {
                // The user saw the warning for this exact key and chose to continue anyway.
                allowContinueDespiteKeyProblem = false
                lastRejectedKey = nil
                apiKeyInput = ""
                go(to: 2)
                return
            }
            let status = KeychainStore.saveWithStatus(trimmed, for: account)
            guard status == errSecSuccess else {
                keyError = KeychainStore.describeError(status)
                return
            }
            appState.refreshKeychainStatus()
            // Check the key now, so a typo shows up here instead of on the first real command.
            allowContinueDespiteKeyProblem = false
            lastRejectedKey = nil
            isCheckingKey = true
            keyValidationGeneration &+= 1
            let generation = keyValidationGeneration
            Task { @MainActor in
                let result = await APIKeyValidator.validate(provider: validatorProvider, key: trimmed)
                guard keyValidationGeneration == generation else { return }
                isCheckingKey = false
                if result.isProblem {
                    keyError = result.note
                    lastRejectedKey = trimmed
                    allowContinueDespiteKeyProblem = true
                } else {
                    apiKeyInput = ""
                    go(to: 2)
                }
            }
        case .local:
            let url = localHostInput.trimmingCharacters(in: .whitespacesAndNewlines)
            let model = localModelInput.trimmingCharacters(in: .whitespacesAndNewlines)
            if !url.isEmpty {
                appState.customBaseURL = url
            }
            if !model.isEmpty {
                appState.customModelID = model
            }
            let localKey = localKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
            if !localKey.isEmpty {
                let status = KeychainStore.saveWithStatus(localKey, for: .custom)
                guard status == errSecSuccess else {
                    keyError = KeychainStore.describeError(status)
                    return
                }
                localKeyInput = ""
                appState.refreshKeychainStatus()
            }
            if selectedKeySaved {
                appState.providerChoice = .custom
            }
            go(to: 2)
        }
    }

    // MARK: - Step 2: Permissions

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            stepHeader(
                title: "Allow permissions",
                subtitle: "Choose what Mindsurf can access on this Mac."
            )
            .padding(.top, 22)

            VStack(spacing: 10) {
                permissionRow(
                    icon: "mic.fill",
                    title: "Microphone",
                    detail: "Use Live or hold your talk shortcut",
                    granted: appState.permissions.microphone,
                    onAllow: { requestMicPermission() }
                )
                .arrives(1)
                permissionRow(
                    icon: "hand.point.up.left.fill",
                    title: "Accessibility",
                    detail: "Click, type, scroll, and read UI labels for you",
                    granted: appState.permissions.accessibility,
                    onAllow: { requestAccessibilityPermission() }
                )
                .arrives(2)
                permissionRow(
                    icon: "macwindow",
                    title: "Screen Recording",
                    detail: "Use screen context for requests and Live",
                    granted: appState.permissions.screenRecording,
                    onAllow: { requestScreenPermission() }
                )
                .arrives(3)
                permissionRow(
                    icon: "keyboard",
                    title: "Input Monitoring",
                    detail: "Use push to talk and double Escape",
                    granted: appState.permissions.inputMonitoring,
                    onAllow: { requestInputMonitoringPermission() }
                )
                .arrives(4)
            }
            .padding(.top, 24)

            Spacer()

            HStack(spacing: 6) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 11))
                    .foregroundStyle(p.textTertiary)
                Text("Privacy Shield masks password managers, keys, and cards before upload.")
                    .font(.system(size: 11))
                    .foregroundStyle(p.textTertiary)
            }
            .padding(.bottom, 16)

            footerNav(
                backStep: 1,
                primaryTitle: allPermsGranted ? "Continue" : "Continue anyway",
                primaryHighlighted: allPermsGranted,
                primaryDisabled: false,
                primaryAction: { go(to: 3) }
            )
        }
    }

    private func requestMicPermission() {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        if status == .denied || status == .restricted {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                NSWorkspace.shared.open(url)
            }
            refreshPermissions()
        } else {
            Task { @MainActor in
                _ = await WakeAndSTTManager.shared.requestPermissions()
                refreshPermissions()
            }
        }
    }

    private func requestAccessibilityPermission() {
        _ = AccessibilityEngine.shared.isTrusted(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        refreshPermissions()
    }

    private func requestScreenPermission() {
        _ = ScreenVisionEngine.shared.requestScreenRecordingPermission()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
        refreshPermissions()
    }

    private func requestInputMonitoringPermission() {
        _ = InputInjector.requestInputMonitoringAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
        refreshPermissions()
    }

    private func refreshPermissions() {
        appState.permissions.microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        appState.permissions.speechRecognition = SFSpeechRecognizer.authorizationStatus() == .authorized
        appState.permissions.accessibility = AccessibilityEngine.shared.isTrusted(prompt: false)
        appState.permissions.screenRecording = ScreenVisionEngine.shared.hasScreenRecordingPermission()
        appState.permissions.inputMonitoring = InputInjector.hasInputMonitoringAccess()
        if appState.permissions.accessibility {
            InputInjector.shared.startHardwareMonitor()
        }

    }

    // MARK: - Step 3: Voice (required offline voice pack so every user gets accurate voice from command #1)

    private var areRequiredVoiceModelsReady: Bool {
        !OnboardingWindowController.needsVoicePack(
            sttMode: effectiveSTTMode,
            isParakeetInstalled: appState.isParakeetInstalled,
            isSileroVADInstalled: appState.isSileroVADInstalled,
            useSileroVAD: appState.useSileroVAD
        )
    }

    private var isVoicePackBusy: Bool {
        (requiresSilero && appState.isSileroVADDownloading)
            || (requiresParakeet && appState.isParakeetDownloading)
    }

    private var voicePackStep: some View {
        let primaryTitle = OnboardingWindowController.voiceStepPrimaryTitle(
            sttMode: effectiveSTTMode,
            isParakeetInstalled: appState.isParakeetInstalled,
            isSileroVADInstalled: appState.isSileroVADInstalled,
            useSileroVAD: appState.useSileroVAD,
            isDownloading: isVoicePackBusy,
            hasDownloadError: downloadError != nil
        )

        return VStack(alignment: .leading, spacing: 0) {
            stepHeader(
                title: "Set up your voice",
                subtitle: "Keep speech recognition on this Mac or choose a cloud service."
            )
            .padding(.top, 16)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    if requiresParakeet {
                        voicePackRow
                    } else if !useCloudSTT {
                        appleSpeechRow
                    } else {
                        cloudSTTSection
                    }

                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            let switchToCloud = requiresParakeet
                            voiceModeEditedByUser = true
                            useCloudSTT = switchToCloud
                            downloadError = nil
                        }
                    } label: {
                        Text(requiresParakeet ? "Use cloud transcription instead (OpenAI / Groq)" : "Use on-device speech instead ($0)")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(p.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .disabled(isVoicePackBusy)

                    PushToTalkKeyMenu(trigger: $appState.pushToTalkTrigger)

                    optionalVoiceSafetySection

                    if initialStep == 0 {
                        launchAtLoginRow
                    }

                    if let err = downloadError {
                        Text(err)
                            .font(.system(size: 11.5))
                            .foregroundStyle(MindsurfTheme.warning)
                            .lineLimit(3)
                    }
                }
                .padding(.top, 14)
                .padding(.bottom, 8)
            }

            footerNav(
                backStep: initialStep == 0 ? 2 : nil,
                primaryTitle: primaryTitle,
                primaryHighlighted: cloudKeyReady,
                primaryDisabled: !cloudKeyReady,
                primaryAction: { finishVoiceSetup() }
            )
            .padding(.top, 6)
        }
        .onChange(of: appState.isParakeetInstalled) { _, _ in
            advanceIfVoicePackFinished()
        }
        .onChange(of: appState.isSileroVADInstalled) { _, _ in
            advanceIfVoicePackFinished()
        }
        .onChange(of: appState.isParakeetDownloading) { _, downloading in
            if !downloading && requiresParakeet && !appState.isParakeetInstalled {
                let note = appState.parakeetStatusNote.trimmingCharacters(in: .whitespacesAndNewlines)
                downloadError = note.isEmpty ? "Download did not finish. Check your connection and try again." : note
            }
        }
    }

    /// The required on-device voice pack, with real download progress.
    private var voicePackRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Voice pack (\(appState.parakeetModelChoice.shortName))")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(p.textPrimary)
                    Text(parakeetDetailLine)
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if areRequiredVoiceModelsReady {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(MindsurfTheme.success)
                        .accessibilityLabel("Installed")
                } else {
                    Text(isVoicePackBusy ? "Downloading…" : "Recommended")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.badgeFg)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(p.badgeBg))
                }
            }
            if isVoicePackBusy {
                if let fraction = appState.parakeetDownloadFraction {
                    ProgressView(value: fraction)
                        .controlSize(.small)
                        .accessibilityLabel("Voice pack download")
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(p.surface)
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(p.border, lineWidth: 0.8))
        )
    }

    private var appleSpeechRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Apple Speech")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                Text(areRequiredVoiceModelsReady
                    ? "Active in Settings (no Parakeet download needed)."
                    : "Active in Settings. Downloading Smart Speech Detection (~2 MB).")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if areRequiredVoiceModelsReady {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(MindsurfTheme.success)
                    .accessibilityLabel("Ready")
            } else {
                Text(isVoicePackBusy ? "Downloading…" : "Recommended")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(p.badgeFg)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(p.badgeBg))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(p.surface)
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(p.border, lineWidth: 0.8))
        )
    }

    private var cloudSTTSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 3) {
                ForEach(OnboardingCloudSTT.allCases) { item in
                    let selected = cloudSTT == item
                    Button {
                        voiceModeEditedByUser = true
                        cloudSTT = item
                        downloadError = nil
                    } label: {
                        Text(item.rawValue)
                            .font(.system(size: 12, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? p.segmentSelectedFg : p.textSecondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 28)
                    }
                    .buttonStyle(.plain)
                }
            }
            .background {
                SlidingHighlight(index: OnboardingCloudSTT.allCases.firstIndex(of: cloudSTT)!, count: OnboardingCloudSTT.allCases.count,
                                 spacing: 3) { AzureFace() }
            }
            .padding(3)
            .background(MindsurfTheme.well, in: Capsule())

            if cloudSTT == .groq && !appState.hasGroqKey {
                inputField(label: "Groq API key", placeholder: "gsk_...", text: $groqKeyInput, isSecure: true)
            } else if cloudSTT == .openAI && !appState.hasOpenAIKey {
                Text("Add an OpenAI API key in step 1 (or in Settings) to use OpenAI cloud voice.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(MindsurfTheme.warning)
            } else {
                Text("Only short command clips are sent for transcription.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.textTertiary)
            }
        }
    }

    /// "Hey Mindsurf" is harder to trigger by accident than the name alone.
    /// Voice ID and echo cancellation are Beta and stay off unless chosen here or in Settings.
    private var optionalVoiceSafetySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Optional (Beta)")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(p.textSecondary)
            betaToggleRow(
                title: "Voice ID",
                detail: SpeakerVerifierController.isSupportedOnThisOS
                    ? "Only act on your voice (~8 MB). Record three short phrases in Settings to finish."
                    : "Only act on your voice. Needs macOS 15 or later.",
                isOn: Binding(
                    get: { appState.useSpeakerVerification },
                    set: { enabled in
                        appState.useSpeakerVerification = enabled
                        if enabled && !appState.isSpeakerModelInstalled {
                            Task { @MainActor in
                                _ = await SpeakerVerifierController.shared.downloadModelIfNeeded { _ in }
                                appState.isSpeakerModelInstalled = SpeakerVerifierController.shared.isModelInstalled
                            }
                        }
                    }
                ),
                enabled: SpeakerVerifierController.isSupportedOnThisOS
            )
            betaToggleRow(
                title: "Echo cancellation",
                detail: SystemAudioLoopback.isSupported
                    ? "Hears you over music or video from the Mac's speakers (~19 MB). macOS asks for audio-capture permission."
                    : "Hears you over the Mac's speakers. Needs macOS 14.2 or later.",
                isOn: Binding(
                    get: { appState.useSpeechEnhancement },
                    set: { enabled in
                        appState.useSpeechEnhancement = enabled
                        if enabled && !appState.isEnhancerModelInstalled {
                            Task { @MainActor in
                                _ = await SpeechEnhancerController.shared.downloadModelIfNeeded { _ in }
                                appState.isEnhancerModelInstalled = SpeechEnhancerController.shared.isModelInstalled
                            }
                        }
                    }
                ),
                enabled: SystemAudioLoopback.isSupported
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(p.surface)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(p.border, lineWidth: 0.8))
        )
    }

    private func betaToggleRow(title: String, detail: String, isOn: Binding<Bool>, enabled: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(p.textPrimary)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle(title, isOn: isOn)
                .toggleStyle(MindsurfSwitch(showsLabel: false))
                .labelsHidden()
                .controlSize(.small)
                .disabled(!enabled)
                .accessibilityLabel(title)
        }
    }

    private var launchAtLoginRow: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Launch at login")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(p.textPrimary)
                Text(launchAtLoginNote ?? "Keep Mindsurf ready in your menu bar")
                    .font(.system(size: 11.5))
                    .foregroundStyle(launchAtLoginNote == nil ? p.textSecondary : MindsurfTheme.warning)
                    .lineLimit(2)
            }
            Spacer()
            Toggle("Launch at login", isOn: Binding(
                get: { launchAtLogin },
                set: { enabled in toggleLaunchAtLogin(enabled) }
            ))
            .toggleStyle(MindsurfSwitch(showsLabel: false))
            .labelsHidden()
            .controlSize(.small)
            .accessibilityLabel("Launch at login")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(p.surface)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(p.border, lineWidth: 0.8))
        )
    }

    private var parakeetDetailLine: String {
        if areRequiredVoiceModelsReady {
            return "Installed. Runs on the Apple Neural Engine ($0, offline)."
        }
        let note = appState.parakeetStatusNote.trimmingCharacters(in: .whitespacesAndNewlines)
        if isVoicePackBusy {
            return note.isEmpty ? "Downloading voice pack…" : note
        }
        if !note.isEmpty {
            return note
        }
        if requiresSilero {
            return "Built-in speech works now. Silero VAD + \(appState.parakeetModelChoice.shortName) download together in the background."
        }
        return "Built-in speech works now. \(appState.parakeetModelChoice.shortName) downloads in the background."
    }

    private func advanceIfVoicePackFinished() {
        guard step == 3, areRequiredVoiceModelsReady else { return }
        downloadError = nil
        appState.hasCompletedOnboarding = true
        go(to: 4)
    }

    /// Downloads any missing required voice-pack models before advancing to Done.
    /// Never overwrites existing STT or Silero preferences unless the user explicitly changed mode here.
    private func finishVoiceSetup() {
        if effectiveSTTMode == .groq && !appState.hasGroqKey {
            let trimmed = groqKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let status = KeychainStore.saveWithStatus(trimmed, for: .groq)
                guard status == errSecSuccess else {
                    downloadError = KeychainStore.describeError(status)
                    return
                }
                groqKeyInput = ""
                appState.refreshKeychainStatus()
            }
        }
        downloadError = nil
        if voiceModeEditedByUser {
            appState.sttMode = effectiveSTTMode
        }
        // Finish now. Earlybird is already on disk; the more accurate pack can arrive later.
        OnboardingWindowController.startMissingVoicePackDownloads(appState)
        appState.hasCompletedOnboarding = true
        go(to: 4)
    }

    private func toggleLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            launchAtLoginNote = nil
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            launchAtLoginNote = "Requires running Mindsurf.app (enable in System Settings > Login Items)."
        }
    }

    // MARK: - Step 4: Done

    private var doneStep: some View {
        VStack(spacing: 0) {
            LivingCloud(size: 62, mood: .breathing, entrance: true)
                .padding(.top, 10)
                .padding(.bottom, 12)

            Text("You're all set")
                .font(.system(size: 23, weight: .semibold))
                .tracking(-0.4)
                .foregroundStyle(p.textPrimary)

            Text("Find Mindsurf in the menu bar whenever you need it.")
                .font(.system(size: 13))
                .foregroundStyle(p.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.top, 5)

            VStack(spacing: 7) {
                tipRow(
                    icon: "waveform",
                    headline: "\"Open YouTube\"",
                    detail: "Hold your talk shortcut or start Live"
                )
                .arrives(4)
                tipRow(
                    icon: "cursorarrow.rays",
                    headline: "\"What is this?\"",
                    detail: "Explains what is under your cursor"
                )
                .arrives(5)
                tipRow(
                    icon: "doc.text.magnifyingglass",
                    headline: "\"Summarize this page\"",
                    detail: "Reads the screen and answers in a card"
                )
                .arrives(6)
                tipRow(
                    icon: "waveform.circle",
                    headline: appState.notchBarHotkey.displayName + "  ·  Live",
                    detail: "Choose Live for hands-free follow-ups or type a request"
                )
                .arrives(7)
                tipRow(
                    icon: "stop.circle",
                    headline: "To stop Mindsurf",
                    detail: "Press Esc twice, say \"stop\", or click the square on the pill"
                )
                .arrives(8)
            }
            .padding(.top, 14)

            Spacer(minLength: 8)

            Button(action: onClose) {
                Text("Start Using Mindsurf")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(p.primaryFg)
                    .frame(maxWidth: .infinity)
                    .frame(height: 41)
                    .background(AzureFace())
            }
            .buttonStyle(PressStyle())
        }
    }

    // MARK: - Shared Helpers

    private func stepHeader(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 22, weight: .semibold))
                .tracking(-0.35)
                .foregroundStyle(p.textPrimary)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(p.textSecondary)
                .lineSpacing(2)
        }
    }

    private func inputField(label: String, placeholder: String, text: Binding<String>, isSecure: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(p.textSecondary)
            Group {
                if isSecure {
                    SecureField(placeholder, text: text)
                } else {
                    TextField(placeholder, text: text)
                }
            }
            .textFieldStyle(.plain)
            .font(.system(size: 13, design: .monospaced))
            .foregroundStyle(p.textPrimary)
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(MindsurfTheme.well, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func permissionRow(icon: String, title: String, detail: String, granted: Bool, onAllow: @escaping () -> Void) -> some View {
        HStack(spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(p.iconTileBg)
                    .frame(width: 36, height: 36)
                Image(systemName: icon)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(p.iconTileFg)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            if granted {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(MindsurfTheme.success)
                    .transition(.scale(scale: 0.3).combined(with: .opacity))
            } else {
                Button(action: onAllow) {
                    Text("Allow")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(p.secondaryFg)
                        .frame(width: 56, height: 27)
                        .background(GlassFace(radius: 99))
                }
                .buttonStyle(PressStyle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(p.surface)
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(p.border, lineWidth: 0.8))
        )
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.62), value: granted)
    }

    private func tipRow(icon: String, headline: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(p.iconTileFg)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.iconTileBg))
            VStack(alignment: .leading, spacing: 1.5) {
                Text(headline)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.textSecondary)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(p.surface)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(p.border, lineWidth: 0.8))
        )
    }

    private func footerNav(
        backStep: Int?,
        backDisabled: Bool = false,
        primaryTitle: String,
        primaryHighlighted: Bool,
        primaryDisabled: Bool,
        primaryAction: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            if let backStep {
                Button { go(to: backStep) } label: {
                    Text("Back")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(p.secondaryFg)
                        .frame(width: 82, height: 40)
                        .background(GlassFace(radius: 99))
                }
                .buttonStyle(PressStyle())
                .disabled(backDisabled)
                .opacity(backDisabled ? 0.55 : 1.0)
            }

            Button(action: primaryAction) {
                Text(primaryTitle)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(primaryHighlighted ? p.primaryFg : p.primaryMutedFg)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background { if primaryHighlighted { AzureFace() } else { GlassFace(radius: 99) } }
            }
            .buttonStyle(PressStyle())
            .disabled(primaryDisabled)
            .opacity(primaryDisabled ? 0.65 : 1.0)
        }
    }
}
