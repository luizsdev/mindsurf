import AppKit
import AVFoundation
import Security
import ServiceManagement
import Speech
import SwiftUI

/// Type and spacing shared by the popover and its settings rows. Colors are in MindsurfTheme.
enum MindsurfPanel {
    static let inset: CGFloat = 14
    static let labelWidth: CGFloat = 92
    static let note = Font.system(size: 12)
    static let body = Font.system(size: 13)
}

struct PushToTalkKeyMenu: View {
    @Binding var trigger: PushToTalkTrigger

    var body: some View {
        Menu {
            Picker("Push to talk", selection: $trigger) {
                ForEach(PushToTalkTrigger.allCases) { item in
                    Text(item.displayName).tag(item)
                }
            }.pickerStyle(.inline)
        } label: {
            HStack(spacing: 6) {
                Text(trigger == .off ? "Off" : "Hold \(trigger.displayName)")
                    .font(.system(size: 13, weight: .medium))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 29)
            .background(GlassFace(radius: 99))
        }
        .menuIndicator(.hidden)
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Push to talk shortcut")
        .accessibilityValue(trigger.displayName)
        .help("Choose a key to hold while speaking")
    }
}

@MainActor
enum MindsurfAccess {
    /// Refreshing permission state must never start a recording. Only the
    /// Live button, push-to-talk key or explicit enrollment may do that.
    static func refresh(_ state: AppState) {
        var access = state.permissions
        access.microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        access.speechRecognition = SFSpeechRecognizer.authorizationStatus() == .authorized
        access.accessibility = AccessibilityEngine.shared.isTrusted(prompt: false)
        access.screenRecording = ScreenVisionEngine.shared.hasScreenRecordingPermission()
        if access.accessibility { InputInjector.shared.startHardwareMonitor() }
        access.inputMonitoring = InputInjector.tapShortcutsWork(
            health: InputInjector.shared.eventTapHealth,
            hasListenAccess: InputInjector.hasInputMonitoringAccess(),
            hasAccessibility: access.accessibility
        )
        guard access != state.permissions else { return }
        if access.microphone && !state.permissions.microphone { state.micFailureNote = nil }
        state.permissions = access
    }

    enum Permission: String {
        case microphone = "Microphone"
        case speech = "SpeechRecognition"
        case shortcuts = "ListenEvent"
        case accessibility = "Accessibility"
        case screen = "ScreenCapture"
    }

    static func request(_ permission: Permission, for state: AppState) {
        switch permission {
        case .microphone:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                Task { @MainActor in
                    _ = await WakeAndSTTManager.shared.requestPermissions()
                    refresh(state)
                }
                return
            }
        case .speech:
            if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                Task { @MainActor in
                    _ = await WakeAndSTTManager.shared.requestSpeechPermission()
                    refresh(state)
                }
                return
            }
        case .shortcuts:
            InputInjector.requestInputMonitoringAccess()
            InputInjector.shared.startHardwareMonitor()
        case .accessibility:
            _ = AccessibilityEngine.shared.isTrusted(prompt: true)
        case .screen:
            _ = ScreenVisionEngine.shared.requestScreenRecordingPermission()
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(permission.rawValue)") {
            NSWorkspace.shared.open(url)
        }
        refresh(state)
    }
}

public struct SettingsView: View {
    @ObservedObject var appState: AppState
    private let onOpenNotchBar: (() -> Void)?
    private let onRerunSetup: (() -> Void)?
    private let onQuit: (() -> Void)?

    private enum FocusField: Hashable {
        case anthropicKey, openAIKey, openRouterKey, geminiKey, customBaseURL, customModelID, customKey, jevKey, geminiDecisionKey, groqKey
        case manualCommand, newBlockedApp, cdpPort
    }

    @FocusState private var focusedField: FocusField?
    @State private var openAIInput: String = ""
    @State private var openRouterInput = ""
    @State private var geminiInput = ""
    @State private var anthropicInput: String = ""
    @State private var customKeyInput: String = ""
    @State private var jevKeyInput: String = ""
    @State private var geminiDecisionKeyInput: String = ""
    @State private var groqKeyInput: String = ""
    @State private var groqStatusNote: String = ""
    @State private var newBlockedAppInput: String = ""
    @State private var keyStatusNote: String = ""
    @State private var mcpCopiedNote: Bool = false
    @State private var manualCommand: String = ""
    enum Section: String, CaseIterable {
        case home = "Home", model = "Model", settings = "Settings", advanced = "Advanced"
        /// Advanced opens from the ⋯ menu, so it has no tab of its own.
        static let tabs: [Section] = [.home, .model, .settings]
        var tab: Section { self == .advanced ? .settings : self }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var section: Section = .home
    @State private var movingForward = true
    @State private var showAdvModel: Bool = false
    @State private var showExperiments = false
    @State private var showAdvVoice: Bool = false
    @State private var showAdvAutomation: Bool = false
    @State private var showAdvSystem: Bool = false
    @State private var detectedModels: [String] = []
    @State private var detectedModelsBaseURL: String = ""
    @State private var endpointStatusNote: String = ""
    @State private var isDetectingModels: Bool = false
    @State private var memoryClearedNote: Bool = false
    @State private var shortcutsClearedNote: Bool = false
    @State private var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)
    @State private var launchAtLoginNote: String = ""
    @State private var keyStatusIsProblem: Bool = false
    @State private var isCheckingKey: Bool = false
    @State private var verifyKeyGeneration: Int = 0
    @State private var showThingsToTry: Bool = false
    @State private var diagnosticsCopiedNote: Bool = false
    @State private var inputDevices: [AudioInputDeviceInfo] = []
    @Environment(\.colorScheme) private var colorScheme
    @State private var showPermissions = false
    @State private var showActivity = false
    @State private var permissionRepairNote: String = ""
    @State private var permissionCheckNote: String = ""

    public init(
        appState: AppState = .shared,
        onOpenNotchBar: (() -> Void)? = nil,
        onRerunSetup: (() -> Void)? = nil,
        onQuit: (() -> Void)? = nil
    ) {
        self.appState = appState
        self.onOpenNotchBar = onOpenNotchBar
        self.onRerunSetup = onRerunSetup
        self.onQuit = onQuit
    }

    private var needsAccount: Bool {
        JarvisAppDelegate.needsSetup(
            providerChoice: appState.providerChoice,
            codexEnabled: appState.codexEnabled,
            hasAnthropicKey: appState.hasAnthropicKey,
            hasOpenAIKey: appState.hasOpenAIKey,
            hasCustomKey: appState.hasCustomKey,
            hasOpenRouterKey: appState.hasOpenRouterKey,
            hasGeminiKey: appState.hasGeminiKey,
            customBaseURL: appState.customBaseURL,
            customModelID: appState.customModelID,
            hasAccessibility: true, hasScreenRecording: true
        )
    }

    /// False only in render tests, which must not read devices or credentials.
    var queriesSystem = true

    @ViewBuilder
    public var body: some View {
        if queriesSystem { connectedContent } else { settingsContent }
    }

