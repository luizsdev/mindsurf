import AppKit
import Combine
import SwiftUI

public extension Notification.Name {
    static let mindsurfSettingsPopoverClosed = Notification.Name("app.mindsurf.mac.settingsPopoverClosed")
    static let mindsurfOpenSettingsPopover = Notification.Name("app.mindsurf.mac.openSettingsPopover")
}

@MainActor
public final class JarvisAppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var cancellables: Set<AnyCancellable> = []
    private var memTimer: Task<Void, Never>?
    private var playbackMonitor: Task<Void, Never>?
    private var appBeforePopover: NSRunningApplication?
    private var parakeetUnloadTask: Task<Void, Never>?
    private var lockObservers: [NSObjectProtocol] = []
    private var unlockResumeRetryTask: Task<Void, Never>?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let state = AppState.shared

        setupMenuBarAndPopover()
        // The bundle starts as a menu-bar app, so this only adds the Dock icon when it is wanted.
        state.$showInDock
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] shown in self?.applyDockVisibility(shown) }
            .store(in: &cancellables)
        // Gemini Live is only ever connected while Live and its switch are both on.
        state.$geminiLive.combineLatest(state.$isLiveMode)
            .map { $0 && $1 }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { if !$0 { GeminiLive.shared.end() } }
            .store(in: &cancellables)
        // What Gemini may do is fixed when it connects, so a change starts a new connection.
        state.$geminiLiveActs
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { _ in GeminiLive.shared.end() }
            .store(in: &cancellables)
        HUDOverlayController.shared.start(appState: state)
        HUDOverlayController.shared.onReplyHoverChanged = { paused in
            AppState.shared.setReplyHoverPaused(paused)
        }
        StatusPillController.shared.start(appState: state)
        RestingTypeBarController.shared.start(appState: state)

        WakeAndSTTManager.shared.onCommandReady = { command, fromOpenSession in
            JarvisOrchestrator.shared.handleUserCommand(command, fromOpenSession: fromOpenSession)
        }
        WakeAndSTTManager.shared.onSteeringNote = { note, fromOpenSession in
            JarvisOrchestrator.shared.injectSteeringNote(note, fromOpenSession: fromOpenSession)
        }
        WakeAndSTTManager.shared.onSpeculativeTarget = { target in
            JarvisOrchestrator.shared.handleSpeculativeTarget(target)
        }
        WakeAndSTTManager.shared.onSpeculativeDraftReady = { draft, fromOpenSession in
            JarvisOrchestrator.shared.startSpeculativeDraft(draft, fromOpenSession: fromOpenSession)
        }
        WakeAndSTTManager.shared.onSpeculativeDraftCancelled = {
            JarvisOrchestrator.shared.cancelSpeculativeDraft()
        }
        WakeAndSTTManager.shared.onSpeechOnset = {
            JarvisOrchestrator.shared.prewarmActiveProvider()
        }
        WakeAndSTTManager.shared.onPerceptionWarmup = { partialCommand in
            JarvisOrchestrator.shared.warmTurn1Perception(partialCommand: partialCommand)
        }
        WakeAndSTTManager.shared.onLiveDictationStart = { targetBox in
            JarvisOrchestrator.shared.startLiveDictation(targetBox: targetBox)
        }
        WakeAndSTTManager.shared.onLiveDictationDelta = { delta in
            JarvisOrchestrator.shared.appendLiveDictationDelta(delta)
        }
        WakeAndSTTManager.shared.onLiveDictationEnd = {
            JarvisOrchestrator.shared.finishLiveDictation()
        }
        WakeAndSTTManager.shared.onLiveScroll = { step in
            JarvisOrchestrator.shared.performLiveScroll(step)
        }
        WakeAndSTTManager.shared.onEmergencyStop = {
            JarvisOrchestrator.shared.emergencyStop(reason: "Voice STOP received.")
        }
        WakeAndSTTManager.shared.onSleepListening = {
            JarvisOrchestrator.shared.sleepListening()
        }
        WakeAndSTTManager.shared.onConfirmationDecision = { approved in
            SafetyGate.shared.resolveConfirmation(approved: approved)
        }
        WakeAndSTTManager.shared.onSmartDictationReady = { cleaned in
            JarvisOrchestrator.shared.handleSmartDictation(cleaned)
        }
        WakeAndSTTManager.shared.onListeningVoiceLevel = { level in
            VoiceMeterState.shared.update(level)
        }

        Self.wireHardwareCallbacks()
        InputInjector.shared.updateHotkeys(
            notch: state.notchBarHotkey,
            abort: state.abortHotkey,
            pushToTalk: state.pushToTalkTrigger
        )
        InputInjector.shared.startHardwareMonitor()
        SileroVADController.shared.setEnabled(state.useSileroVAD)
        SmartTurnController.shared.setEnabled(state.useSmartTurn)

        SpeakerVerifierController.shared.onStateChanged = {
            let verifier = SpeakerVerifierController.shared
            let appState = AppState.shared
            appState.isSpeakerModelInstalled = verifier.isModelInstalled
            appState.isSpeakerEnrolled = verifier.isEnrolled
            appState.isSpeakerDownloading = verifier.isDownloading
            appState.speakerStatusNote = verifier.statusNote
        }
        SpeakerVerifierController.shared.setEnabled(state.useSpeakerVerification)

        SpeechEnhancerController.shared.onStateChanged = {
            let enhancer = SpeechEnhancerController.shared
            let appState = AppState.shared
            appState.isEnhancerModelInstalled = enhancer.isModelInstalled
            appState.isEnhancerDownloading = enhancer.isDownloading
            appState.enhancerStatusNote = enhancer.statusNote
        }
        SpeechEnhancerController.shared.setEnabled(state.useSpeechEnhancement)

        OpenAIClient.shared.useFastMode = state.useOpenAIFastMode

        // Only experimental builds carry the Holo helper. There it finds the targets from the start.
        if HoloVision.bundled { HoloVision.shared.setEnabled(true) }

        Task {
            // Loading recognition weights does not allocate an input graph or install a tap.
            // Live does not need the talk shortcut, so warmup follows the speech mode only.
            if SpeechWarmupPolicy.shouldWarmEarlybirdAtLaunch(
                sttUsesEarlybird: state.sttMode.usesEarlybirdTriggerWhenAvailable,
                weightsOnDisk: EarlybirdLocalSTT.isAvailableOnDisk()
            ) {
                EarlybirdLocalSTT.shared.warmLoadIfAvailable()
            }
            OnboardingWindowController.resumeBackgroundVoicePackIfNeeded(state)
            WakeAndSTTManager.shared.refreshPermissionStatus()
            state.permissions.accessibility = AccessibilityEngine.shared.isTrusted(prompt: false)
            state.permissions.screenRecording = ScreenVisionEngine.shared.hasScreenRecordingPermission()
            state.refreshMemoryUsage()

            let needsSetup = Self.needsSetup(
                providerChoice: state.providerChoice,
                codexEnabled: state.codexEnabled,
                hasAnthropicKey: state.hasAnthropicKey,
                hasOpenAIKey: state.hasOpenAIKey,
                hasCustomKey: state.hasCustomKey,
                hasOpenRouterKey: state.hasOpenRouterKey,
                hasGeminiKey: state.hasGeminiKey,
                customBaseURL: state.customBaseURL,
                customModelID: state.customModelID,
                hasAccessibility: state.permissions.accessibility,
                hasScreenRecording: state.permissions.screenRecording
            )
            let needsVoicePack = OnboardingWindowController.needsVoicePack(
                sttMode: state.sttMode,
                isParakeetInstalled: state.isParakeetInstalled,
                isSileroVADInstalled: state.isSileroVADInstalled,
                useSileroVAD: state.useSileroVAD
            )
            if let startStep = OnboardingWindowController.autoPresentStep(
                hasCompletedOnboarding: state.hasCompletedOnboarding,
                needsSetup: needsSetup,
                needsVoicePack: needsVoicePack
            ) {
                try? await Task.sleep(nanoseconds: 250_000_000)
                OnboardingWindowController.shared.show(startStep: startStep)
            } else {
                if !state.hasCompletedOnboarding && !needsSetup && !needsVoicePack {
                    state.hasCompletedOnboarding = true
                }
                if needsSetup {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    self.showPopover()
                }
            }
        }

        state.$phase
            .combineLatest(state.$isHoldingToTalk, state.$isLiveMode, state.$activeWatcherSummary)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _, _ in
                self?.refreshMenuBarAppearance()
            }
            .store(in: &cancellables)

        // The menu bar also reflects things that used to be invisible: a mic that will not start,
        // the last error, an available update, and listening paused while the Mac is locked.
        state.$micFailureNote
            .combineLatest(state.$lastErrorSummary, state.$availableUpdateTag, state.$isListeningPausedForLock)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _, _ in
                self?.refreshMenuBarAppearance()
            }
            .store(in: &cancellables)

        // Voice pack download progress, refreshed at most once a second.
        state.$isParakeetDownloading
            .combineLatest(state.$parakeetDownloadFraction)
            .throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _, _ in
                self?.refreshMenuBarAppearance()
            }
            .store(in: &cancellables)

        // The keyboard confirm (Control+Option+Return) exists only while a confirmation is pending.
        state.$pendingConfirmation
            .map { $0 != nil }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { pending in
                InputInjector.shared.setConfirmationHotkeysActive(pending)
            }
            .store(in: &cancellables)

        // A changed microphone preference restarts capture on the chosen device.
        state.$preferredInputDeviceUID
            .combineLatest(state.$preferBuiltInMicWithBluetooth)
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { _, _ in
                WakeAndSTTManager.shared.applyInputDevicePreferenceChange()
            }
            .store(in: &cancellables)

        installLockAndPowerObservers()

        NotificationCenter.default.publisher(for: .mindsurfOpenSettingsPopover)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.openSettingsFromExternal()
            }
            .store(in: &cancellables)

        // Run lightweight 2 FPS SCStream ring buffer while awake, dynamically boosting to 12 FPS strictly during `.acting` / settle,
        // plus opt-in C9 RAM-only System Audio Ear (purged immediately on sleep or toggle-off!).
        // A typed request runs without a voice session. It needs the buffer too: without it no click can be seen to work.
        let working = state.$phase.map { [.thinking, .acting, .confirming].contains($0) }.removeDuplicates()
        let awakeOrWorking = state.$isSessionAwake.combineLatest(working)
        awakeOrWorking.combineLatest(state.$isScreenRecording)
            .map { session, recording in session.0 || session.1 || recording }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] active in
                self?.playbackMonitor?.cancel()
                guard active else { return }
                self?.playbackMonitor = Task {
                    while !Task.isCancelled {
                        let blocked = await ProtectedPlayback.shared.blocksCapture(refresh: true)
                        if blocked, AppState.shared.isScreenRecording {
                            await ScreenRecorderEngine.shared.stopRecording()
                        }
                        try? await Task.sleep(for: .milliseconds(400))
                    }
                }
            }
            .store(in: &cancellables)

        // Re-evaluate current settings on resume, never revive a stream after sleep or opt-out.
        let playbackChanges = NotificationCenter.default.publisher(for: ProtectedPlayback.didChange)
            .map { _ in () }.prepend(())
        awakeOrWorking
            .combineLatest(state.$enablePrivacyShield, state.$excludedPrivacyApps)
            .combineLatest(state.$enableSystemAudioEar, state.$systemAudioBufferSeconds, playbackChanges)
            .receive(on: RunLoop.main)
            .sink { combined, audioEar, audioSecs, _ in
                let ((isAwake, isWorking), privacyOn, _) = combined
                if !audioEar {
                    ScreenVisionEngine.shared.purgeSystemAudioBuffer()
                }
                if (isAwake || isWorking) && !ProtectedPlayback.shared.isOn {
                    let excluded = privacyOn ? AppState.shared.excludedAppNameSet() : Set<String>()
                    ScreenVisionEngine.shared.startLiveBuffer(
                        privacyShieldEnabled: privacyOn,
                        excludedAppNames: excluded,
                        captureSystemAudio: isAwake && audioEar,
                        audioBufferSeconds: audioSecs
                    )
                } else {
                    ScreenVisionEngine.shared.stopLiveBuffer()
                }
            }
            .store(in: &cancellables)

        // C1: Live CoreML Silero VAD enable/disable toggle (graceful automatic fallback to local RMS VAD)
        state.$useSileroVAD
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { enabled in
                SileroVADController.shared.setEnabled(enabled)
            }
            .store(in: &cancellables)

        // Opt-in CoreML Smart Turn v3.2 prosodic end-of-turn detector (off by default)
        state.$useSmartTurn
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { enabled in
                SmartTurnController.shared.setEnabled(enabled)
            }
            .store(in: &cancellables)

        // Opt-in CoreML wespeaker_v2 speaker verification (macOS 15+, off by default)
        state.$useSpeakerVerification
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { enabled in
                SpeakerVerifierController.shared.setEnabled(enabled)
            }
            .store(in: &cancellables)

        // Opt-in CoreML LocalVQE acoustic echo cancellation (macOS 14.2+, off by default)
        state.$useSpeechEnhancement
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { enabled in
                SpeechEnhancerController.shared.setEnabled(enabled)
            }
            .store(in: &cancellables)

        // Opt-in OpenAI Responses API Fast Mode (service_tier: fast)
        state.$useOpenAIFastMode
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { enabled in
                OpenAIClient.shared.useFastMode = enabled
            }
            .store(in: &cancellables)

        // C8 + C17b: Live configurable hotkeys & Push-to-Talk trigger
        state.$notchBarHotkey
            .combineLatest(state.$abortHotkey, state.$pushToTalkTrigger)
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { notch, abort, ptt in
                InputInjector.shared.updateHotkeys(notch: notch, abort: abort, pushToTalk: ptt)
            }
            .store(in: &cancellables)

        state.$phase
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { phase in
                ScreenVisionEngine.shared.setActingHighFPS(phase == .acting)
                let isListening = (phase == .listening)
                WakeAndSTTManager.shared.setListeningMeterActive(isListening)
                if !isListening {
                    VoiceMeterState.shared.update(0)
                }
            }
            .store(in: &cancellables)

        // Auto-load local Parakeet onto the Apple Neural Engine on wake (Parakeet and hybrid Earlybird modes).
        // After the session sleeps it stays loaded for a few minutes so the next command does not wait
        // for a reload, then unloads (~45 MB idle RAM). In Low Power Mode or under thermal pressure it
        // unloads right away.
        state.$isSessionAwake
            .combineLatest(state.$sttMode)
            .receive(on: RunLoop.main)
            .sink { [weak self] isAwake, mode in
                self?.syncParakeetResidency(isAwake: isAwake, mode: mode)
            }
            .store(in: &cancellables)

        // Live-switch Earlybird-29M streaming engine when user changes Transcription mode in Settings.
        state.$sttMode
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { mode in
                if !mode.usesEarlybirdTriggerWhenAvailable {
                    EarlybirdLocalSTT.shared.unloadFromMemory()
                }
                WakeAndSTTManager.shared.syncSTTMode()
            }
            .store(in: &cancellables)

        state.$parakeetModelChoice
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { choice in
                ParakeetLocalSTT.shared.selectModelChoice(choice)
            }
            .store(in: &cancellables)

        // Auto-clear HUD annotations when the user switches away from or quits the annotated app.
        let wsCenter = NSWorkspace.shared.notificationCenter
        FrontApp.shared.note(NSWorkspace.shared.frontmostApplication)
        wsCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: RunLoop.main)
            .sink { note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                FrontApp.shared.note(app)
                let pid = app?.processIdentifier
                AppState.shared.handleWorkspaceAppChanged(activePID: pid)
            }
            .store(in: &cancellables)
        wsCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)
            .receive(on: RunLoop.main)
            .sink { note in
                let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                AppState.shared.handleWorkspaceAppChanged(terminatedPID: pid)
            }
            .store(in: &cancellables)

        // macOS window restoration re-opens the SwiftUI `Settings` scene window at launch whenever
        // the app was last terminated with it visible (the saved state is keyed by bundle ID, so it
        // survives rebuilds and reinstalls, and force-quits preserve it indefinitely). Mindsurf's
        // settings window is on-demand only (⌘, / quick menu), so dismiss any restored instance —
        // restoration can complete slightly after didFinishLaunching, hence the second sweep.
        Task { @MainActor [weak self] in
            guard self != nil else { return }
            Self.dismissRestoredSettingsWindow()
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            Self.dismissRestoredSettingsWindow()
        }
    }

    /// Closes the SwiftUI Settings-scene window if macOS window restoration re-opened it at launch.
    /// The system tags every `Settings` scene window with this identifier (and the same
    /// frame-autosave name — visible as the `NSWindow Frame com_apple_SwiftUI_Settings_window`
    /// prefs key), so either match identifies it.
    static func dismissRestoredSettingsWindow() {
        let settingsWindowID = "com_apple_SwiftUI_Settings_window"
        for window in NSApp.windows
        where window.identifier?.rawValue == settingsWindowID || window.frameAutosaveName == settingsWindowID {
            window.isRestorable = false
            window.close()
        }
    }

    private func currentPopoverCGFrame() -> CGRect? {
        guard let win = popover?.contentViewController?.view.window,
              let primaryH = NSScreen.screens.first?.frame.height else {
            return nil
        }
        let f = win.frame
        return CGRect(x: f.origin.x, y: primaryH - f.origin.y - f.height, width: f.width, height: f.height)
    }

    public func popoverWillShow(_ notification: Notification) {
        PopoverMetricsState.shared.setPopoverVisible(true, cgFrame: currentPopoverCGFrame())
        AppState.shared.refreshMemoryUsage()
        memTimer?.cancel()
        memTimer = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled else { break }
                AppState.shared.refreshMemoryUsage()
            }
        }
    }

    public func popoverDidShow(_ notification: Notification) {
        PopoverMetricsState.shared.setPopoverVisible(true, cgFrame: currentPopoverCGFrame())
    }

    /// Pure check for whether the setup popover should open automatically on launch.
    /// Localhost custom endpoints (e.g. Ollama, LM Studio, MLX) with a non-empty model ID do not require an API key.
    public nonisolated static func needsSetup(
        providerChoice: LLMProviderChoice,
        codexEnabled: Bool = false,
        hasAnthropicKey: Bool,
        hasOpenAIKey: Bool,
        hasCustomKey: Bool,
        hasOpenRouterKey: Bool = false,
        hasGeminiKey: Bool = false,
        customBaseURL: String,
        customModelID: String,
        hasAccessibility: Bool,
        hasScreenRecording: Bool
    ) -> Bool {
        let hasLocalCustomEndpoint: Bool = {
            guard providerChoice == .custom,
                  !customModelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let endpoint = CustomOpenAIClient.resolvedEndpointURL(from: customBaseURL) else {
                return false
            }
            return CustomOpenAIClient.isLocalEndpoint(endpoint)
        }()
        if providerChoice == .codex { return !codexEnabled || !hasAccessibility || !hasScreenRecording }
        if providerChoice == .gemini { return !hasGeminiKey || !hasAccessibility || !hasScreenRecording }
        let hasConfiguredProvider = providerChoice == .openRouter
            ? hasOpenRouterKey
            : hasAnthropicKey || hasOpenAIKey || hasCustomKey || hasLocalCustomEndpoint
        return !hasConfiguredProvider || !hasAccessibility || !hasScreenRecording
    }

    public func popoverDidClose(_ notification: Notification) {
        memTimer?.cancel()
        memTimer = nil
        PopoverMetricsState.shared.setPopoverVisible(false, cgFrame: nil)
        NotificationCenter.default.post(name: .mindsurfSettingsPopoverClosed, object: nil)
    }

    private nonisolated static func wireHardwareCallbacks() {
        InputInjector.shared.onDoubleEscapeAbort = {
            Task { @MainActor in
                // Esc twice in another app must do nothing while Mindsurf is idle (no chime, no hidden undo chip).
                let state = AppState.shared
                let activity = KeyboardAbortPolicy.Activity(
                    phase: state.phase,
                    hasRunningTask: JarvisOrchestrator.shared.hasRunningTask,
                    hasPendingConfirmation: state.pendingConfirmation != nil,
                    isSpeaking: DarianTTSPlayer.shared.isSpeaking,
                    isCommandBarVisible: NotchCommandBarController.shared.isVisible,
                    isGuideActive: GuideModeController.shared.isActive,
                    isRecording: state.isScreenRecording || (state.screenRecordingCountdown ?? 0) > 0,
                    isReplyStreaming: state.isReplyStreaming
                )
                guard KeyboardAbortPolicy.shouldAct(activity) else { return }
                NotchCommandBarController.shared.hide(restoreFocus: false)
                JarvisOrchestrator.shared.emergencyStop(reason: "Stopped via keyboard.")
            }
        }
        InputInjector.shared.onConfirmationHotkey = { approved in
            Task { @MainActor in
                guard AppState.shared.pendingConfirmation != nil else { return }
                if !approved {
                    SafetyGate.shared.resolveConfirmation(approved: false)
                    return
                }
                // Same 300 ms reading delay as the Confirm button, and never right after one of
                // Mindsurf's own key events.
                let shownFor = SafetyGate.shared.confirmationStartedAt.map { Date().timeIntervalSince($0) }
                guard InputInjector.shouldAcceptConfirmHotkey(
                    now: CFAbsoluteTimeGetCurrent(),
                    lastSyntheticKeyAt: InputInjector.shared.lastSyntheticKeyEventAt,
                    secondsSinceCardAppeared: shownFor
                ) else { return }
                SafetyGate.shared.resolveConfirmation(approved: true)
            }
        }
        InputInjector.shared.onManualWakeHotkey = {
            Task { @MainActor in
                NotchCommandBarController.shared.toggle()
            }
        }
        InputInjector.shared.onHumanMouseOverride = {
            Task { @MainActor in
                JarvisOrchestrator.shared.pauseForUserTakeover()
            }
        }
        InputInjector.shared.onCursorGlideFrame = { pt in
            Task { @MainActor in
                AppState.shared.pointerStep(pt)
            }
        }
        InputInjector.shared.onCursorTrip = { pt, seconds in
            Task { @MainActor in AppState.shared.pointerTrip(to: pt, seconds: seconds) }
        }
        InputInjector.shared.onPushToTalkDown = {
            Task { @MainActor in
                WakeAndSTTManager.shared.beginPushToTalkCapture()
            }
        }
        InputInjector.shared.onPushToTalkUp = {
            Task { @MainActor in
                WakeAndSTTManager.shared.endPushToTalkCapture()
            }
        }
        InputInjector.shared.onUserClickObserved = { pt in
            Task { @MainActor in
                GuideModeController.shared.handleUserClick(at: pt)
            }
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPopover()
        return true
    }

    private func applyDockVisibility(_ shown: Bool) {
        let policy: NSApplication.ActivationPolicy = shown ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        let panelWasOpen = popover?.isShown == true
        NSApp.setActivationPolicy(policy)
        guard panelWasOpen else { return }
        // Leaving the Dock deactivates the app, which would close the panel under the user's pointer.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            NSApp.activate(ignoringOtherApps: true)
            self?.showPopover()
        }
    }

    // MARK: - Direct Menu-Bar Popover (No Intermediate Gray Menu)

    private func setupMenuBarAndPopover() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.isVisible = true
        if let button = item.button {
            button.target = self
            button.action = #selector(handleStatusBarClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        self.statusItem = item

        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self
        let rootView = SettingsView(
            appState: AppState.shared,
            onOpenNotchBar: { [weak self] in
                let prior = self?.appBeforePopover
                self?.closePopover()
                NotchCommandBarController.shared.show(preferredPreviousApp: prior)
            },
            onRerunSetup: { [weak self] in
                self?.closePopover()
                OnboardingWindowController.shared.show(startStep: 0)
            },
            onQuit: { [weak self] in
                self?.quitApp()
            }
        )
        let host = NSHostingController(rootView: rootView)
        pop.contentViewController = host
        pop.contentSize = NSSize(width: 444, height: 600)
        self.popover = pop
        PopoverMetricsState.shared.onRequestCloseSettingsPopover = { [weak self] in
            self?.closePopoverAndYieldFocus()
        }
        PopoverMetricsState.shared.onRequestOpenSettingsPopover = { [weak self] in
            self?.openSettingsFromExternal()
        }

        refreshMenuBarAppearance()
    }

    private static let outlinedGlyph = MenuBarGlyph.image(filled: false)
    private static let filledGlyph = MenuBarGlyph.image(filled: true)

    private func refreshMenuBarAppearance() {
        guard let button = statusItem?.button else { return }
        let state = AppState.shared
        // The wave for normal use: outlined while the microphone is off, filled while it is in use.
        // Anything that needs attention keeps its own symbol.
        let attention: String? = switch state.phase {
        case .confirming: "exclamationmark.triangle.fill"
        case .error: "xmark.circle.fill"
        case .sleeping where state.activeWatcherSummary != nil: "eye.circle.fill"
        case .sleeping where state.micFailureNote != nil: "mic.slash.circle.fill"
        default: nil
        }
        if let attention, let symbol = NSImage(systemSymbolName: attention, accessibilityDescription: "Mindsurf") {
            symbol.isTemplate = true
            button.image = symbol
        } else {
            let idle = state.phase == .sleeping && (!state.isLiveMode || state.isListeningPausedForLock)
            button.image = idle ? Self.outlinedGlyph : Self.filledGlyph
        }
        // A small arrow marks an available update without the user having to open Settings.
        button.title = state.availableUpdateTag == nil ? "" : " ↑"
        button.imagePosition = state.availableUpdateTag == nil ? .imageOnly : .imageLeading
        button.toolTip = Self.menuBarTooltip(
            watcher: state.activeWatcherSummary,
            micFailure: state.micFailureNote,
            lastError: state.lastErrorSummary,
            lastErrorAt: state.lastErrorAt,
            updateTag: state.availableUpdateTag,
            pausedForLock: state.isListeningPausedForLock,
            openMicActive: state.isSessionAwake && state.phase == .sleeping,
            voicePackProgress: state.isParakeetDownloading
                ? (state.parakeetStatusNote.isEmpty ? "Downloading the voice pack" : state.parakeetStatusNote)
                : nil
        )
        button.setAccessibilityLabel(Self.menuBarAccessibilityLabel(phase: state.phase, listening: state.isLiveMode || state.isHoldingToTalk))
    }

    /// Tooltip lines for the menu-bar item, most urgent first. Nil when there is nothing to say.
    public nonisolated static func menuBarTooltip(
        watcher: String?,
        micFailure: String?,
        lastError: String?,
        lastErrorAt: Date?,
        updateTag: String?,
        pausedForLock: Bool,
        openMicActive: Bool,
        voicePackProgress: String? = nil,
        now: Date = Date()
    ) -> String? {
        var lines: [String] = []
        if let micFailure, !micFailure.isEmpty {
            lines.append("Microphone: \(micFailure)")
        }
        if let watcher, !watcher.isEmpty {
            lines.append(watcher)
        }
        if pausedForLock {
            lines.append("Listening is paused while the Mac is locked or asleep")
        } else if openMicActive {
            lines.append("Live is listening for your next command")
        }
        // An old error is history, not status: show it for an hour.
        if let lastError, !lastError.isEmpty, let at = lastErrorAt, now.timeIntervalSince(at) < 3_600 {
            let minutes = max(0, Int(now.timeIntervalSince(at) / 60))
            let when = minutes == 0 ? "just now" : "\(minutes) min ago"
            lines.append("Last problem (\(when)): \(lastError)")
        }
        if let voicePackProgress, !voicePackProgress.isEmpty {
            lines.append(voicePackProgress)
        }
        if let updateTag, !updateTag.isEmpty {
            lines.append("Update available: \(updateTag)")
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    public nonisolated static func menuBarAccessibilityLabel(phase: JarvisPhase, listening: Bool) -> String {
        switch phase {
        case .sleeping: return listening ? "Mindsurf, ready" : "Mindsurf, listening off"
        case .listening: return "Mindsurf, listening"
        case .thinking: return "Mindsurf, thinking"
        case .acting: return "Mindsurf, working"
        case .confirming: return "Mindsurf, waiting for confirmation"
        case .error: return "Mindsurf, problem"
        }
    }

    // MARK: - Parakeet residency

    private func syncParakeetResidency(isAwake: Bool, mode: STTProviderMode) {
        let usesParakeet = (mode == .parakeet || mode == .earlybird)
        parakeetUnloadTask?.cancel()
        parakeetUnloadTask = nil
        switch ParakeetResidency.decide(isSessionAwake: isAwake, modeUsesParakeet: usesParakeet, power: .current) {
        case .load:
            ParakeetLocalSTT.shared.warmLoadIfInstalled()
        case .unloadNow:
            ParakeetLocalSTT.shared.unloadFromMemory()
        case .unloadAfter(let seconds):
            parakeetUnloadTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                self.parakeetUnloadTask = nil
                if !AppState.shared.isSessionAwake {
                    ParakeetLocalSTT.shared.unloadFromMemory()
                }
            }
        }
    }

    // MARK: - Lock, display sleep and power

    /// Pauses wake listening while the Mac is locked or the display is asleep (nobody can see what
    /// Mindsurf would do), and eases off when the system asks apps to save power.
    private func installLockAndPowerObservers() {
        guard lockObservers.isEmpty else { return }
        let distributed = DistributedNotificationCenter.default()
        let workspace = NSWorkspace.shared.notificationCenter
        let local = NotificationCenter.default

        func observe(_ center: NotificationCenter, _ name: Notification.Name, _ handler: @escaping @MainActor (JarvisAppDelegate) -> Void) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    handler(self)
                }
            }
            lockObservers.append(token)
        }

        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.pauseListeningForLock(reason: "screen locked") }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.resumeListeningAfterLock(retryIfStillLocked: true) }
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.pauseListeningForLock(reason: "display asleep") }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.resumeListeningAfterLock(retryIfStillLocked: false) }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.pauseListeningForLock(reason: "user switched") }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.resumeListeningAfterLock(retryIfStillLocked: true) }
        observe(local, Notification.Name.NSProcessInfoPowerStateDidChange) { $0.handlePowerStateChanged() }
        observe(local, ProcessInfo.thermalStateDidChangeNotification) { $0.handlePowerStateChanged() }
    }

    private func pauseListeningForLock(reason: String) {
        unlockResumeRetryTask?.cancel()
        unlockResumeRetryTask = nil
        let state = AppState.shared
        guard !state.isListeningPausedForLock else { return }
        state.isListeningPausedForLock = true
        WakeAndSTTManager.shared.stopListening()
        state.appendLog("Listening paused (\(reason))")
    }

    private func resumeListeningAfterLock(retryIfStillLocked: Bool = false) {
        unlockResumeRetryTask?.cancel()
        unlockResumeRetryTask = nil
        let state = AppState.shared
        guard state.isListeningPausedForLock else { return }
        // The display can wake while the screen is still locked; stay paused until it is unlocked.
        if Self.isScreenLocked() {
            if retryIfStillLocked {
                // `com.apple.screenIsUnlocked` can arrive slightly before CGSession clears the lock flag.
                // Retry at 250 ms and 1.0 s so listening reliably resumes after unlock.
                unlockResumeRetryTask = Task { @MainActor [weak self] in
                    let retryDelaysNs: [UInt64] = [250_000_000, 750_000_000]
                    for delayNs in retryDelaysNs {
                        try? await Task.sleep(nanoseconds: delayNs)
                        guard !Task.isCancelled, let self else { return }
                        guard AppState.shared.isListeningPausedForLock else {
                            self.unlockResumeRetryTask = nil
                            return
                        }
                        if !Self.isScreenLocked() {
                            self.unlockResumeRetryTask = nil
                            self.finishResumingListeningAfterLock()
                            return
                        }
                    }
                    self?.unlockResumeRetryTask = nil
                }
            }
            return
        }
        finishResumingListeningAfterLock()
    }

    private func finishResumingListeningAfterLock() {
        let state = AppState.shared
        guard state.isListeningPausedForLock else { return }
        state.isListeningPausedForLock = false
        state.appendLog("Mac unlocked. Voice input stays off until you start it.")
    }

    /// True while the login window owns the screen (locked, or at the fast-user-switching screen).
    private static func isScreenLocked() -> Bool {
        guard let info = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if let locked = info["CGSSessionScreenIsLocked"] as? Bool { return locked }
        if let locked = info["CGSSessionScreenIsLocked"] as? Int { return locked != 0 }
        return false
    }

    private func handlePowerStateChanged() {
        let power = VoicePowerPolicy.current
        AppState.shared.appendLog("Power: \(power.summary)")
        syncParakeetResidency(isAwake: AppState.shared.isSessionAwake, mode: AppState.shared.sttMode)
    }

    @objc private func handleStatusBarClick(_ sender: AnyObject?) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            showQuickContextMenu()
            return
        }
        togglePopover()
    }

    private func togglePopover() {
        if let popover, popover.isShown {
            closePopover()
        } else {
            showPopover()
        }
    }

    /// Opens the menu-bar Settings popover programmatically (e.g. from a reply-card "Add Key" button).
    public func openSettingsFromExternal() {
        showPopover()
    }

    private func showPopover() {
        guard let button = statusItem?.button, let popover else { return }
        if !popover.isShown {
            let front = NSWorkspace.shared.frontmostApplication
            if front?.bundleIdentifier != Bundle.main.bundleIdentifier {
                appBeforePopover = front
            }
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            if let win = popover.contentViewController?.view.window {
                win.makeKey()
                win.makeFirstResponder(nil)
            }
            // AppKit's popover key-view loop can auto-focus the first TextField on the next runloop tick;
            // clear it so no input box is pre-selected when opening the menu.
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 30_000_000)
                self?.popover?.contentViewController?.view.window?.makeFirstResponder(nil)
            }
        }
    }

    private func closePopover() {
        popover?.performClose(nil)
    }

    private func closePopoverAndYieldFocus() {
        popover?.performClose(nil)
        PopoverMetricsState.shared.setPopoverVisible(false, cgFrame: nil)
        NSApp.deactivate()
    }

    private func showQuickContextMenu() {
        guard let button = statusItem?.button else { return }
        closePopover()
        let menu = NSMenu()

        // Shortcuts live in the standard key-equivalent column (HIG "Menus"), not in titles.
        let barItem = NSMenuItem(title: "Notch Command Bar", action: #selector(menuNotchBar), keyEquivalent: " ")
        barItem.keyEquivalentModifierMask = [.option]
        barItem.target = self
        menu.addItem(barItem)

        let liveItem = NSMenuItem(title: AppState.shared.isLiveMode ? "End Live" : "Start Live",
                                  action: #selector(menuLive), keyEquivalent: "")
        liveItem.target = self
        menu.addItem(liveItem)

        let stopItem = NSMenuItem(title: "Stop (or press Esc twice)", action: #selector(menuEmergencyStop), keyEquivalent: "\u{1B}")
        stopItem.keyEquivalentModifierMask = [.option]
        stopItem.target = self
        menu.addItem(stopItem)

        let newSessItem = NSMenuItem(title: "New Session", action: #selector(menuNewSession), keyEquivalent: "")
        newSessItem.target = self
        menu.addItem(newSessItem)

        if AppState.shared.activeWatcherSummary != nil {
            let cancelWatcherItem = NSMenuItem(title: "Cancel Watcher", action: #selector(menuCancelWatcher), keyEquivalent: "")
            cancelWatcherItem.target = self
            menu.addItem(cancelWatcherItem)
        }

        if AppState.shared.lastReplyText != nil {
            menu.addItem(.separator())
            let showLastItem = NSMenuItem(title: "Show Last Reply", action: #selector(menuShowLastReply), keyEquivalent: "")
            showLastItem.target = self
            menu.addItem(showLastItem)

            let copyLastItem = NSMenuItem(title: "Copy Last Reply", action: #selector(menuCopyLastReply), keyEquivalent: "")
            copyLastItem.target = self
            menu.addItem(copyLastItem)
        }

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "Quit Mindsurf", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 5), in: button)
    }

    /// Opens the standard SwiftUI Settings window (the `Settings` scene in `JarvisApp`),
    /// per the macOS convention of a real settings window distinct from the quick-status popover.
    @objc private func menuOpenSettings() {
        NSApp.activate(ignoringOtherApps: true)
        if !NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
            NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
        }
    }

    @objc private func menuLive() {
        if AppState.shared.canStartLive || AppState.shared.isLiveMode {
            WakeAndSTTManager.shared.toggleLiveMode()
        } else {
            showPopover()
        }
    }

    @objc private func menuNotchBar() {
        NotchCommandBarController.shared.show()
    }

    @objc private func menuEmergencyStop() {
        JarvisOrchestrator.shared.emergencyStop()
    }

    @objc private func menuNewSession() {
        JarvisOrchestrator.shared.clearSession(showConfirmation: true)
    }

    @objc private func menuCancelWatcher() {
        LocalWatcherManager.shared.cancelAll()
    }

    @objc private func menuShowLastReply() {
        AppState.shared.recallLastReply()
    }

    @objc private func menuCopyLastReply() {
        guard let text = AppState.shared.lastReplyText, !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        _ = NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func menuQuit() {
        quitApp()
    }

    private func quitApp() {
        NSApplication.shared.terminate(nil)
    }

    /// Runs for every way of quitting: the panel, the menus, Cmd+Q and the Dock.
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        CodexPlanner.shared.disconnect()
        CodexPlanner.terra.disconnect()
        memTimer?.cancel()
        memTimer = nil
        playbackMonitor?.cancel()
        parakeetUnloadTask?.cancel()
        unlockResumeRetryTask?.cancel()
        unlockResumeRetryTask = nil
        DarianTTSPlayer.shared.stop()
        LocalWatcherManager.shared.cancelAll(silent: true)
        GuideModeController.shared.stop(completed: false)
        SileroVADController.shared.unload()
        SmartTurnController.shared.setEnabled(false)
        SpeakerVerifierController.shared.setEnabled(false)
        SpeechEnhancerController.shared.setEnabled(false)
        EarlybirdLocalSTT.shared.unloadFromMemory()
        ParakeetLocalSTT.shared.unloadFromMemory()
        WakeAndSTTManager.shared.setListeningMeterActive(false)
        VoiceMeterState.shared.update(0)
        WakeAndSTTManager.shared.stopListening()
        ScreenVisionEngine.shared.purgeSystemAudioBuffer()
        ScreenVisionEngine.shared.stopLiveBuffer()
        NotchCommandBarController.shared.hide(restoreFocus: false)
        StatusPillController.shared.hide()
        AppState.shared.flushLogsNow()
        if ScreenRecorderEngine.shared.isRecordingOrCountingDown {
            Task { @MainActor in
                await ScreenRecorderEngine.shared.stopRecording(silent: true)
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
        return .terminateNow
    }
}

public struct JarvisApp: App {
    @NSApplicationDelegateAdaptor(JarvisAppDelegate.self) private var delegate

    public init() {}

    public var body: some Scene {
        Settings {
            SettingsView(appState: AppState.shared)
        }
        .commands {
            // With a Dock icon the app has a visible menu bar. Settings opens the usual panel there.
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { PopoverMetricsState.shared.onRequestOpenSettingsPopover?() }
                    .keyboardShortcut(",")
            }
        }
    }
}