    private var connectedContent: some View {
        settingsContent
        .frame(width: 444, height: 600)
        .onAppear {
            appState.refreshKeychainStatus()
            appState.isEarlybirdAvailable = EarlybirdLocalSTT.isAvailableOnDisk()
            appState.isSileroVADInstalled = SileroVADController.isModelCachedOnDisk()
            appState.isSmartTurnInstalled = SmartTurnController.isModelCachedOnDisk()
            appState.isSpeakerModelInstalled = SpeakerVerifierController.isModelCachedOnDisk()
            appState.isSpeakerEnrolled = SpeakerVerifierController.shared.isEnrolled
            appState.speakerEnrollProgress = SpeakerVerifierController.shared.isEnrolled
                ? SpeakerVerifierController.requiredEnrollmentPhrases
                : SpeakerVerifierController.shared.pendingEnrollmentCount(deviceID: SpeakerVerifierController.currentDefaultInputDeviceUID())
            appState.isEnhancerModelInstalled = SpeechEnhancerController.isModelCachedOnDisk()
            ParakeetLocalSTT.shared.refreshInstallState()
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            refreshPermissions()
            dismissFocus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if PopoverMetricsState.shared.isVisible || showPermissions { refreshPermissions() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .mindsurfSettingsPopoverClosed)) { _ in
            showPermissions = false
            cancelPendingKeyVerification()
            openAIInput = ""
            openRouterInput = ""
            geminiInput = ""
            anthropicInput = ""
            customKeyInput = ""
            jevKeyInput = ""
            geminiDecisionKeyInput = ""
            groqKeyInput = ""
            groqStatusNote = ""
            keyStatusNote = ""
            detectedModels = []
            detectedModelsBaseURL = ""
            endpointStatusNote = ""
        }
        .task {
            try? await Task.sleep(nanoseconds: 40_000_000)
            dismissFocus()

            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if !Task.isCancelled && needsPermissions && (showPermissions || PopoverMetricsState.shared.isVisible) {
                    refreshPermissions()
                }
            }
        }
    }

    // Fixed navigation keeps Live and the Account tab one click away.
    var settingsContent: some View {
        VStack(spacing: 0) {
            headerRow
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            navigation
                .padding(.horizontal, 18)
            // Stacked, so the page that leaves never pushes the one arriving.
            ZStack {
                ScrollView {
                    pageContent(section)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 16)
                        .background(Color.clear.contentShape(Rectangle()).onTapGesture { dismissFocus() })
                }
                .id(section)
                .transition(MindsurfMotion.page(from: movingForward ? 22 : -22, reduced: reduceMotion))
            }
        }
        .background(SkyBackdrop())
        .animation(reduceMotion ? nil : MindsurfMotion.settle, value: section)
    }

    private var navigation: some View {
        HStack(spacing: 2) {
            ForEach(Section.tabs, id: \.self) { page in
                let selected = page == section.tab
                Button {
                    movingForward = Section.allCases.firstIndex(of: page)! > Section.allCases.firstIndex(of: section)!
                    section = page
                } label: {
                    Text(page.rawValue)
                        .font(.system(size: 14, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.primary : MindsurfTheme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .background {
            SlidingHighlight(index: Section.tabs.firstIndex(of: section.tab)!, count: Section.tabs.count) {
                GlassFace(radius: 99)
            }
        }
        .padding(3)
        .background(MindsurfTheme.well, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings")
        .onChange(of: section) { _, _ in dismissFocus() }
    }

    func pageContent(_ page: Section) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            switch page {
            case .home:
                listeningStatusBanner
                liveControls
                commandField
                pushToTalkRow
                if needsPermissions || needsAccount { setupList }
                suggestions
                if appState.sessionTurnCount > 0 || !appState.drawings.isEmpty || appState.activeWatcherSummary != nil {
                    sessionBar
                }
                keyboardHints
            case .model:
                apiCard
                if SwoopletEngine.hasLocalFastModel {
                    LocalFastRouterCard(appState: appState)
                }
            case .settings:
                essentialSettings
            case .advanced:
                Text("Most people never need these. The defaults are good.")
                    .font(MindsurfPanel.note).foregroundStyle(MindsurfTheme.textSecondary)
                    .padding(.leading, 2)
                advancedDisclosure
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .buttonStyle(MindsurfButton())
        .toggleStyle(MindsurfSwitch())
    }

    private var micStatus: String {
        if appState.isSpeakerEnrollingPhrase { return "Recording voice sample" }
        if appState.isLiveMode {
            return appState.isOpenMicHeldForMedia ? "Live paused" : "Live"
        }
        return appState.isHoldingToTalk ? "Listening" : "Mic off"
    }

    private var headerRow: some View {
        HStack(spacing: 12) {
            if section != .home {
                MindsurfCloud(size: 32)
                    .padding(.leading, 2)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Mindsurf")
                    .font(.system(size: 17, weight: .semibold))
                    .tracking(-0.2)
                Text(micStatus)
                    .font(MindsurfPanel.body)
                    .foregroundStyle(appState.isLiveMode ? accent : MindsurfTheme.textSecondary)
                    .contentTransition(.opacity)
            }
            Spacer()
            if section != .home && appState.isLiveMode {
                Button("End Live") { WakeAndSTTManager.shared.toggleLiveMode() }
                    .buttonStyle(MindsurfButton())
                    .controlSize(.small)
            }
            Menu {
                if let onOpenNotchBar {
                    Button("Open command bar  \(appState.notchBarHotkey.displayName)", action: onOpenNotchBar)
                }
                Button("New session") { JarvisOrchestrator.shared.clearSession(showConfirmation: true) }
                if let onRerunSetup { Button("Run setup again", action: onRerunSetup) }
                Button("Advanced settings") {
                    movingForward = true
                    section = .advanced
                }
                Divider()
                Button("Quit Mindsurf") {
                    if let onQuit { onQuit() }
                    else {
                        WakeAndSTTManager.shared.stopListening()
                        appState.flushLogsNow()
                        NSApplication.shared.terminate(nil)
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .bold))
                    .frame(width: 32, height: 32)
                    .background(GlassFace(radius: 99))
                    .contentShape(Rectangle())
            }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel("Mindsurf menu")
            .help("Command bar, new session, setup and quit")
        }
    }

    private var accent: Color { MindsurfTheme.accent }

    private func rowIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 16, weight: .medium))
            .frame(width: 22)
            .foregroundStyle(Color.primary.opacity(0.9))
            .accessibilityHidden(true)
    }

    private var pushToTalkRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Push to talk").font(.system(size: 14, weight: .medium))
                if appState.pushToTalkTrigger != .off && !appState.permissions.inputMonitoring {
                    Button("Allow shortcuts") { MindsurfAccess.request(.shortcuts, for: appState) }
                        .buttonStyle(.plain)
                        .font(MindsurfPanel.note)
                        .foregroundStyle(accent)
                } else if appState.pushToTalkMode == .smartDictation && appState.pushToTalkTrigger != .off {
                    Text("Dictate into the active app").font(MindsurfPanel.note).foregroundStyle(MindsurfTheme.textSecondary)
                }
            }
            Spacer(minLength: 5)
            PushToTalkKeyMenu(trigger: $appState.pushToTalkTrigger)
        }
        .padding(.horizontal, 2)
        .frame(minHeight: 36)
    }

    /// The logo is the voice display: the cloud rises as you speak.
    private var liveControls: some View {
        let live = appState.isLiveMode
        let needsMic = !live && !appState.permissions.microphone
        let needsSpeech = !live && usesAppleSpeech && !appState.permissions.speechRecognition
        let available = live || needsMic || needsSpeech || appState.canStartLive
        let hearing = (live && !appState.isOpenMicHeldForMedia) || appState.isHoldingToTalk
        return VStack(spacing: 0) {
            // Smaller while setup rows need the room.
            LiveCloud(active: hearing, size: needsPermissions || needsAccount ? 112 : 148)
                .padding(.top, 6)
            MorphText(hearing ? "Listening" : (live ? "Live is paused" : "Ready when you are"))
                .font(.system(size: 22, weight: .semibold))
                .tracking(-0.4)
                .padding(.top, 8)
            Group {
                if hearing {
                    HeardPreview()
                } else {
                    Text(live ? "Resumes when the media stops" : "Start Live and talk freely until you end it")
                        .font(MindsurfPanel.body)
                        .foregroundStyle(MindsurfTheme.textSecondary)
                }
            }
            .padding(.top, 3)
            Button {
                if needsMic { MindsurfAccess.request(.microphone, for: appState) }
                else if needsSpeech { MindsurfAccess.request(.speech, for: appState) }
                else { WakeAndSTTManager.shared.toggleLiveMode() }
            } label: {
                MorphText(live ? "End Live" : (needsMic ? "Allow mic" : (needsSpeech ? "Allow speech" : "Start Live")))
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 168, height: 42)
                    .foregroundStyle(live ? Color.primary : Color.white)
                    .background { if live { GlassFace(radius: 99) } else { AzureFace() } }
                    .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .disabled(!available)
            .opacity(available ? 1 : 0.5)
            .padding(.top, 14)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 8)
        .animation(reduceMotion ? nil : MindsurfMotion.settle, value: hearing)
    }

    private var commandField: some View {
        let blank = manualCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 10) {
            TextField("Type a command", text: $manualCommand)
                .font(.system(size: 14))
                .textFieldStyle(.plain)
                .focused($focusedField, equals: .manualCommand)
                .onSubmit(runManual)
            if blank && focusedField != .manualCommand {
                Text(RestingTypeBarLayout.keycapHint(forHotkeyName: appState.notchBarHotkey.displayName))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(MindsurfTheme.textSecondary)
                    .padding(.horizontal, 7)
                    .frame(height: 22)
                    .background(MindsurfTheme.well, in: Capsule())
                    .help("Open the command bar from any app")
                    .accessibilityLabel("Open the command bar with \(appState.notchBarHotkey.displayName)")
            }
            if appState.phase == .acting || appState.phase == .thinking {
                Button("Stop", role: .destructive) { JarvisOrchestrator.shared.emergencyStop() }
                    .controlSize(.small)
            }
            Button(action: runManual) {
                Image(systemName: "arrow.right")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(blank ? Color.primary.opacity(0.6) : .white)
                    .frame(width: 30, height: 30)
                    .background { if blank { Circle().fill(MindsurfTheme.well) } else { AzureFace() } }
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .disabled(blank)
            .animation(reduceMotion ? nil : MindsurfMotion.soft, value: blank)
            .accessibilityLabel("Send command")
            .help("Send command with Return")
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .frame(height: 46)
        .background(GlassFace(radius: 99))
    }

    private func dismissFocus() {
        focusedField = nil
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    /// Says why Mindsurf cannot hear right now, instead of leaving it to a log line.
    @ViewBuilder
    private var listeningStatusBanner: some View {
        if let micNote = appState.micFailureNote {
            let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
            if micStatus == .denied || micStatus == .restricted {
                noticeBanner(icon: "mic.slash.fill", tint: MindsurfTheme.warning, text: "Mindsurf can't hear you. \(micNote)", buttonTitle: "Open Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                        NSWorkspace.shared.open(url)
                    }
                    refreshPermissions()
                }
            } else {
                noticeBanner(icon: "mic.slash.fill", tint: MindsurfTheme.warning, text: "Mindsurf can't hear you. \(micNote)", buttonTitle: "Retry") {
                    WakeAndSTTManager.shared.retryMicrophone()
                }
            }
        } else if appState.isListeningPausedForLock {
            noticeBanner(
                icon: "lock.fill",
                tint: .secondary,
                text: "Listening is paused while the Mac is locked or the display is asleep.",
                buttonTitle: nil,
                action: nil
            )
        } else if appState.isOpenMicHeldForMedia {
            noticeBanner(
                icon: "speaker.wave.2.fill",
                tint: .secondary,
                text: "Live is paused while media plays through the speakers. Hold your talk key for a command.",
                buttonTitle: nil,
                action: nil
            )
        }
    }

    private func noticeBanner(
        icon: String,
        tint: Color,
        text: String,
        buttonTitle: String?,
        action: (() -> Void)?
    ) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(MindsurfPanel.note)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let buttonTitle, let action {
                Button(buttonTitle, action: action)
                    .controlSize(.mini)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .mindsurfCard()
    }

    /// After an update, macOS can keep showing Mindsurf as allowed while the permission no longer
    /// applies to the new copy. This card explains the remove-and-re-add step and offers to do the
    /// removal.
    @ViewBuilder
    private var stalePermissionCard: some View {
        let stale = PermissionRepair.staleKinds(
            hasCompletedOnboarding: appState.hasCompletedOnboarding,
            accessibility: appState.permissions.accessibility,
            screenRecording: appState.permissions.screenRecording
        )
        if !stale.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(MindsurfTheme.warning)
                        .accessibilityHidden(true)
                    Text("\(stale.map(\.title).joined(separator: " and ")) needs to be granted again")
                        .font(MindsurfPanel.body.weight(.semibold))
                }
                Text(PermissionRepair.explanation)
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(stale, id: \.rawValue) { kind in
                    HStack(spacing: 6) {
                        Text(kind.title)
                            .font(MindsurfPanel.note.weight(.medium))
                        Spacer()
                        Button("Reset Mindsurf's Entry") {
                            repairPermission(kind)
                        }
                        .controlSize(.mini)
                        .help("Removes Mindsurf's old entry so macOS asks again, then opens the \(kind.title) list")
                        Button("Open Settings") {
                            if let url = URL(string: kind.settingsURL) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.mini)
                    }
                }
                if !permissionRepairNote.isEmpty {
                    Text(permissionRepairNote)
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MindsurfTheme.warning.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(MindsurfTheme.warning.opacity(0.25), lineWidth: 0.75)
            )
        }
    }

    private func repairPermission(_ kind: PermissionRepair.Kind) {
        let cleared = PermissionRepair.resetOwnEntry(kind: kind)
        switch kind {
        case .accessibility:
            _ = AccessibilityEngine.shared.isTrusted(prompt: true)
        case .screenRecording:
            _ = ScreenVisionEngine.shared.requestScreenRecordingPermission()
        }
        if let url = URL(string: kind.settingsURL) {
            NSWorkspace.shared.open(url)
        }
        permissionRepairNote = cleared
            ? "Old entry removed. Turn Mindsurf on in the \(kind.title) list. Screen Recording also needs Mindsurf to be quit and reopened."
            : "Could not remove the old entry automatically. In the \(kind.title) list, select Mindsurf, click the minus button, then add it again."
        refreshPermissions()
    }

    // MARK: - Home shortcuts

    private var usesAppleSpeech: Bool {
        !appState.isEarlybirdAvailable || !appState.sttMode.usesEarlybirdTriggerWhenAvailable
    }

    private var needsPermissions: Bool {
        let permissions = appState.permissions
        return !permissions.microphone || !permissions.accessibility || !permissions.screenRecording
            || !permissions.inputMonitoring || (usesAppleSpeech && !permissions.speechRecognition)
    }

    private var accountLabel: String {
        switch appState.providerChoice {
        case .codex: return "ChatGPT"
        case .auto: return "Account"
        default: return appState.providerChoice.displayName
        }
    }

    /// Only unfinished steps appear here. Permissions stay reachable under Advanced.
    private var setupList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                sectionTitle("Finish setup")
                Spacer()
                Text("\((needsPermissions ? 1 : 0) + (needsAccount ? 1 : 0)) left")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
            .padding(.bottom, 4)
            if needsPermissions {
                setupRow("Permissions", detail: "Let Mindsurf hear, see and click", icon: "lock.shield",
                         action: showPermissions ? "Hide" : "Review") {
                    showPermissions.toggle()
                    if showPermissions { refreshPermissions() }
                }
                if showPermissions {
                    permissionsList
                    stalePermissionCard
                }
            }
            if needsPermissions && needsAccount { Divider() }
            if needsAccount {
                setupRow(appState.providerChoice == .codex ? "Connect ChatGPT" : "Connect a model",
                         detail: "Needed to answer your requests", icon: "person.crop.circle", action: "Set up") {
                    dismissFocus()
                    section = .model
                }
            }
        }
        .padding(.horizontal, 2)
        .animation(reduceMotion ? nil : MindsurfMotion.settle, value: showPermissions)
    }

    private func setupRow(
        _ title: String, detail: String, icon: String, action: String, perform: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            rowIcon(icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .medium))
                Text(detail).font(MindsurfPanel.note).foregroundStyle(MindsurfTheme.textSecondary)
            }
            Spacer(minLength: 8)
            Button(action: perform) {
                Text(action)
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(GlassFace(radius: 99))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(action) \(title)")
        }
        .frame(minHeight: 52)
    }

    /// With setup done the first phrases are shown in place. Until then they stay behind one row.
    private var suggestions: some View {
        let ready = !needsPermissions && !needsAccount
        return VStack(alignment: .leading, spacing: 0) {
            Button { showThingsToTry.toggle() } label: {
                HStack {
                    sectionTitle("Try saying")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(MindsurfTheme.textSecondary)
                        .rotationEffect(.degrees(showThingsToTry ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showThingsToTry ? "Hide examples" : "Show all examples")
            if showThingsToTry {
                examples.padding(.top, 4)
            } else if ready {
                HStack(spacing: 8) {
                    ForEach(ThingsToTry.examples.prefix(3)) { example in
                        Button(example.phrase) { useExample(example) }
                            .buttonStyle(MindsurfButton())
                            .controlSize(.small)
                            .accessibilityHint("Places this example in the command field")
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, 2)
        .animation(reduceMotion ? nil : MindsurfMotion.settle, value: showThingsToTry)
    }

    private func useExample(_ example: ThingsToTry.Example) {
        manualCommand = example.phrase
        showThingsToTry = false
        focusedField = .manualCommand
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(MindsurfTheme.textSecondary)
            .accessibilityAddTraits(.isHeader)
    }

    private var permissionsList: some View {
        let access = appState.permissions
        return VStack(alignment: .leading, spacing: 10) {
            permissionRow(.microphone, "Microphone", "Speak with Live or push to talk.", access.microphone)
            if usesAppleSpeech {
                permissionRow(.speech, "Speech Recognition", "Turn speech into text with Apple Speech.", access.speechRecognition)
            }
            permissionRow(.shortcuts, "Input Monitoring", "Use push to talk and double Escape.", access.inputMonitoring)
            permissionRow(.accessibility, "Accessibility", "Click, type and scroll on your behalf.", access.accessibility)
            permissionRow(.screen, "Screen Recording", "Answer questions about your screen.", access.screenRecording)
        }.padding(.bottom, 12)
    }

    private func permissionRow(_ kind: MindsurfAccess.Permission, _ title: String, _ detail: String, _ granted: Bool) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 12)).foregroundStyle(MindsurfTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if granted {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(MindsurfTheme.success)
                    .accessibilityLabel("\(title) allowed")
            } else {
                Button("Allow") { MindsurfAccess.request(kind, for: appState) }
                    .controlSize(.small)
                    .accessibilityLabel("Allow \(title)")
            }
        }
    }

    private var keyboardHints: some View {
        Text("Stop anytime · \(appState.abortHotkey.displayName)")
            .font(MindsurfPanel.note)
            .foregroundStyle(MindsurfTheme.textSecondary)
            .frame(maxWidth: .infinity)
    }

    private var examples: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Choose a phrase to edit it before sending.")
                    .foregroundStyle(MindsurfTheme.textSecondary)
                    .font(MindsurfPanel.note)
                Spacer()
                Button {
                    PopoverMetricsState.shared.onRequestCloseSettingsPopover?()
                    appState.playOfflineDemoTour()
                } label: {
                    Label("Play demo", systemImage: "play.circle")
                }
                .controlSize(.small)
                .disabled(appState.phase != .sleeping || appState.pendingConfirmation != nil)
                .help("See Mindsurf in action without sending a request")
            }
            ForEach(ThingsToTry.examples) { example in
                Button { useExample(example) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(example.phrase).font(.system(size: 13, weight: .medium))
                        Text(example.note).font(MindsurfPanel.note).foregroundStyle(MindsurfTheme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Places this example in the command field")
            }
            Divider()
            Text(ThingsToTry.howToStop).font(MindsurfPanel.note).fixedSize(horizontal: false, vertical: true)
            Text("Move the mouse while Mindsurf is clicking to take control back.")
                .font(MindsurfPanel.note).foregroundStyle(MindsurfTheme.textSecondary)
            Divider()
            Text("Personalize Mindsurf").font(.system(size: 13, weight: .medium))
            Text("Instructions and voice shortcuts are stored in text files on this Mac.")
                .font(MindsurfPanel.note).foregroundStyle(MindsurfTheme.textSecondary)
            HStack {
                Button("Instructions") { JarvisMemoryStore.shared.openInDefaultEditor() }
                Button("Shortcuts") { JarvisShortcutStore.shared.openInDefaultEditor() }
            }
            .controlSize(.small)
        }
        .padding(.bottom, 14)
    }

    private var hasMonthlyUsageStats: Bool {
        appState.monthlyUsageStats.totalInputTokens > 0
            || appState.monthlyUsageStats.totalCachedReadTokens > 0
            || appState.monthlyUsageStats.totalEstimatedUSD > 0
    }

    // MARK: - Session Quick Bar

    private var sessionBar: some View {
        let turns = max(1, appState.sessionTurnCount / 2)
        let hasHistory = appState.sessionTurnCount > 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: hasHistory ? "bubble.left.and.bubble.right.fill" : "bubble.left")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(hasHistory ? accent : MindsurfTheme.textSecondary)

                Text(hasHistory
                     ? "Session active · \(turns) \(turns == 1 ? "turn" : "turns")"
                     : "No conversation yet")
                    .font(MindsurfPanel.body.weight(.semibold))
                    .foregroundStyle(hasHistory ? Color.primary : MindsurfTheme.textSecondary)
                    .lineLimit(1)

                Spacer()

                if !appState.drawings.isEmpty {
                    Button {
                        appState.clearDrawings()
                    } label: {
                        Label("Clear Drawings", systemImage: "eraser")
                            .font(MindsurfPanel.note.weight(.medium))
                    }
                    .buttonStyle(MindsurfButton())
                    .controlSize(.small)
                    .help("Clear on-screen drawings")
                }

                if hasHistory {
                    Button {
                        JarvisOrchestrator.shared.clearSession(showConfirmation: true)
                    } label: {
                        Label("New Session", systemImage: "arrow.counterclockwise")
                            .font(MindsurfPanel.note.weight(.semibold))
                    }
                    .buttonStyle(MindsurfButton())
                    .controlSize(.small)
                    .help("Clear conversation context and start fresh (or say \"new session\")")
                } else {
                    Button {
                        JarvisOrchestrator.shared.clearSession(showConfirmation: true)
                    } label: {
                        Label("New Session", systemImage: "arrow.counterclockwise")
                            .font(MindsurfPanel.note.weight(.semibold))
                    }
                    .buttonStyle(MindsurfButton())
                    .controlSize(.small)
                    .help("Clear conversation context and start fresh (or say \"new session\")")
                }
            }

            if let watcher = appState.activeWatcherSummary, !watcher.isEmpty {
                Divider()
                HStack(spacing: 6) {
                    Image(systemName: "eye.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(watcher)
                        .font(MindsurfPanel.note.weight(.medium))
                        .foregroundStyle(MindsurfTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Button {
                        LocalWatcherManager.shared.cancelAll()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(MindsurfTheme.textSecondary)
                            .frame(width: 16, height: 16)
                            .background(Color.primary.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Cancel active screen watcher")
                    .accessibilityLabel("Cancel screen watcher")
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .mindsurfCard()
    }

    // MARK: - API Keys (BYOK)

    private var isGeminiCustomEndpoint: Bool {
        let u = appState.customBaseURL.lowercased()
        let m = appState.customModelID.lowercased()
        return u.contains("googleapis.com") || u.contains("gemini") || m.contains("gemini")
    }

    private var customEndpointWarning: String? {
        if isGeminiCustomEndpoint {
            return "Uses 0-1000 coordinates automatically on Auto (tuned best for Claude Haiku 5.5)."
        }
        let lowModel = appState.customModelID.lowercased()
        if !lowModel.contains("haiku-5-5") && !lowModel.contains("haiku-5.5") {
            return "Tuned for Claude Haiku 5.5 (or use the OpenRouter tab above)."
        }
        return nil
    }

    private var effortNote: String {
        if appState.providerChoice == .codex { return "Codex uses its configured model. Lowest and Low both use low reasoning." }
        if appState.providerChoice == .openAI {
            return "On GPT-6 Luna, Lowest skips thinking (fastest), Low adds a little, and Max equals High."
        }
        if appState.providerChoice == .openRouter {
            if OpenRouterCatalog.usesAnthropicMessagesAPI(modelID: appState.openRouterModelID) {
                return "On Anthropic models via OpenRouter, Lowest and Low are the same (both use low). Medium is the first step up."
            }
            return "Lowest omits the reasoning setting. Low to High send it; Max sends High."
        }
        if appState.providerChoice == .gemini {
            return "On Gemini, Lowest keeps thinking to a minimum (fastest). Max equals High."
        }
        if appState.providerChoice == .custom {
            return "Lowest omits the reasoning setting. Low to High send it; Max sends High."
        }
        return "On Anthropic, Lowest and Low are the same (both use low). Medium is the first step up."
    }

    @ViewBuilder
    private var apiCard: some View {
        card("Model") {
            if appState.providerChoice != .custom && appState.providerChoice != .codex {
                Text("Already use ChatGPT? Choose ChatGPT to connect your plan through Codex. Other providers need an API key.")
                    .font(.system(size: 12)).foregroundStyle(MindsurfTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if appState.providerChoice == .custom {
                HStack(spacing: 8) {
                    Image(systemName: "server.rack")
                        .foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Custom endpoint")
                            .font(MindsurfPanel.body.weight(.medium))
                        Text(appState.customModelID.isEmpty ? appState.customBaseURL : appState.customModelID)
                            .font(MindsurfPanel.note)
                            .foregroundStyle(MindsurfTheme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("Use Cloud") {
                        cancelPendingKeyVerification()
                        keyStatusNote = ""
                        appState.providerChoice = .anthropic
                    }
                    .controlSize(.mini)
                }
                if let warning = customEndpointWarning {
                    Text(warning)
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.warning)
                }
            } else {
                MindsurfSegments("Provider", selection: $appState.providerChoice, options: [(LLMProviderChoice.anthropic, "Anthropic"), (LLMProviderChoice.openAI, "OpenAI"), (LLMProviderChoice.gemini, "Gemini"), (LLMProviderChoice.openRouter, "OpenRouter"), (LLMProviderChoice.codex, "ChatGPT")])
                .onChange(of: appState.providerChoice) { _, _ in
                    cancelPendingKeyVerification()
                    keyStatusNote = ""
                    openRouterInput = ""
                    geminiInput = ""
                    dismissFocus()
                }

                if appState.providerChoice == .codex {
                    CodexAccountView(state: appState)
                } else if appState.providerChoice == .openRouter {
                    openRouterSettings
                } else if appState.providerChoice == .gemini {
                    geminiKeyRow
                    Text("Gemini Helium reads your screen and plans each step. Masked screenshots and your requests go to Google. On Google's free tier they may be used to improve its products.")
                        .font(MindsurfPanel.note).foregroundStyle(MindsurfTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if appState.providerChoice == .openAI {
                    HStack(spacing: 6) {
                        Text("Model")
                            .font(MindsurfPanel.note)
                            .foregroundStyle(MindsurfTheme.textSecondary)
                        Text("GPT-6 Luna")
                            .font(MindsurfPanel.note.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                        Spacer()
                    }
                    Text("For a ChatGPT plan, choose ChatGPT above. OpenAI uses an API key.")
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.textSecondary)
                    keyRow(
                        label: "OpenAI",
                        placeholder: "sk-...",
                        field: .openAIKey,
                        isSaved: appState.hasOpenAIKey,
                        input: $openAIInput,
                        onSave: {
                            saveProviderKey(openAIInput, enteredFor: .openAI) { openAIInput = "" }
                        },
                        onClear: {
                            cancelPendingKeyVerification()
                            KeychainStore.delete(.openAI)
                            appState.refreshKeychainStatus()
                            keyStatusNote = "OpenAI key removed."
                            dismissFocus()
                        }
                    )
                } else {
                    HStack(spacing: 6) {
                        Text("Model")
                            .font(MindsurfPanel.note)
                            .foregroundStyle(MindsurfTheme.textSecondary)
                        Text("Claude Haiku 5.5")
                            .font(MindsurfPanel.note.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(accent.opacity(0.14), in: Capsule())
                        Spacer()
                    }
                    keyRow(
                        label: "Anthropic",
                        placeholder: "sk-ant-...",
                        field: .anthropicKey,
                        isSaved: appState.hasAnthropicKey,
                        input: $anthropicInput,
                        onSave: {
                            saveProviderKey(anthropicInput, enteredFor: .anthropic) { anthropicInput = "" }
                        },
                        onClear: {
                            cancelPendingKeyVerification()
                            KeychainStore.delete(.anthropic)
                            appState.refreshKeychainStatus()
                            keyStatusNote = "Anthropic key removed."
                            dismissFocus()
                        }
                    )
                }
            }

            if !keyStatusNote.isEmpty {
                HStack(spacing: 5) {
                    if isCheckingKey {
                        ProgressView().controlSize(.mini)
                    }
                    Text(keyStatusNote)
                        .font(MindsurfPanel.note)
                        .foregroundStyle(
                            (keyStatusNote.hasPrefix("Could not save") || keyStatusIsProblem) ? MindsurfTheme.warning : MindsurfTheme.textSecondary
                        )
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

        }

    }

    private func cancelPendingKeyVerification() {
        verifyKeyGeneration &+= 1
        isCheckingKey = false
        keyStatusIsProblem = false
    }

    /// Checks a freshly saved key with one read-only request, so a typo or an empty
    /// account shows up now instead of on the first real command.
    private func verifySavedKey(_ key: String, provider: APIKeyValidator.Provider) {
        verifyKeyGeneration &+= 1
        let generation = verifyKeyGeneration
        isCheckingKey = true
        keyStatusIsProblem = false
        keyStatusNote = "Key saved. Checking it…"
        Task { @MainActor in
            let result = await APIKeyValidator.validate(provider: provider, key: key)
            guard verifyKeyGeneration == generation else { return }
            isCheckingKey = false
            keyStatusIsProblem = result.isProblem
            keyStatusNote = result.note
        }
    }

    private func saveProviderKey(_ raw: String, enteredFor expected: LLMProviderChoice, clearInput: () -> Void) {
        let savedKey = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !savedKey.isEmpty else { return }
        let detected = APIKeyAutoDetect.provider(for: savedKey)
        let target: LLMProviderChoice = {
            if let detected, detected != expected { return detected }
            return expected
        }()
        let keychainSlot: KeychainStore.Account
        let validatorProvider: APIKeyValidator.Provider
        let label: String
        switch target {
        case .anthropic:
            keychainSlot = .anthropic; validatorProvider = .anthropic; label = "Anthropic"
        case .openAI:
            keychainSlot = .openAI; validatorProvider = .openAI; label = "OpenAI"
        case .gemini:
            keychainSlot = .gemini; validatorProvider = .gemini; label = "Gemini"
        case .openRouter:
            keychainSlot = .openRouter; validatorProvider = .openRouter; label = "OpenRouter"
        default:
            return
        }
        let status = KeychainStore.saveWithStatus(savedKey, for: keychainSlot)
        guard status == errSecSuccess else {
            cancelPendingKeyVerification()
            keyStatusNote = "Could not save key: \(KeychainStore.describeError(status))"
            return
        }
        clearInput()
        if target != expected {
            appState.providerChoice = target
        }
        appState.refreshKeychainStatus()
        if target == .gemini { GeminiLive.shared.end() }
        dismissFocus()
        verifySavedKey(savedKey, provider: validatorProvider)
        if target != expected {
            keyStatusNote = "Detected \(label) key. Switched provider and checking it…"
        } else {
            keyStatusNote = "\(label) key saved. Checking it…"
        }
    }

    @ViewBuilder
    private var geminiKeyRow: some View {
        keyRow(
            label: "API key",
            placeholder: "Google AI Studio key",
            field: .geminiKey,
            isSaved: appState.hasGeminiKey,
            input: $geminiInput,
            onSave: {
                saveProviderKey(geminiInput, enteredFor: .gemini) { geminiInput = "" }
            },
            onClear: {
                cancelPendingKeyVerification()
                let removed = KeychainStore.delete(.gemini)
                keyStatusNote = removed ? "Gemini key removed." : "Could not remove Gemini key."
                appState.refreshKeychainStatus()
                GeminiLive.shared.end()
                dismissFocus()
            }
        )
        if !appState.hasGeminiKey, let url = URL(string: Gemini.keyPage) {
            Link("Get a Gemini key", destination: url).font(MindsurfPanel.note)
        }
    }

    @ViewBuilder
    private var geminiLiveCard: some View {
        card("Gemini Live") {
            MindsurfSegments("Gemini Live", selection: Binding(
                get: { appState.geminiLive ? (appState.geminiLiveActs ? 2 : 1) : 0 },
                set: { choice in
                    appState.geminiLiveActs = choice == 2
                    appState.geminiLive = choice != 0
                }), options: [(0, "Off"), (1, "Voice only"), (2, "Voice + actions")])
            if appState.geminiLive && appState.geminiLiveActs {
                Toggle("Share active window with Gemini", isOn: $appState.geminiLiveScreen)
                if appState.geminiLiveScreen {
                    Text(appState.enablePrivacyShield
                         ? "Google can receive screenshots when you ask and after actions. Sensitive content may still be visible."
                         : "Sharing paused. Turn on Privacy Shield to share window images.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if appState.geminiLive && !appState.hasGeminiKey && appState.providerChoice != .gemini { geminiKeyRow }
            VStack(alignment: .leading, spacing: 4) {
                if !appState.geminiLive {
                    Text("Your selected model handles questions. Gemini Live receives no audio.")
                } else if appState.geminiLiveActs {
                    Text("Google receives spoken requests and visible control names. Trying actions here first can slow down harder tasks.")
                } else {
                    Text("Recommended for spoken answers. Google receives audio for general questions. Your usual model handles the screen.")
                }
                Text("Your speech recognition setting stays the same.")
                    .foregroundStyle(MindsurfTheme.textSecondary)
                if appState.geminiLive { GeminiLiveStatus(hasKey: appState.hasGeminiKey) }
            }
            .font(MindsurfPanel.note)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var openRouterSettings: some View {
        VStack(alignment: .leading, spacing: 9) {
            keyRow(
                label: "API key",
                placeholder: "sk-or-v1-…",
                field: .openRouterKey,
                isSaved: appState.hasOpenRouterKey,
                input: $openRouterInput,
                onSave: {
                    saveProviderKey(openRouterInput, enteredFor: .openRouter) { openRouterInput = "" }
                },
                onClear: {
                    cancelPendingKeyVerification()
                    let removed = KeychainStore.delete(.openRouter)
                    keyStatusNote = removed ? "OpenRouter key removed." : "Could not remove OpenRouter key."
                    appState.refreshKeychainStatus()
                    dismissFocus()
                }
            )
            if !appState.hasOpenRouterKey, let url = URL(string: "https://openrouter.ai/settings/keys") {
                Link("Get an OpenRouter key", destination: url).font(MindsurfPanel.note)
            }
            Divider()
            OpenRouterModelPicker(selection: $appState.openRouterModelID)
        }
    }

    private func keyRow(
        label: String,
        placeholder: String,
        field: FocusField,
        isSaved: Bool,
        input: Binding<String>,
        onSave: @escaping () -> Void,
        onClear: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(MindsurfPanel.body)
                .frame(width: MindsurfPanel.labelWidth, alignment: .leading)

            if isSaved && input.wrappedValue.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(MindsurfTheme.success)
                    Text("Saved in Keychain")
                        .font(MindsurfPanel.body)
                        .foregroundStyle(MindsurfTheme.textSecondary)
                }
                Spacer()
                Button("Remove", role: .destructive, action: onClear)
                    .controlSize(.small)
            } else {
                SecureField(placeholder, text: input)
                    .mindsurfField()
                    .autocorrectionDisabled()
                    .focused($focusedField, equals: field)
                    .onSubmit(onSave)
                Button("Save", action: onSave)
                    .controlSize(.small)
                    .disabled(input.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    // MARK: - Listening & Privacy

    /// Everything most people need. The rest is under ⋯ → Advanced settings.
    @ViewBuilder
    private var essentialSettings: some View {
        card("Talking") {
            HStack {
                Text("Push-to-talk key")
                Spacer()
                PushToTalkKeyMenu(trigger: $appState.pushToTalkTrigger)
            }
            if appState.pushToTalkTrigger != .off {
                MindsurfSegments("When I hold the key", selection: $appState.pushToTalkMode, options: [(PushToTalkMode.command, "Give a command"), (PushToTalkMode.smartDictation, "Dictate text")])
            }
            advMicrophoneSection
                .onAppear { if queriesSystem { inputDevices = AudioInputDevices.availableInputs() } }
            if appState.isLiveMode || appState.isHoldingToTalk || appState.isSpeakerEnrollingPhrase {
                PopoverLiveMicRow()
            }
            if appState.isParakeetDownloading
                || (!appState.isParakeetInstalled && [.earlybird, .parakeet].contains(appState.sttMode)) {
                Divider()
                voicePackSummaryRow
            }
            Divider()
            voiceReplyRows
        }

        card("Safety") {
        Toggle(isOn: $appState.requireVoiceConfirmation) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Confirm Before Risky Actions")
                Text("Asks you to click Confirm (or say \"confirm\") before deleting, sending, or running commands. Requests that follow web or message content always ask.")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
        }

            Toggle(isOn: $appState.enablePrivacyShield) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Privacy Shield")
                        .font(MindsurfPanel.body)
                    let redNote = appState.lastRedactionCount > 0 ? " · Redacted \(appState.lastRedactionCount) item(s) last shot" : ""
                    Text("Hides blocked apps & masks keys, cards & passwords locally\(redNote)")
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.textSecondary)
                }
            }
        }

        card("App") {
        Toggle(isOn: Binding(
            get: { launchAtLogin },
            set: { enabled in
                do {
                    if enabled {
                        try SMAppService.mainApp.register()
                    } else {
                        try SMAppService.mainApp.unregister()
                    }
                    launchAtLogin = (SMAppService.mainApp.status == .enabled)
                    launchAtLoginNote = ""
                } catch {
                    launchAtLogin = (SMAppService.mainApp.status == .enabled)
                    launchAtLoginNote = "Requires running Mindsurf.app (approve in System Settings -> Login Items)"
                }
            }
        )) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Launch at Login")
                Text(launchAtLoginNote.isEmpty ? "Start Mindsurf automatically when you sign in to macOS" : launchAtLoginNote)
                    .font(MindsurfPanel.note)
                    .foregroundStyle(launchAtLoginNote.isEmpty ? MindsurfTheme.textSecondary : MindsurfTheme.warning)
            }
        }

        Toggle(isOn: $appState.showInDock) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Show in Dock")
                Text("Keeps Mindsurf in the Dock and app switcher too. The menu bar icon stays.")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
        }
        }
    }

    /// One line about speech recognition, shown while the voice pack is missing or downloading.
    @ViewBuilder
    private var voicePackSummaryRow: some View {
        let isLocalHybrid = (appState.sttMode == .earlybird || appState.sttMode == .parakeet)
        if appState.isParakeetDownloading {
            VStack(alignment: .leading, spacing: 3) {
                if let fraction = appState.parakeetDownloadFraction {
                    ProgressView(value: fraction)
                        .controlSize(.small)
                        .accessibilityLabel("Voice pack download")
                } else {
                    ProgressView().controlSize(.mini)
                }
                Text(appState.parakeetStatusNote.isEmpty ? "Downloading the voice pack…" : appState.parakeetStatusNote)
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
                    .lineLimit(2)
                Text("Mindsurf already works with the lighter built-in engine and switches over when this finishes.")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            HStack(spacing: 6) {
                Image(systemName: (isLocalHybrid && !appState.isParakeetInstalled) ? "sparkles" : "checkmark.circle.fill")
                    .font(MindsurfPanel.note)
                    .foregroundStyle((isLocalHybrid && !appState.isParakeetInstalled) ? accent : MindsurfTheme.success)
                    .accessibilityHidden(true)
                Text(voicePackSummaryText)
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if isLocalHybrid && !appState.isParakeetInstalled {
                    Button("Download") {
                        ParakeetLocalSTT.shared.downloadModel()
                    }
                    .controlSize(.mini)
                    .help("Download the high-accuracy voice pack (~630 MB, one time)")
                }
            }
            if !appState.parakeetStatusNote.isEmpty && !appState.isParakeetInstalled {
                Text(appState.parakeetStatusNote)
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var voicePackSummaryText: String {
        switch appState.sttMode {
        case .earlybird, .parakeet:
            return appState.isParakeetInstalled
                ? "Speech is recognized on this Mac (\(appState.parakeetModelChoice.shortName) voice pack installed)."
                : "Speech is recognized on this Mac with the lighter built-in engine. Add the 630 MB voice pack for better accuracy."
        case .appleLocal:
            return "Speech is recognized on this Mac with Apple Speech."
        case .openAI:
            return "Commands are transcribed by OpenAI (short clips only)."
        case .groq:
            return "Commands are transcribed by Groq (short clips only)."
        }
    }

    /// Voices that can speak with their own engine in this build, plus the current choice.
    private var selectableVoiceChoices: [DarianVoiceChoice] {
        var list: [DarianVoiceChoice] = [.off, .system]
        for choice in [DarianVoiceChoice.pico, .nano, .clear] where DarianTTSPlayer.helperURL(for: choice) != nil {
            list.append(choice)
        }
        if !list.contains(appState.voiceReplyChoice) {
            list.append(appState.voiceReplyChoice)
        }
        return list
    }

    @ViewBuilder
    private var voiceReplyRows: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("Read aloud")
                    .font(MindsurfPanel.body)
                    .frame(width: MindsurfPanel.labelWidth, alignment: .leading)
                MindsurfSegments("Voice Reply", selection: $appState.voiceReplyChoice, options: selectableVoiceChoices.map { ($0, $0.displayName) })
                .accessibilityLabel("Voice reply")
                if appState.voiceReplyChoice != .off {
                    Button {
                        DarianTTSPlayer.shared.speak(
                            "Ready whenever you need me.",
                            voice: appState.voiceReplyChoice
                        )
                    } label: {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(MindsurfPanel.note)
                    }
                    .controlSize(.small)
                    .help("Preview the \(appState.voiceReplyChoice.displayName) voice")
                    .accessibilityLabel("Preview voice")
                }
            }
            if appState.voiceReplyChoice == .system {
                Text("Uses the macOS system voice. Add an Enhanced or Premium voice in System Settings, Accessibility, Spoken Content for a more natural sound.")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if appState.voiceReplyChoice != .off && DarianTTSPlayer.helperURL(for: appState.voiceReplyChoice) == nil {
                Text("The \(appState.voiceReplyChoice.displayName) voice is not bundled in this build, so Mindsurf speaks with the macOS system voice.")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Speech engine pickers (moved off the main view: most people never need to change them).
    @ViewBuilder
    private var advVoiceEngineSection: some View {
        // Selectable voice transcription engine (persisted across launches)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Voice Engine")
                    .font(MindsurfPanel.body)
                    .frame(width: MindsurfPanel.labelWidth, alignment: .leading)
                Picker("Voice Engine", selection: $appState.sttMode) {
                    Text(appState.isParakeetInstalled ? "Earlybird + Parakeet ($0)" : "Earlybird (Fast, $0)")
                        .tag(STTProviderMode.earlybird)
                    Text("\(appState.parakeetModelChoice.shortName) ($0, Best Offline)")
                        .tag(STTProviderMode.parakeet)
                    Text("Apple Speech ($0, Built-in)")
                        .tag(STTProviderMode.appleLocal)
                    Text("OpenAI Cloud (Accurate)")
                        .tag(STTProviderMode.openAI)
                    Text("Groq Whisper Turbo (Fast Cloud)")
                        .tag(STTProviderMode.groq)
                }
                .labelsHidden()
            }

            if appState.sttMode == .earlybird || appState.sttMode == .parakeet {
                let parakeetName = appState.parakeetModelChoice.shortName
                HStack(spacing: 8) {
                    Text("Parakeet")
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.textSecondary)
                        .frame(width: MindsurfPanel.labelWidth, alignment: .leading)
                    MindsurfSegments("Parakeet Model", selection: $appState.parakeetModelChoice, options: ParakeetModelChoice.allCases.map { ($0, $0.displayName) })
                }
                .help("English (v2) is strictly English-only; Multilingual (Ultra) supports 25 languages")

                if appState.isParakeetDownloading {
                    VStack(alignment: .leading, spacing: 3) {
                        if let fraction = appState.parakeetDownloadFraction {
                            ProgressView(value: fraction)
                                .controlSize(.small)
                                .accessibilityLabel("Voice pack download")
                        } else {
                            ProgressView().controlSize(.mini)
                        }
                        Text(appState.parakeetStatusNote.isEmpty
                             ? "Installing \(parakeetName) (~630 MB)…"
                             : appState.parakeetStatusNote)
                            .font(MindsurfPanel.note)
                            .foregroundStyle(MindsurfTheme.textSecondary)
                            .lineLimit(2)
                    }
                } else if appState.isParakeetInstalled {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(MindsurfPanel.note)
                            .foregroundStyle(MindsurfTheme.success)
                        Text("\(parakeetName) ready · refines every command on this Mac ($0). Stays loaded for 5 minutes after the session sleeps.")
                            .font(MindsurfPanel.note)
                            .foregroundStyle(MindsurfTheme.textSecondary)
                        Spacer()
                        Button("Remove", role: .destructive) {
                            ParakeetLocalSTT.shared.removeDownloadedModel()
                        }
                        .controlSize(.mini)
                    }
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(MindsurfPanel.note)
                            .foregroundStyle(accent)
                        Text("Recommended: add \(parakeetName) (~630 MB, $0) for ~2.5x better accuracy on casual speech")
                            .font(MindsurfPanel.note)
                            .foregroundStyle(MindsurfTheme.textSecondary)
                        Spacer()
                        Button("Download") {
                            ParakeetLocalSTT.shared.downloadModel()
                        }
                        .controlSize(.mini)
                    }
                    if !appState.parakeetStatusNote.isEmpty {
                        Text(appState.parakeetStatusNote)
                            .font(MindsurfPanel.note)
                            .foregroundStyle(MindsurfTheme.warning)
                    }
                }
                if !appState.isEarlybirdAvailable {
                    Text("Using Apple Speech because Earlybird is unavailable")
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.warning)
                }
            } else if appState.sttMode == .openAI {
                if !appState.hasOpenAIKey {
                    Text("Add an OpenAI API key above (reuses the same key for gpt-4o-mini-transcribe).")
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.warning)
                } else {
                    Text("Uses gpt-4o-mini-transcribe (~$0.003/min). Only short command clips are sent.")
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.textSecondary)
                }
            } else if appState.sttMode == .groq {
                keyRow(
                    label: "Groq Key",
                    placeholder: "gsk_... (whisper-large-v3-turbo)",
                    field: .groqKey,
                    isSaved: appState.hasGroqKey,
                    input: $groqKeyInput,
                    onSave: {
                        let status = KeychainStore.saveWithStatus(groqKeyInput, for: .groq)
                        if status == errSecSuccess {
                            groqKeyInput = ""
                            appState.refreshKeychainStatus()
                            groqStatusNote = ""
                            dismissFocus()
                        } else {
                            groqStatusNote = "Could not save key: \(KeychainStore.describeError(status))"
                        }
                    },
                    onClear: {
                        KeychainStore.delete(.groq)
                        appState.refreshKeychainStatus()
                        groqStatusNote = ""
                        dismissFocus()
                    }
                )
                if !groqStatusNote.isEmpty {
                    Text(groqStatusNote)
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.warning)
                } else {
                    Text("Uses Groq whisper-large-v3-turbo (~150-300 ms, ~$0.04/hr). Only short command clips are sent.")
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.textSecondary)
                }
            } else {
                Text("Uses built-in on-device Apple Speech Recognition (requires Speech permission).")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
        }
    }

    // MARK: - Permissions & Quick Test

    // MARK: - Collapsible Advanced

    private var advancedDisclosure: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 0) {
                advGroup("Permissions", detail: needsPermissions ? "Some access is missing" : "All access granted",
                         icon: "lock.shield", isExpanded: $showPermissions) {
                    permissionsList
                    stalePermissionCard
                    HStack(spacing: 8) {
                        Button("Check permissions") {
                            refreshPermissions()
                            permissionCheckNote = needsPermissions
                                ? "Some permissions are still missing."
                                : "All permissions granted."
                        }
                        .controlSize(.small)
                        if !permissionCheckNote.isEmpty {
                            Text(permissionCheckNote)
                                .font(MindsurfPanel.note)
                                .foregroundStyle(needsPermissions ? MindsurfTheme.warning : MindsurfTheme.success)
                        }
                    }
                }
                Divider()
                advGroup("Voice & Live", detail: "Gemini Live, speech engine, chimes",
                         icon: "waveform", isExpanded: $showAdvVoice) { advCleanVoiceGroup }
                Divider()
                advGroup("Privacy & Window", detail: "Hidden apps, shortcuts, status pill",
                         icon: "cursorarrow.click", isExpanded: $showAdvAutomation) { advCleanPrivacyWindowGroup }
                Divider()
                advGroup("Diagnostics & Data", detail: "Report, memory, shortcuts, log",
                         icon: "macwindow", isExpanded: $showAdvSystem) { advCleanDiagnosticsGroup }
            }
            .mindsurfCard()

            VStack(alignment: .leading, spacing: 4) {
                PopoverMemorySubtitleView(isSessionAwake: appState.isLiveMode)
                if hasMonthlyUsageStats {
                    Text("Estimated cost · \(appState.monthlyUsageStats.formattedCost) in 30 days · \(appState.usageStats.formattedCost) this session")
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.textSecondary)
                        .help("\(appState.monthlyUsageStats.cacheHitPercent)% of input tokens came from cache")
                }
            }
            .padding(.horizontal, 2)
        }
        .animation(reduceMotion ? nil : MindsurfMotion.settle, value: [
            showPermissions, showAdvVoice, showAdvAutomation, showAdvSystem
        ])
    }

    @ViewBuilder
    private var advCleanVoiceGroup: some View {
        geminiLiveCard
        Divider()
        Toggle(isOn: $appState.useLocalAddresseeFilter) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Ignore side conversations")
                Text("Filter out words addressed to someone else before sending a request.")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        Toggle(isOn: $appState.requireWakeWordDuringMedia) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Pause Live during media")
                Text("Ignore speech from the speakers while media plays. Push to talk still works.")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        Toggle("Subtle Sound Chimes", isOn: $appState.enableChimes)
        HStack(spacing: 8) {
            Toggle(isOn: $appState.useSileroVAD) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Smart Speech Detection")
                    Text(sileroVADSubtitle)
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.textSecondary)
                }
            }
            if appState.useSileroVAD && !appState.isSileroVADInstalled {
                if appState.isSileroVADDownloading {
                    ProgressView().controlSize(.mini)
                } else {
                    Button("Download (~2 MB)") {
                        SileroVADController.shared.downloadAndLoad()
                    }
                    .controlSize(.mini)
                }
            }
        }
        Divider()
        advVoiceEngineSection
    }

    @ViewBuilder
    private var advCleanPrivacyWindowGroup: some View {
        if appState.enablePrivacyShield {
            VStack(alignment: .leading, spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(appState.excludedAppNamesList(), id: \.self) { app in
                            HStack(spacing: 3) {
                                Text(app)
                                    .font(MindsurfPanel.note.weight(.medium))
                                Button {
                                    appState.removeExcludedApp(app)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(MindsurfTheme.textSecondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Stop hiding \(app)")
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                        }
                    }
                }
                HStack(spacing: 6) {
                    TextField("Hide another app (e.g. Banking, WhatsApp)", text: $newBlockedAppInput)
                        .mindsurfField()
                        .font(MindsurfPanel.note)
                        .focused($focusedField, equals: .newBlockedApp)
                        .onSubmit(addBlockedApp)
                    Button("Hide", action: addBlockedApp)
                        .controlSize(.small)
                        .disabled(newBlockedAppInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        Toggle(isOn: $appState.backgroundModeEnabled) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Background Mode")
                    .font(MindsurfPanel.body)
                Text("Prefer background AX/scripts & restore your mouse cursor after clicks")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
        }
        Toggle(isOn: $appState.stealthOnScreenShare) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Stealth on Screen Share")
                Text("Hide the status pill and drawings when you share your screen")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
        }
        Divider()
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("Command bar")
                    .frame(width: MindsurfPanel.labelWidth, alignment: .leading)
                Picker("Command bar shortcut", selection: $appState.notchBarHotkey) {
                    ForEach(NotchBarHotkey.allCases) { hk in
                        Text(hk.displayName).tag(hk)
                    }
                }
                .labelsHidden()
            }
            if let conflict = SystemHotkeyConflicts.warning(for: appState.notchBarHotkey) {
                Text(conflict)
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        AlwaysShowTypeBarToggleRow(hotkeyName: appState.notchBarHotkey.displayName)
        HStack(spacing: 8) {
            Text("Abort Key")
                .frame(width: MindsurfPanel.labelWidth, alignment: .leading)
            Picker("Abort Hotkey", selection: $appState.abortHotkey) {
                ForEach(AbortHotkey.allCases) { hk in
                    Text(hk.displayName).tag(hk)
                }
            }
            .labelsHidden()
        }
        HStack(spacing: 8) {
            Text("Status Pill")
                .frame(width: MindsurfPanel.labelWidth, alignment: .leading)
            MindsurfSegments("Status Pill Position", selection: $appState.statusPillPlacement, options: StatusPillPlacement.allCases.map { ($0, $0.displayName) })
                .accessibilityLabel("Status pill position")
        }
        .help("You can also drag the pill to the left, center or right of the top edge")
    }

    @ViewBuilder
    private var advCleanDiagnosticsGroup: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("Diagnostics")
                    .font(MindsurfPanel.body)
                Text(appState.lastTurnTimingSummary.isEmpty
                     ? "Stage timings, model versions, settings and recent log. No keys, and what was said is reduced to word counts."
                     : "Last command: \(appState.lastTurnTimingSummary)")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button(diagnosticsCopiedNote ? "Copied!" : "Copy Diagnostics") {
                DiagnosticsReport.copyToClipboard(from: appState)
                diagnosticsCopiedNote = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_800_000_000)
                    diagnosticsCopiedNote = false
                }
            }
            .controlSize(.small)
            .help("Copies a report you can paste into a GitHub issue")
        }
        Divider()
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("Personal Memory (memory.md)")
                    .font(MindsurfPanel.body)
                Text(memoryClearedNote ? "Memory cleared." : "Say “Remember that…” to save a preference")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
            Spacer()
            Button("Open") { JarvisMemoryStore.shared.openInDefaultEditor() }
                .controlSize(.small)
            Button("Clear", role: .destructive) {
                JarvisMemoryStore.shared.clear()
                memoryClearedNote = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    memoryClearedNote = false
                }
            }
            .controlSize(.small)
        }
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("Voice Shortcuts (shortcuts.md)")
                    .font(MindsurfPanel.body)
                Text(shortcutsClearedNote ? "Shortcuts cleared." : "Say \"when I say <phrase>, <action>\" · 0 I/O when empty")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
            Spacer()
            Button("Open") { JarvisShortcutStore.shared.openInDefaultEditor() }
                .controlSize(.small)
            Button("Clear", role: .destructive) {
                JarvisShortcutStore.shared.clear()
                shortcutsClearedNote = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    shortcutsClearedNote = false
                }
            }
            .controlSize(.small)
        }
        Divider()
        activity
    }

    private var activity: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Browser: \(SystemToolsEngine.defaultBrowserName()) · Msgs: \(appState.sessionTurnCount)")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
                Spacer()
                if hasMonthlyUsageStats {
                    Button("Reset 30d") { appState.resetMonthlyUsage() }
                        .controlSize(.mini)
                }
                if !appState.recentLog.isEmpty {
                    Button("Clear Log") { appState.clearLogs() }
                        .controlSize(.mini)
                        .help("Clear the activity log (in memory and on disk)")
                }
                if let onRerunSetup {
                    Button("Setup", action: onRerunSetup)
                        .controlSize(.mini)
                        .help("Re-run the first-run setup & voice pack window")
                }
                Button("Refresh") { refreshPermissions() }
                    .controlSize(.mini)
                    .help("Refresh macOS permissions and RAM usage")
            }
            .padding(.top, 2)

            if !appState.recentLog.isEmpty {
                Text(appState.recentLog.suffix(8).joined(separator: "\n"))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(MindsurfTheme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color.black.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(.top, 8)
    }

    private func advGroup<Content: View>(
        _ title: String, detail: String, icon: String,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let open = isExpanded.wrappedValue
        return VStack(alignment: .leading, spacing: 0) {
            Button { isExpanded.wrappedValue.toggle() } label: {
                HStack(spacing: 12) {
                    rowIcon(icon)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.system(size: 14, weight: .medium))
                        Text(detail).font(MindsurfPanel.note).foregroundStyle(MindsurfTheme.textSecondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(MindsurfTheme.textSecondary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            if open {
                VStack(alignment: .leading, spacing: 12) { content() }
                    .font(MindsurfPanel.body)
                    .padding(.bottom, MindsurfPanel.inset)
                    .transition(MindsurfMotion.unfold(reduced: reduceMotion))
            }
        }
        .clipped()
        .padding(.horizontal, MindsurfPanel.inset)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var advModelGroup: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("Exact Effort")
                    .frame(width: MindsurfPanel.labelWidth, alignment: .leading)
                MindsurfSegments("Exact Effort", selection: $appState.reasoningEffort, options: ReasoningEffortLevel.allCases.map { ($0, $0.shortLabel) })
                .accessibilityLabel("Exact effort level")
            }
            Text(effortNote)
                .font(MindsurfPanel.note)
                .foregroundStyle(MindsurfTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        Divider()
        advCustomEndpointSection
        Divider()
        advHelperKeysSection
        Divider()

        Toggle(isOn: $appState.autoEffortBump) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Auto-Boost Effort When Stuck")
                Text("Temporarily bumps reasoning to Medium if a step stalls")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
        }

        Toggle(isOn: $appState.useDeepEscalation) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Deep Model Escalation")
                Text("Escalate hard/stuck turns to Sonnet 5.5 / Sol (otherwise stays fast-only).")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
        }


        if appState.providerChoice == .openAI {
            Toggle(isOn: $appState.useOpenAIFastMode) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("OpenAI Fast Mode")
                    Text("Uses service_tier: fast on OpenAI (~2x token cost).")
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.textSecondary)
                }
            }

        }
    }

    @ViewBuilder
    private var advCustomEndpointSection: some View {
        // Optional Local / Custom Model Endpoint (Vercel AI Gateway / Ollama / LM Studio / MLX / vLLM / oMLX)
        Toggle("Use Local / Custom Endpoint", isOn: Binding(
            get: { appState.providerChoice == .custom },
            set: { enabled in
                cancelPendingKeyVerification()
                keyStatusNote = ""
                appState.providerChoice = enabled ? .custom : .anthropic
            }
        ))
        if appState.providerChoice == .custom {
            VStack(alignment: .leading, spacing: 8) {
                if let warning = customEndpointWarning {
                    Text(warning)
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.warning)
                }
                HStack(spacing: 5) {
                    presetChip("Ollama", url: "http://localhost:11434/v1", model: "qwen3.5:9b")
                    presetChip("LM Studio", url: "http://localhost:1234/v1", model: "local-model")
                    presetChip("MLX", url: "http://localhost:8080/v1", model: "mlx-community/Qwen3.5-4B-4bit")
                    presetChip("oMLX", url: "http://127.0.0.1:8000/v1", model: "")
                        .help("oMLX (github.com/jundot/omlx) · run `omlx serve`, then Detect Models. If you started it with --api-key, paste that key below.")
                    Spacer()
                    Button {
                        detectEndpointModels()
                    } label: {
                        if isDetectingModels {
                            ProgressView().controlSize(.mini)
                        } else {
                            // Named for what it will do: with no server set it looks for Ollama.
                            Text(CustomOpenAIClient.modelDetectionTarget(configuredBaseURL: appState.customBaseURL).isFallback
                                 ? "Detect Ollama" : "Detect Models")
                                .font(MindsurfPanel.note.weight(.medium))
                        }
                    }
                    .help("Lists the models served at the Base URL above. With no URL, or the default OpenRouter URL, it looks for Ollama on localhost:11434 instead. Your saved key only goes to the Base URL you set.")
                    .controlSize(.mini)
                    .disabled(isDetectingModels)
                }
                HStack(spacing: 5) {
                    presetChip("vLLM", url: "http://localhost:8000/v1", model: "Qwen/Qwen3.8-27B")
                        .help("Local or SSH-tunneled vLLM / SGLang server (e.g. Qwen/Qwen3.8-27B or Hcompany/Holo3.1-35B-A3B)")
                    presetChip(
                        "Vercel DeepSeek 1k/s",
                        url: "https://ai-gateway.vercel.sh/v1",
                        model: "deepseek/deepseek-v4.1-flash-1017-ultrafast"
                    )
                    .help("Vercel AI Gateway · deepseek-v4.1-flash-1017-ultrafast (~1,000 tok/s, requires Vercel AI Gateway API key)")
                    Spacer()
                }
                if !detectedModels.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(detectedModels, id: \.self) { model in
                                Button(model) {
                                    if !detectedModelsBaseURL.isEmpty {
                                        appState.customBaseURL = detectedModelsBaseURL
                                    }
                                    appState.customModelID = model
                                    endpointStatusNote = "Selected model: \(model)"
                                }
                                .help("Mindsurf sends screenshots, so pick a vision model (for example Qwen-VL, GLM-4V or Pixtral).")
                                .font(MindsurfPanel.note.weight(.medium))
                                .buttonStyle(MindsurfButton())
                                .controlSize(.mini)
                            }
                        }
                    }
                } else if !endpointStatusNote.isEmpty {
                    Text(endpointStatusNote)
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.textSecondary)
                }
                HStack(spacing: 8) {
                    Text("Base URL")
                        .frame(width: MindsurfPanel.labelWidth, alignment: .leading)
                    TextField("http://localhost:11434/v1", text: $appState.customBaseURL)
                        .mindsurfField()
                        .focused($focusedField, equals: .customBaseURL)
                }
                HStack(spacing: 8) {
                    Text("Model ID")
                        .frame(width: MindsurfPanel.labelWidth, alignment: .leading)
                    TextField("qwen3.5:9b", text: $appState.customModelID)
                        .mindsurfField()
                        .focused($focusedField, equals: .customModelID)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Coords")
                            .frame(width: MindsurfPanel.labelWidth, alignment: .leading)
                        MindsurfSegments("Coords", selection: $appState.customCoordinateSpace, options: ModelCoordinateSpace.allCases.map { ($0, $0.shortLabel) })
                    }
                    .help("Click coordinate scale for custom models. Auto picks 0-1000 for Gemini, Qwen3+, Holo, and GUI-Owl; 0-1 for Moondream; exact pixels otherwise.")
                    if appState.customCoordinateSpace == .auto {
                        let resolved = appState.customCoordinateSpace.resolved(
                            modelID: appState.customModelID,
                            baseURL: appState.customBaseURL
                        )
                        Text("Auto currently using: \(resolved.shortLabel)")
                            .font(MindsurfPanel.note)
                            .foregroundStyle(MindsurfTheme.textSecondary)
                    }
                }
                keyRow(
                    label: "API Key",
                    placeholder: "Required for cloud; optional for localhost",
                    field: .customKey,
                    isSaved: appState.hasCustomKey,
                    input: $customKeyInput,
                    onSave: {
                        let savedKey = customKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        let status = KeychainStore.saveWithStatus(savedKey, for: .custom)
                        if status == errSecSuccess {
                            customKeyInput = ""
                            appState.refreshKeychainStatus()
                            keyStatusNote = "Custom key saved."
                            dismissFocus()
                            if !savedKey.isEmpty,
                               !appState.customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                verifySavedKey(savedKey, provider: .custom(baseURL: appState.customBaseURL))
                            } else {
                                cancelPendingKeyVerification()
                            }
                        } else {
                            cancelPendingKeyVerification()
                            keyStatusNote = "Could not save key: \(KeychainStore.describeError(status))"
                        }
                    },
                    onClear: {
                        cancelPendingKeyVerification()
                        KeychainStore.delete(.custom)
                        appState.refreshKeychainStatus()
                        keyStatusNote = "Custom key removed."
                        dismissFocus()
                    }
                )
                if appState.hasCustomKey, customEndpointIsLocalHTTP {
                    Text("The saved key is sent to this local server. Remove it if the server does not need one.")
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var advHelperKeysSection: some View {
        // Optional Speed & Accuracy Helpers
        VStack(alignment: .leading, spacing: 8) {
            Text("Optional Speed & Accuracy Helpers")
                .font(MindsurfPanel.note.weight(.semibold))
                .foregroundStyle(MindsurfTheme.textSecondary)

            VStack(alignment: .leading, spacing: 4) {
                keyRow(
                    label: "Gemini Dec 2",
                    placeholder: "Optional Google AI Studio key",
                    field: .geminiDecisionKey,
                    isSaved: appState.hasGeminiDecisionKey,
                    input: $geminiDecisionKeyInput,
                    onSave: {
                        cancelPendingKeyVerification()
                        let status = KeychainStore.saveWithStatus(geminiDecisionKeyInput, for: .geminiDecision)
                        if status == errSecSuccess {
                            geminiDecisionKeyInput = ""
                            appState.refreshKeychainStatus()
                            keyStatusNote = "Gemini Decision 2 key saved."
                            dismissFocus()
                        } else {
                            keyStatusNote = "Could not save key: \(KeychainStore.describeError(status))"
                        }
                    },
                    onClear: {
                        cancelPendingKeyVerification()
                        KeychainStore.delete(.geminiDecision)
                        appState.refreshKeychainStatus()
                        keyStatusNote = "Gemini Decision 2 key removed."
                        dismissFocus()
                    }
                )
                let geminiNote = appState.hasGeminiDecisionKey
                    ? "Active · ~140 ms side-talk filter, faster button picking & injection guard" + (appState.geminiDecisionCallsCount > 0 ? " (\(appState.geminiDecisionCallsCount) calls)" : "")
                    : "Optional · filters background chatter, picks buttons faster & checks for prompt injection"
                Text(geminiNote)
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                keyRow(
                    label: "Jev Turbo",
                    placeholder: "Optional TypeSafe Jev key",
                    field: .jevKey,
                    isSaved: appState.hasJevKey,
                    input: $jevKeyInput,
                    onSave: {
                        cancelPendingKeyVerification()
                        let status = KeychainStore.saveWithStatus(jevKeyInput, for: .jev)
                        if status == errSecSuccess {
                            jevKeyInput = ""
                            appState.refreshKeychainStatus()
                            keyStatusNote = "Jev Turbo key saved."
                            dismissFocus()
                        } else {
                            keyStatusNote = "Could not save key: \(KeychainStore.describeError(status))"
                        }
                    },
                    onClear: {
                        cancelPendingKeyVerification()
                        KeychainStore.delete(.jev)
                        appState.refreshKeychainStatus()
                        keyStatusNote = "Jev Turbo key removed."
                        dismissFocus()
                    }
                )
                let jevNote = appState.hasJevKey
                    ? "Active · ~90 ms icon finder, side-talk filter & injection guard" + (appState.jevCallsCount > 0 ? " (\(appState.jevCallsCount) calls)" : "")
                    : "Optional · finds unlabeled icons faster, filters side-talk & checks for prompt injection"
                Text(jevNote)
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
        }
    }

    @ViewBuilder
    private var advVoiceGroup: some View {
        advVoiceEngineSection

            Toggle(isOn: $appState.preferBuiltInMicWithBluetooth) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Use Built-in Mic with Bluetooth Headphones")
                    Text("Keeps AirPods in high-quality playback instead of call mode while Mindsurf listens. Leave off if you use Mindsurf away from the Mac or with the lid closed.")
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

        Divider()

        Toggle("Subtle Sound Chimes", isOn: $appState.enableChimes)

        Toggle(isOn: $appState.enableTTSBargeIn) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Interrupt spoken replies during Live")
                Text(bargeInSubtitle)
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(appState.voiceReplyChoice == .off)

        Toggle(isOn: $appState.useLocalAddresseeFilter) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Ignore side conversations")
                Text("Filter out words addressed to someone else before sending a request.")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        Toggle(isOn: $appState.requireWakeWordDuringMedia) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Pause Live during media")
                Text("Ignore speech from the speakers while media plays. Push to talk still works.")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        Divider()

        HStack(spacing: 8) {
            Toggle(isOn: $appState.useSileroVAD) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Smart Speech Detection (Recommended)")
                    Text(sileroVADSubtitle)
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.textSecondary)
                }
            }
            if appState.useSileroVAD && !appState.isSileroVADInstalled {
                if appState.isSileroVADDownloading {
                    ProgressView().controlSize(.mini)
                } else {
                    Button("Download (~2 MB)") {
                        SileroVADController.shared.downloadAndLoad()
                    }
                    .controlSize(.mini)
                }
            }
        }

        HStack(spacing: 8) {
            Toggle(isOn: $appState.useSmartTurn) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Smart Turn Detection")
                    Text(smartTurnSubtitle)
                        .font(MindsurfPanel.note)
                        .foregroundStyle(appState.smartTurnStatusNote.hasPrefix("Download failed") ? MindsurfTheme.warning : MindsurfTheme.textSecondary)
                }
            }
            if !appState.isSmartTurnInstalled {
                if appState.isSmartTurnDownloading {
                    ProgressView().controlSize(.mini)
                } else {
                    Button("Download (~16 MB)") {
                        SmartTurnController.shared.downloadAndLoad()
                    }
                    .controlSize(.mini)
                }
            }
        }

        speakerVerifierRow
        speechEnhancerRow

        Divider()

        // C9: Opt-In On-Device System Audio Ear (default OFF, RAM-only, strictly on-demand!)
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $appState.enableSystemAudioEar) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Remember Recent Mac Audio")
                    Text("Optional · private RAM-only buffer (cleared on sleep; only transcribed when asked)")
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.textSecondary)
                }
            }
            if appState.enableSystemAudioEar {
                HStack(spacing: 8) {
                    Text("Buffer")
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.textSecondary)
                        .frame(width: 52, alignment: .leading)
                    MindsurfSegments("Buffer Duration", selection: $appState.systemAudioBufferSeconds, options: [(30, "30s"), (60, "60s"), (90, "90s"), (120, "120s"), (180, "180s")])
                }
            }
        }
    }

    /// Spoken interruption is limited to a stop command during Live.
    private var bargeInSubtitle: String {
        if appState.voiceReplyChoice == .off {
            return "Turn on a voice reply first."
        }
        if DarianTTSPlayer.resolvedEngine(for: appState.voiceReplyChoice) == .systemVoice {
            return "Not available with the system voice, which mutes the mic while it speaks."
        }
        return "Say “stop” during Live to interrupt a spoken reply. Echo cancellation keeps the mic available."
    }

    @ViewBuilder
    private var advMicrophoneSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Microphone")
                    .frame(width: MindsurfPanel.labelWidth, alignment: .leading)
                Picker("Microphone", selection: $appState.preferredInputDeviceUID) {
                    Text("System Default").tag("")
                    ForEach(inputDevices) { device in
                        Text(device.name).tag(device.uid)
                    }
                    // A saved device that is unplugged stays selectable so the choice is not lost.
                    if !appState.preferredInputDeviceUID.isEmpty,
                       !inputDevices.contains(where: { $0.uid == appState.preferredInputDeviceUID }) {
                        Text("Saved device (not connected)").tag(appState.preferredInputDeviceUID)
                    }
                }
                .labelsHidden()
                .accessibilityLabel("Microphone")
                Button {
                    inputDevices = AudioInputDevices.availableInputs()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(MindsurfPanel.note)
                }
                .controlSize(.small)
                .help("Refresh the list of microphones")
                .accessibilityLabel("Refresh microphones")
            }
        }
    }

    @ViewBuilder
    private var advAutomationGroup: some View {
            if appState.enablePrivacyShield {
                VStack(alignment: .leading, spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(appState.excludedAppNamesList(), id: \.self) { app in
                                HStack(spacing: 3) {
                                    Text(app)
                                        .font(MindsurfPanel.note.weight(.medium))
                                    Button {
                                        appState.removeExcludedApp(app)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 8, weight: .bold))
                                            .foregroundStyle(MindsurfTheme.textSecondary)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Stop hiding \(app)")
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.primary.opacity(0.07), in: Capsule())
                            }
                        }
                    }

                    HStack(spacing: 6) {
                        TextField("Hide another app (e.g. Banking, WhatsApp)", text: $newBlockedAppInput)
                            .mindsurfField()
                            .font(MindsurfPanel.note)
                            .focused($focusedField, equals: .newBlockedApp)
                            .onSubmit(addBlockedApp)
                        Button("Hide", action: addBlockedApp)
                            .controlSize(.small)
                            .disabled(newBlockedAppInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }

        Toggle(isOn: $appState.backgroundModeEnabled) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Background Mode")
                    .font(MindsurfPanel.body)
                Text("Prefer background AX/scripts & restore your mouse cursor after clicks")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
        }

        Toggle(isOn: $appState.preferActiveWindowCrop) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Crop Screenshots to Active Window")
                Text("Faster & ~40% cheaper vision tokens (off = full display context)")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
        }

        Stepper(
            "Keep last \(appState.screenshotHistoryTurns) screenshot\(appState.screenshotHistoryTurns == 1 ? "" : "s") in context",
            value: $appState.screenshotHistoryTurns,
            in: 1...10
        )

        Toggle(isOn: $appState.enableShellAndAppleScript) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Instant App & Tab Shortcuts")
                Text("Switches and reuses browser tabs fast")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
        }

        HStack(alignment: .center, spacing: 8) {
            Toggle(isOn: $appState.enableBrowserCDP) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Background Browser Control (CDP)")
                    Text("Optional · reads pages and opens links through the debug port of Brave, Chrome or Arc. Clicks and typing still use the front window")
                        .font(MindsurfPanel.note)
                        .foregroundStyle(MindsurfTheme.textSecondary)
                }
            }
            if appState.enableBrowserCDP {
                TextField("9222", value: $appState.cdpPort, format: .number)
                    .mindsurfField()
                    .frame(width: 60)
                    .focused($focusedField, equals: .cdpPort)
                    .help("Local debugging port (default 9222)")
            }
        }

        AgentCoreSettingsRows(appState: appState)

        // C17a: Stealth on Screen Share
        Toggle(isOn: $appState.stealthOnScreenShare) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Stealth on Screen Share")
                Text("Hide the status pill and drawings when you share your screen")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
        }
    }

    @ViewBuilder
    private var advSystemGroup: some View {
        // C17b: Configurable Hotkeys
        HStack(spacing: 8) {
            Text("Command bar")
                .frame(width: MindsurfPanel.labelWidth, alignment: .leading)
            Picker("Command bar shortcut", selection: $appState.notchBarHotkey) {
                ForEach(NotchBarHotkey.allCases) { hk in
                    Text(hk.displayName).tag(hk)
                }
            }
            .labelsHidden()
        }
        AlwaysShowTypeBarToggleRow(hotkeyName: appState.notchBarHotkey.displayName)
        HStack(spacing: 8) {
            Text("Abort Key")
                .frame(width: MindsurfPanel.labelWidth, alignment: .leading)
            Picker("Abort Hotkey", selection: $appState.abortHotkey) {
                ForEach(AbortHotkey.allCases) { hk in
                    Text(hk.displayName).tag(hk)
                }
            }
            .labelsHidden()
        }
        HStack(spacing: 8) {
            Text("Status Pill")
                .frame(width: MindsurfPanel.labelWidth, alignment: .leading)
            MindsurfSegments("Status Pill Position", selection: $appState.statusPillPlacement, options: StatusPillPlacement.allCases.map { ($0, $0.displayName) })
            .accessibilityLabel("Status pill position")
        }
        .help("You can also drag the pill to the left, center or right of the top edge")

        Divider()

        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("Diagnostics")
                    .font(MindsurfPanel.body)
                Text(appState.lastTurnTimingSummary.isEmpty
                     ? "Stage timings, model versions, settings and recent log. No keys, and what was said is reduced to word counts."
                     : "Last command: \(appState.lastTurnTimingSummary)")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button(diagnosticsCopiedNote ? "Copied!" : "Copy Diagnostics") {
                DiagnosticsReport.copyToClipboard(from: appState)
                diagnosticsCopiedNote = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_800_000_000)
                    diagnosticsCopiedNote = false
                }
            }
            .controlSize(.small)
            .help("Copies a report you can paste into a GitHub issue")
        }

        Divider()

        // C17c: Opt-In Local Personal Memory (`memory.md`)
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("Personal Memory (memory.md)")
                    .font(MindsurfPanel.body)
                Text(memoryClearedNote ? "Memory cleared." : "Say “Remember that…” to save a preference")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
            Spacer()
            Button("Open") {
                JarvisMemoryStore.shared.openInDefaultEditor()
            }
            .controlSize(.small)
            Button("Clear", role: .destructive) {
                JarvisMemoryStore.shared.clear()
                memoryClearedNote = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    memoryClearedNote = false
                }
            }
            .controlSize(.small)
        }

        // Opt-In Local Voice Shortcuts (`shortcuts.md`)
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("Voice Shortcuts (shortcuts.md)")
                    .font(MindsurfPanel.body)
                Text(shortcutsClearedNote ? "Shortcuts cleared." : "Say \"when I say <phrase>, <action>\" · 0 I/O when empty")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
            Spacer()
            Button("Open") {
                JarvisShortcutStore.shared.openInDefaultEditor()
            }
            .controlSize(.small)
            Button("Clear", role: .destructive) {
                JarvisShortcutStore.shared.clear()
                shortcutsClearedNote = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    shortcutsClearedNote = false
                }
            }
            .controlSize(.small)
        }

        Divider()

        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("MCP Server (`Mindsurf --mcp`)")
                    .font(MindsurfPanel.body)
                Text("Drive Mindsurf safely from Claude Code, Cursor, or Codex")
                    .font(MindsurfPanel.note)
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
            Spacer()
            Button(mcpCopiedNote ? "Copied!" : "Copy Config") {
                _ = SystemToolsEngine.shared.setClipboard(JarvisMCPServer.mcpConfigSnippet())
                mcpCopiedNote = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_800_000_000)
                    mcpCopiedNote = false
                }
            }
            .controlSize(.small)
        }
    }

    // MARK: - Helpers

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(title).padding(.leading, 2)
            VStack(alignment: .leading, spacing: 12) { content() }
                .padding(MindsurfPanel.inset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .mindsurfCard()
        }
    }

    private var sileroVADSubtitle: String {
        if !appState.useSileroVAD {
            return "Off · using basic local volume detection"
        }
        if appState.isSileroVADLoaded {
            return "Silero VAD active · ignores keyboard clicks & background noise"
        }
        if appState.isSileroVADInstalled {
            return "Silero VAD installed · activates automatically when listening"
        }
        return "Silero VAD not downloaded yet · using basic fallback"
    }

    private var smartTurnSubtitle: String {
        if !appState.smartTurnStatusNote.isEmpty {
            return appState.smartTurnStatusNote
        }
        if !appState.useSmartTurn {
            return "Off · optional ~16 MB model that hears when you finished a thought"
        }
        if appState.isSmartTurnLoaded {
            return "Smart Turn v3.2 active · waits longer mid-thought, replies faster when done"
        }
        if appState.isSmartTurnInstalled {
            return "Smart Turn v3.2 installed · activates automatically when listening"
        }
        return "Not downloaded yet · click Download (~16 MB) to enable (using timers for now)"
    }

    private var speakerVerifierRow: some View {
        let speakerSupported = SpeakerVerifierController.isSupportedOnThisOS
        return HStack(spacing: 8) {
            Toggle(isOn: $appState.useSpeakerVerification) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Voice ID (Speaker Verification)")
                    Text(speakerVerifierSubtitle)
                        .font(MindsurfPanel.note)
                        .foregroundStyle(speakerStatusIsWarning ? MindsurfTheme.warning : MindsurfTheme.textSecondary)
                }
            }
            .disabled(!speakerSupported)
            if speakerSupported {
                speakerVerifierActionControl
            }
        }
    }

    @ViewBuilder
    private var speakerVerifierActionControl: some View {
        if !appState.isSpeakerModelInstalled {
            if appState.isSpeakerDownloading {
                ProgressView().controlSize(.mini)
            } else {
                Button("Download (~8 MB)") {
                    downloadSpeakerModel()
                }
                .controlSize(.mini)
            }
        } else if !appState.isSpeakerEnrolled {
            if appState.isSpeakerEnrollingPhrase {
                ProgressView().controlSize(.mini)
            } else {
                Button("Record phrase (\(appState.speakerEnrollProgress)/\(SpeakerVerifierController.requiredEnrollmentPhrases))") {
                    recordSpeakerEnrollmentPhrase()
                }
                .controlSize(.mini)
            }
        } else {
            Button("Clear", role: .destructive) {
                SpeakerVerifierController.shared.clearProfile()
                appState.isSpeakerEnrolled = false
                appState.speakerEnrollProgress = 0
                appState.speakerStatusNote = ""
            }
            .controlSize(.mini)
        }
    }

    private func downloadSpeakerModel() {
        Task { @MainActor in
            appState.isSpeakerDownloading = true
            let ok = await SpeakerVerifierController.shared.downloadModelIfNeeded { msg in
                appState.speakerStatusNote = msg
            }
            let verifier = SpeakerVerifierController.shared
            appState.isSpeakerDownloading = verifier.isDownloading
            appState.isSpeakerModelInstalled = verifier.isModelInstalled
            appState.isSpeakerEnrolled = verifier.isEnrolled
            if ok && verifier.statusNote.isEmpty {
                appState.speakerStatusNote = ""
            }
        }
    }

    private func recordSpeakerEnrollmentPhrase() {
        Task { @MainActor in
            guard appState.permissions.microphone else {
                appState.speakerStatusNote = "Allow microphone access to record a sample."
                return
            }
            guard !appState.isLiveMode, !appState.isHoldingToTalk else {
                appState.speakerStatusNote = "End Live or release your shortcut before recording a sample."
                return
            }
            let previousCount = appState.speakerEnrollProgress
            appState.isSpeakerEnrollingPhrase = true
            appState.speakerStatusNote = ""
            let result = await WakeAndSTTManager.shared.captureSpeakerEnrollmentSample()
            appState.isSpeakerEnrollingPhrase = false
            appState.speakerEnrollProgress = result.enrolledCount
            appState.isSpeakerEnrolled = SpeakerVerifierController.shared.isEnrolled || result.completed
            if result.completed {
                appState.speakerStatusNote = ""
            } else if result.enrolledCount == previousCount {
                appState.speakerStatusNote = "Could not capture phrase · speak clearly and try again."
            }
        }
    }

    private var speechEnhancerRow: some View {
        let enhancerSupported = SystemAudioLoopback.isSupported
        return HStack(spacing: 8) {
            Toggle(isOn: $appState.useSpeechEnhancement) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Speaker Echo Cancellation (LocalVQE)")
                    Text(speechEnhancerSubtitle)
                        .font(MindsurfPanel.note)
                        .foregroundStyle(enhancerStatusIsWarning ? MindsurfTheme.warning : MindsurfTheme.textSecondary)
                }
            }
            .disabled(!enhancerSupported)
            if enhancerSupported && !appState.isEnhancerModelInstalled {
                if appState.isEnhancerDownloading {
                    ProgressView().controlSize(.mini)
                } else {
                    Button("Download (~19 MB)") {
                        downloadEnhancerModel()
                    }
                    .controlSize(.mini)
                }
            }
        }
    }

    private func downloadEnhancerModel() {
        Task { @MainActor in
            appState.isEnhancerDownloading = true
            let ok = await SpeechEnhancerController.shared.downloadModelIfNeeded { msg in
                appState.enhancerStatusNote = msg
            }
            let enhancer = SpeechEnhancerController.shared
            appState.isEnhancerDownloading = enhancer.isDownloading
            appState.isEnhancerModelInstalled = enhancer.isModelInstalled
            if ok && enhancer.statusNote.isEmpty {
                appState.enhancerStatusNote = ""
            }
        }
    }

    private var speakerStatusIsWarning: Bool {
        let note = appState.speakerStatusNote.lowercased()
        return note.contains("failed") || note.contains("blocked") || note.contains("could not")
            || note.contains("requires") || note.contains("allow microphone")
    }

    private var speakerVerifierSubtitle: String {
        if !SpeakerVerifierController.isSupportedOnThisOS {
            return "Requires macOS 15+"
        }
        if !appState.speakerStatusNote.isEmpty {
            return appState.speakerStatusNote
        }
        if appState.isSpeakerEnrollingPhrase {
            return "Listening (~2.8s)… speak naturally in your normal voice."
        }
        if appState.isSpeakerEnrolled {
            return "Enrolled · stores only a ~1 KB local fingerprint, zero audio saved."
        }
        return "Stores only a ~1 KB local fingerprint, zero audio saved."
    }

    private var enhancerStatusIsWarning: Bool {
        let note = appState.enhancerStatusNote.lowercased()
        return note.contains("failed") || note.contains("blocked") || note.contains("requires")
    }

    private var speechEnhancerSubtitle: String {
        if !SystemAudioLoopback.isSupported {
            return "Requires macOS 14.2+"
        }
        if !appState.enhancerStatusNote.isEmpty {
            return appState.enhancerStatusNote
        }
        return "Cancels loud laptop-speaker media while active."
    }

    private func presetChip(_ title: String, url: String, model: String) -> some View {
        let isSelected = appState.customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines) == url
        return Button(title) {
            appState.customBaseURL = url
            appState.customModelID = model
            detectedModels = []
            detectedModelsBaseURL = ""
            endpointStatusNote = ""
            dismissFocus()
        }
        .font(MindsurfPanel.note.weight(isSelected ? .semibold : .medium))
        .buttonStyle(MindsurfButton(primary: isSelected))
        .controlSize(.mini)
    }

    /// True when the Custom endpoint is plain HTTP on this Mac, the one case where a saved key is
    /// sent without TLS.
    private var customEndpointIsLocalHTTP: Bool {
        guard let url = CustomOpenAIClient.resolvedEndpointURL(from: appState.customBaseURL) else { return false }
        return url.scheme?.lowercased() == "http" && CustomOpenAIClient.isLocalEndpoint(url)
    }

    /// Lists the models a Custom endpoint serves with `GET {base}/models`. Works for Ollama,
    /// LM Studio, MLX servers and oMLX. Probes the Base URL the user set; with none set (or the
    /// untouched OpenRouter default) it looks for Ollama on localhost:11434, as "Detect Ollama" did.
    /// The saved Custom key follows the chat client's rule (`shouldAttachBearerKey`) and is never
    /// sent to the Ollama fallback, a server the user did not point Mindsurf at.
    private func detectEndpointModels() {
        guard !isDetectingModels else { return }
        isDetectingModels = true
        endpointStatusNote = ""
        Task { @MainActor in
            defer { isDetectingModels = false }
            @MainActor func fail(_ note: String) {
                detectedModels = []
                detectedModelsBaseURL = ""
                endpointStatusNote = note
            }
            let target = CustomOpenAIClient.modelDetectionTarget(configuredBaseURL: appState.customBaseURL)
            let probeBase = target.baseURL
            guard let url = CustomOpenAIClient.modelsURL(from: probeBase),
                  let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let host = url.host, !host.isEmpty else {
                fail("Enter a valid Base URL first")
                return
            }
            var req = URLRequest(url: url)
            req.timeoutInterval = 3.0
            let apiKey = target.isFallback ? "" : (KeychainStore.load(.custom) ?? "")
            let sentKey = CustomOpenAIClient.shouldAttachBearerKey(apiKey, scheme: scheme, isLocal: CustomOpenAIClient.isLocalEndpoint(url))
            if sentKey {
                req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard let http = resp as? HTTPURLResponse else {
                    fail("Unexpected response from \(host)")
                    return
                }
                if http.statusCode == 401 || http.statusCode == 403 {
                    fail(sentKey
                        ? "The server at \(host) rejected the saved API key. Save the correct key below (for oMLX, the one passed to --api-key)."
                        : "The server at \(host) needs an API key. Save it below (for oMLX, the one passed to --api-key).")
                    return
                }
                guard (200..<300).contains(http.statusCode),
                      let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let models = obj["data"] as? [[String: Any]] else {
                    fail(http.statusCode == 200
                        ? "Server responded, but no OpenAI-style model list"
                        : "Server responded HTTP \(http.statusCode)")
                    return
                }
                let ids = models.compactMap { $0["id"] as? String }.filter { !$0.isEmpty }
                detectedModels = ids
                detectedModelsBaseURL = probeBase
                if let first = ids.first {
                    let currentModel = appState.customModelID.trimmingCharacters(in: .whitespacesAndNewlines)
                    if target.isFallback {
                        // "Detect Ollama" found one: point Mindsurf at it, so URL and model match.
                        appState.customBaseURL = probeBase
                        if !ids.contains(currentModel) { appState.customModelID = first }
                    } else if currentModel.isEmpty {
                        appState.customModelID = first
                    }
                }
                endpointStatusNote = ids.isEmpty
                    ? "Server is running, but no models are loaded yet"
                    : "Found \(ids.count) model(s) on \(host)"
            } catch {
                fail(target.isFallback
                    ? "No Ollama on localhost:11434. Set a Base URL above to check another server."
                    : "No server reachable at \(probeBase)")
            }
        }
    }

    private func addBlockedApp() {
        let name = newBlockedAppInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        appState.addExcludedApp(name)
        newBlockedAppInput = ""
        dismissFocus()
    }

    private func runManual() {
        let cmd = manualCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        manualCommand = ""
        dismissFocus()
        JarvisOrchestrator.shared.handleUserCommand(cmd)
    }

    private func refreshPermissions() {
        MindsurfAccess.refresh(appState)
        appState.refreshMemoryUsage()
    }
}

/// Isolated popover subtitle observing `PopoverMetricsState` so RAM updates never re-diff the entire SettingsView.
private struct PopoverMemorySubtitleView: View {
    let isSessionAwake: Bool
    @ObservedObject private var metrics = PopoverMetricsState.shared

    var body: some View {
        Text((isSessionAwake ? "Live" : "Live off") + (metrics.memoryMB > 0 ? " · \(metrics.memoryMB) MB RAM" : ""))
            .font(MindsurfPanel.note)
            .foregroundStyle(MindsurfTheme.textSecondary)
    }
}

/// Isolated popover mic meter & preview row observing ONLY `PopoverMetricsState` while popover is visible.
private struct PopoverLiveMicRow: View {
    @ObservedObject private var metrics = PopoverMetricsState.shared

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "mic.fill")
                .font(MindsurfPanel.note)
                .foregroundStyle(metrics.micLevel > 0.05 ? MindsurfTheme.success : MindsurfTheme.textSecondary)
                .accessibilityHidden(true)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(MindsurfTheme.success)
                        .frame(width: max(4, geo.size.width * CGFloat(metrics.micLevel)))
                }
            }
            .frame(width: 68, height: 6)

            Text(metrics.lastHeardPreview.isEmpty ? "Listening for speech…" : "\"\(metrics.lastHeardPreview)\"")
                .font(MindsurfPanel.note)
                .foregroundStyle(MindsurfTheme.textSecondary)
                .lineLimit(1)
                .truncationMode(.head)
        }
    }
}

/// What Mindsurf heard last, isolated so partial transcripts do not redraw the whole panel.
private struct HeardPreview: View {
    @ObservedObject private var metrics = PopoverMetricsState.shared

    var body: some View {
        Text(metrics.lastHeardPreview.isEmpty ? "Say what you need" : metrics.lastHeardPreview)
            .font(MindsurfPanel.body)
            .foregroundStyle(MindsurfTheme.textSecondary)
            .lineLimit(1)
            .truncationMode(.head)
    }
}

/// Isolated so microphone levels do not redraw the whole panel. Stops while the panel is closed.
private struct LiveCloud: View {
    @ObservedObject private var metrics = PopoverMetricsState.shared
    let active: Bool
    let size: CGFloat

    var body: some View {
        LivingCloud(size: size, mood: active ? .voice(min(1, CGFloat(metrics.micLevel) * 2)) : .breathing,
                    paused: !metrics.isVisible)
    }
}

private struct SwoopletControls: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var engine = SwoopletEngine.shared

    var body: some View {
        MindsurfSegments("Swooplet", selection: $appState.swoopletMode, options: SwoopletMode.allCases.map { ($0, $0.title) })
        VStack(alignment: .leading, spacing: 4) {
            Text(appState.swoopletMode.detail).foregroundStyle(MindsurfTheme.textSecondary)
            if appState.swoopletMode != .off { statusLine }
        }
        .font(MindsurfPanel.note)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var statusLine: some View {
        switch engine.status {
        case .off, .starting: Text("Loading on this Mac…").foregroundStyle(MindsurfTheme.textSecondary)
        case .ready: Text("Ready. Runs only on this Mac, in English.").foregroundStyle(MindsurfTheme.success)
        case .missing: Text("Swooplet couldn’t find its model or runtime in Application Support.").foregroundStyle(MindsurfTheme.warning)
        case .failed:
            HStack(spacing: 8) {
                Text("Swooplet stopped. Your main model is handling requests.").foregroundStyle(MindsurfTheme.warning)
                Button("Restart") { engine.apply(appState.swoopletMode) }.controlSize(.mini)
            }
        }
    }
}

private struct GeminiLiveStatus: View {
    let hasKey: Bool
    @ObservedObject private var live = GeminiLive.shared

    var body: some View {
        if !hasKey {
            Text("Needs a Gemini key.").foregroundStyle(MindsurfTheme.warning)
        } else if let problem = live.problem {
            Text(problem).foregroundStyle(MindsurfTheme.warning)
        } else {
            Text("On. Your voice goes to Google for these requests.").foregroundStyle(MindsurfTheme.success)
        }
    }
}

private struct LocalFastRouterCard: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var engine = SwoopletEngine.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Local Fast Router")
                .font(MindsurfPanel.note.weight(.semibold))
                .foregroundStyle(MindsurfTheme.textSecondary)
                .padding(.leading, 2)
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: Binding(
                    get: { appState.swoopletMode != .off },
                    set: { appState.swoopletMode = $0 ? .free : .off }
                )) {
                    let kind = engine.status == .ready ? engine.activeModelKind
                        : (SwoopletEngine.folder().flatMap(SwoopletEngine.resolvedModel(in:))?.kind ?? .swooplet2B)
                    Text(kind == .qwenVL4B ? "Local Fast Router (Qwen3-VL 4B)"
                         : (kind == .qwen4B ? "Local Fast Router (Qwen3 4B)" : "Local Fast Router"))
                }
                HStack(spacing: 6) {
                    statusText
                        .font(MindsurfPanel.note)
                        .fixedSize(horizontal: false, vertical: true)
                    if engine.status == .failed {
                        Spacer()
                        Button("Restart") { engine.apply(appState.swoopletMode) }
                            .controlSize(.mini)
                    }
                }
            }
            .padding(MindsurfPanel.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .mindsurfCard()
        }
    }

    @ViewBuilder
    private var statusText: some View {
        if appState.swoopletMode == .off {
            Text("Off · runs everyday commands locally (~150 ms), cloud handles vision.")
                .foregroundStyle(MindsurfTheme.textSecondary)
        } else {
            switch engine.status {
            case .starting:
                Text("Starting local model…")
                    .foregroundStyle(MindsurfTheme.textSecondary)
            case .ready:
                Text("Ready · runs everyday commands locally (~150 ms), cloud handles vision.")
                    .foregroundStyle(MindsurfTheme.success)
            case .missing:
                Text("Local model files not found.")
                    .foregroundStyle(MindsurfTheme.warning)
            case .failed:
                Text("Local model failed to start.")
                    .foregroundStyle(MindsurfTheme.warning)
            case .off:
                Text("Starting local model…")
                    .foregroundStyle(MindsurfTheme.textSecondary)
            }
        }
    }
}
