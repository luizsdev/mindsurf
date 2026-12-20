import AppKit
import AVFoundation
import Security
import ServiceManagement
import Speech
import SwiftUI

/// Shared by the popover and the setup wizard. The square shell has its
/// own palette. The primary action always uses dark text over mint.
enum MindsurfPanel {
    static let mint = Color(red: 0.50, green: 0.92, blue: 0.72)
    static let graphite = Color(red: 0.123, green: 0.123, blue: 0.134)
    static let ink = Color(red: 0.10, green: 0.077, blue: 0.073)
    static let rowHeight: CGFloat = 50
    static let radius: CGFloat = 12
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
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 29)
            .background(.primary.opacity(0.075), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.16), lineWidth: 0.75))
        }
        .menuIndicator(.hidden)
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Push to talk shortcut")
        .accessibilityValue(trigger.displayName)
        .help("Choose a key to hold while speaking")
    }
}

private extension View {
    func mindsurfPanelSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: MindsurfPanel.radius, style: .continuous)
        return background(Color.primary.opacity(0.045), in: shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8))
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
        case anthropicKey, openAIKey, openRouterKey, customBaseURL, customModelID, customKey, jevKey, geminiDecisionKey, groqKey
        case manualCommand, newBlockedApp, cdpPort
    }

    @FocusState private var focusedField: FocusField?
    @State private var openAIInput: String = ""
    @State private var openRouterInput = ""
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
        case home = "Home", model = "Account", voice = "Voice", advanced = "More"
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var section: Section = .home
    @State private var showAdvModel: Bool = false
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
            customBaseURL: appState.customBaseURL,
            customModelID: appState.customModelID,
            hasAccessibility: true, hasScreenRecording: true
        )
    }

    public var body: some View {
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
                .padding(.horizontal, 21)
                .padding(.vertical, 17)
            navigation
                .padding(.horizontal, 18)
            ScrollView {
                pageContent(section)
                    .padding(18)
                    .background(Color.clear.contentShape(Rectangle()).onTapGesture { dismissFocus() })
            }
            .id(section)
            .transition(.opacity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: section)
    }

    private var navigation: some View {
        HStack(spacing: 2) {
            ForEach(Section.allCases, id: \.self) { page in
                let selected = page == section
                Button {
                    section = page
                } label: {
                    Text(page.rawValue)
                        .font(.system(size: 14, weight: selected ? .semibold : .medium))
                        .foregroundStyle(Color.primary.opacity(selected ? 1 : 0.70))
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background(MindsurfPanel.mint.opacity(selected ? (colorScheme == .dark ? 0.25 : 0.45) : 0),
                                    in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.9))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings")
        .onChange(of: section) { _, _ in dismissFocus() }
    }

    func pageContent(_ page: Section) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            switch page {
            case .home:
                listeningStatusBanner
                voiceControls
                commandField
                shortcuts
                keyboardHints
                if appState.sessionTurnCount > 0 || !appState.drawings.isEmpty || appState.activeWatcherSummary != nil {
                    sessionBar
                }
            case .model:
                apiCard
            case .voice:
                voiceAndPrivacyCard
            case .advanced:
                advancedDisclosure
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
            MindsurfCloud(size: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text("Mindsurf")
                    .font(.system(size: 22, weight: .semibold))
                    .tracking(-0.25)
                Text(micStatus)
                    .font(.system(size: 12))
                    .foregroundStyle(appState.isLiveMode ? accent : Color.primary.opacity(0.65))
                    .contentTransition(.opacity)
            }
            Spacer()
            if section != .home && appState.isLiveMode {
                Button("End Live") { WakeAndSTTManager.shared.toggleLiveMode() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            Menu {
                if let onOpenNotchBar {
                    Button("Open command bar  \(appState.notchBarHotkey.displayName)", action: onOpenNotchBar)
                }
                Button("New session") { JarvisOrchestrator.shared.clearSession(showConfirmation: true) }
                if let onRerunSetup { Button("Run setup again", action: onRerunSetup) }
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
                    .frame(width: 34, height: 34)
                    .background(Color.primary.opacity(0.065), in: Circle())
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.9))
                    .contentShape(Circle())
            }
            .menuIndicator(.hidden)
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Mindsurf menu")
            .help("Command bar, new session, setup and quit")
        }
    }

    private var accent: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.50, green: 0.92, blue: 0.72, alpha: 1)
                : NSColor(srgbRed: 0.02, green: 0.39, blue: 0.26, alpha: 1)
        })
    }

    private func rowIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 18, weight: .medium))
            .frame(width: 22)
            .foregroundStyle(Color.primary.opacity(0.9))
            .accessibilityHidden(true)
    }

    private var voiceControls: some View {
        VStack(spacing: 7) {
            liveControls
                .padding(.horizontal, 13)
                .mindsurfPanelSurface()
            HStack(spacing: 13) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Push to talk").font(.system(size: 15, weight: .medium))
                    if appState.pushToTalkTrigger != .off && !appState.permissions.inputMonitoring {
                        Button("Allow shortcuts") { MindsurfAccess.request(.shortcuts, for: appState) }
                            .buttonStyle(.plain)
                            .font(.system(size: 12))
                            .foregroundStyle(accent)
                    } else if appState.pushToTalkMode == .smartDictation && appState.pushToTalkTrigger != .off {
                        Text("Dictate into the active app").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 5)
                PushToTalkKeyMenu(trigger: $appState.pushToTalkTrigger)
            }
            .padding(.leading, 15)
            .padding(.trailing, 8)
            .frame(minHeight: 45)
            .mindsurfPanelSurface()
        }
    }

    private var liveControls: some View {
        let live = appState.isLiveMode
        let needsMic = !live && !appState.permissions.microphone
        let needsSpeech = !live && usesAppleSpeech && !appState.permissions.speechRecognition
        let available = live || needsMic || needsSpeech || appState.canStartLive
        return HStack(spacing: 13) {
            Image(systemName: live ? "waveform" : "mic")
                .font(.system(size: 23, weight: .medium))
                .frame(width: 42, height: 42)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            Divider().frame(height: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(live ? "Live is on" : "Live").font(.system(size: 17, weight: .semibold))
                Text(live ? "End Live to turn the mic off" : "Keep listening until you stop")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.primary.opacity(0.74))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 5)
            Button {
                if needsMic { MindsurfAccess.request(.microphone, for: appState) }
                else if needsSpeech { MindsurfAccess.request(.speech, for: appState) }
                else { WakeAndSTTManager.shared.toggleLiveMode() }
            } label: {
                Text(live ? "End Live" : (needsMic ? "Allow mic" : (needsSpeech ? "Allow speech" : "Start Live")))
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 16)
                    .frame(height: 35)
                    .foregroundStyle(MindsurfPanel.ink)
                    .background(MindsurfPanel.mint, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!available)
            .opacity(available ? 1 : 0.5)
        }
        .frame(minHeight: 73)
        .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: live)
    }

    private var commandField: some View {
        let blank = manualCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 10) {
            TextField("Type a command", text: $manualCommand)
                .font(.system(size: 14))
                .textFieldStyle(.plain)
                .focused($focusedField, equals: .manualCommand)
                .onSubmit(runManual)
            if appState.phase == .acting || appState.phase == .thinking {
                Button("Stop", role: .destructive) { JarvisOrchestrator.shared.emergencyStop() }
                    .controlSize(.small)
            }
            Button(action: runManual) {
                Image(systemName: "arrow.right")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(blank ? Color.primary.opacity(0.66) : MindsurfPanel.ink)
                    .frame(width: 32, height: 32)
                    .background(blank ? Color.primary.opacity(0.11) : MindsurfPanel.mint, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(blank)
            .accessibilityLabel("Send command")
            .help("Send command with Return")
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .frame(height: 48)
        .background(Color.primary.opacity(0.075), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
            .strokeBorder(focusedField == .manualCommand ? accent : Color.primary.opacity(0.25), lineWidth: 1))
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
                noticeBanner(icon: "mic.slash.fill", tint: .orange, text: "Mindsurf can't hear you. \(micNote)", buttonTitle: "Open Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                        NSWorkspace.shared.open(url)
                    }
                    refreshPermissions()
                }
            } else {
                noticeBanner(icon: "mic.slash.fill", tint: .orange, text: "Mindsurf can't hear you. \(micNote)", buttonTitle: "Retry") {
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
                .font(.caption)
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
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
        )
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
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    Text("\(stale.map(\.title).joined(separator: " and ")) needs to be granted again")
                        .font(.subheadline.weight(.semibold))
                }
                Text(PermissionRepair.explanation)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(stale, id: \.rawValue) { kind in
                    HStack(spacing: 6) {
                        Text(kind.title)
                            .font(.caption.weight(.medium))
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
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.orange.opacity(0.25), lineWidth: 0.75)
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

    private var shortcuts: some View {
        VStack(spacing: 0) {
            shortcutRow("Permissions", icon: "gearshape", expanded: showPermissions) {
                if needsPermissions {
                    Text("Review").font(.system(size: 12, weight: .medium)).foregroundStyle(accent)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.green)
                        .accessibilityLabel("All permissions granted")
                }
            } action: {
                showPermissions.toggle()
                if showPermissions { refreshPermissions() }
            }
            if showPermissions {
                permissionsList
                stalePermissionCard
            }
            Divider()
            shortcutRow(accountLabel, icon: "person.crop.circle") {
                if needsAccount {
                    Text("Set up").font(.system(size: 12, weight: .medium)).foregroundStyle(accent)
                }
            } action: {
                dismissFocus()
                section = .model
            }
            Divider()
            shortcutRow("Try an example", icon: "sparkle", expanded: showThingsToTry) {
                EmptyView()
            } action: {
                showThingsToTry.toggle()
            }
            if showThingsToTry { examples }
        }
        .padding(.horizontal, 14)
        .mindsurfPanelSurface()
        .animation(reduceMotion ? nil : .smooth(duration: 0.19), value: showPermissions)
        .animation(reduceMotion ? nil : .smooth(duration: 0.19), value: showThingsToTry)
    }

    private func shortcutRow<Status: View>(
        _ title: String, icon: String, expanded: Bool = false,
        @ViewBuilder status: () -> Status, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                rowIcon(icon)
                Text(title).font(.system(size: 15, weight: .medium))
                Spacer()
                status()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 6)
            .frame(minHeight: MindsurfPanel.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if granted {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.green)
                    .accessibilityLabel("\(title) allowed")
            } else {
                Button("Allow") { MindsurfAccess.request(kind, for: appState) }
                    .controlSize(.small)
                    .accessibilityLabel("Allow \(title)")
            }
        }
    }

    private var keyboardHints: some View {
        HStack(spacing: 10) {
            Label(appState.notchBarHotkey.displayName, systemImage: "keyboard")
                .help("Open the command bar")
                .accessibilityLabel("Open the command bar with \(appState.notchBarHotkey.displayName)")
            Spacer()
            Text("Stop · \(appState.abortHotkey.displayName)")
        }
        .padding(.horizontal, 5)
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(.secondary)
    }

    private var examples: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Choose a phrase to edit it before sending.")
                    .foregroundStyle(.secondary)
                    .font(.caption)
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
                Button {
                    manualCommand = example.phrase
                    showThingsToTry = false
                    focusedField = .manualCommand
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(example.phrase).font(.system(size: 13, weight: .medium))
                        Text(example.note).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Places this example in the command field")
            }
            Divider()
            Text(ThingsToTry.howToStop).font(.caption).fixedSize(horizontal: false, vertical: true)
            Text("Move the mouse while Mindsurf is clicking to take control back.")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            Text("Personalize Mindsurf").font(.system(size: 13, weight: .medium))
            Text("Instructions and voice shortcuts are stored in text files on this Mac.")
                .font(.caption).foregroundStyle(.secondary)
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
                    .foregroundStyle(hasHistory ? Color.accentColor : Color.secondary)

                Text(hasHistory
                     ? "Session active · \(turns) \(turns == 1 ? "turn" : "turns")"
                     : "No conversation yet")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(hasHistory ? Color.primary : Color.secondary)
                    .lineLimit(1)

                Spacer()

                if !appState.drawings.isEmpty {
                    Button {
                        appState.clearDrawings()
                    } label: {
                        Label("Clear Drawings", systemImage: "eraser")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Clear on-screen drawings")
                }

                if hasHistory {
                    Button {
                        JarvisOrchestrator.shared.clearSession(showConfirmation: true)
                    } label: {
                        Label("New Session", systemImage: "arrow.counterclockwise")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .help("Clear conversation context and start fresh (or say \"new session\")")
                } else {
                    Button {
                        JarvisOrchestrator.shared.clearSession(showConfirmation: true)
                    } label: {
                        Label("New Session", systemImage: "arrow.counterclockwise")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Clear conversation context and start fresh (or say \"new session\")")
                }
            }

            if let watcher = appState.activeWatcherSummary, !watcher.isEmpty {
                Divider()
                HStack(spacing: 6) {
                    Image(systemName: "eye.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(watcher)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Button {
                        LocalWatcherManager.shared.cancelAll()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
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
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.7)
        )
    }

    // MARK: - API Keys (BYOK)

    private var isGeminiCustomEndpoint: Bool {
        let u = appState.customBaseURL.lowercased()
        let m = appState.customModelID.lowercased()
        return u.contains("googleapis.com") || u.contains("gemini") || m.contains("gemini")
    }

    private var customEndpointWarning: String? {
        if isGeminiCustomEndpoint {
            return "Experimental · Uses 0-1000 coordinates automatically on Auto (tuned best for Claude Haiku 5.5)."
        }
        let lowModel = appState.customModelID.lowercased()
        if !lowModel.contains("haiku-5-5") && !lowModel.contains("haiku-5.5") {
            return "Experimental · Tuned for Claude Haiku 5.5 (or use the OpenRouter tab above)."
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
        if appState.providerChoice == .custom {
            return "Lowest omits the reasoning setting. Low to High send it; Max sends High."
        }
        return "On Anthropic, Lowest and Low are the same (both use low). Medium is the first step up."
    }

    private var apiCard: some View {
        card("Account") {
            if appState.providerChoice != .custom && appState.providerChoice != .codex {
                Text("Already use ChatGPT? Choose ChatGPT to connect your plan through Codex. Other providers need an API key.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if appState.providerChoice == .custom {
                HStack(spacing: 8) {
                    Image(systemName: "server.rack")
                        .foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Custom / Local (Experimental)")
                            .font(.subheadline.weight(.medium))
                        Text(appState.customModelID.isEmpty ? appState.customBaseURL : appState.customModelID)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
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
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            } else {
                Picker("Provider", selection: $appState.providerChoice) {
                    Text("Anthropic").tag(LLMProviderChoice.anthropic)
                    Text("OpenAI").tag(LLMProviderChoice.openAI)
                    Text("OpenRouter").tag(LLMProviderChoice.openRouter)
                    Text("ChatGPT").tag(LLMProviderChoice.codex)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: appState.providerChoice) { _, _ in
                    cancelPendingKeyVerification()
                    keyStatusNote = ""
                    openRouterInput = ""
                    dismissFocus()
                }

                if appState.providerChoice == .codex {
                    CodexAccountView(state: appState)
                } else if appState.providerChoice == .openRouter {
                    openRouterSettings
                } else if appState.providerChoice == .openAI {
                    HStack(spacing: 6) {
                        Text("Model")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("GPT-6 Luna")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                        Spacer()
                    }
                    Text("For a ChatGPT plan, choose ChatGPT above. OpenAI uses an API key.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    keyRow(
                        label: "OpenAI",
                        placeholder: "sk-...",
                        field: .openAIKey,
                        isSaved: appState.hasOpenAIKey,
                        input: $openAIInput,
                        onSave: {
                            let savedKey = openAIInput
                            let status = KeychainStore.saveWithStatus(openAIInput, for: .openAI)
                            if status == errSecSuccess {
                                openAIInput = ""
                                appState.refreshKeychainStatus()
                                keyStatusNote = "OpenAI key saved."
                                dismissFocus()
                                verifySavedKey(savedKey, provider: .openAI)
                            } else {
                                cancelPendingKeyVerification()
                                keyStatusNote = "Could not save key: \(KeychainStore.describeError(status))"
                            }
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
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("Claude Haiku 5.5")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                        Spacer()
                    }
                    keyRow(
                        label: "Anthropic",
                        placeholder: "sk-ant-...",
                        field: .anthropicKey,
                        isSaved: appState.hasAnthropicKey,
                        input: $anthropicInput,
                        onSave: {
                            let savedKey = anthropicInput
                            let status = KeychainStore.saveWithStatus(anthropicInput, for: .anthropic)
                            if status == errSecSuccess {
                                anthropicInput = ""
                                appState.refreshKeychainStatus()
                                keyStatusNote = "Anthropic key saved."
                                dismissFocus()
                                verifySavedKey(savedKey, provider: .anthropic)
                            } else {
                                cancelPendingKeyVerification()
                                keyStatusNote = "Could not save key: \(KeychainStore.describeError(status))"
                            }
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
                        .font(.caption)
                        .foregroundStyle(
                            (keyStatusNote.hasPrefix("Could not save") || keyStatusIsProblem) ? Color.orange : Color.secondary
                        )
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("Response")
                        .font(.subheadline)
                        .frame(width: 84, alignment: .leading)
                    Picker("Effort", selection: simpleEffortBinding) {
                        ForEach(SimpleEffortLevel.allCases) { level in
                            Text(level.displayName).tag(level)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .accessibilityLabel("Effort")
                }
                Text(SimpleEffortLevel(effort: appState.reasoningEffort).detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .help("How hard the model thinks before acting (also controllable by voice). The exact level is under More.")
        }
    }

    private var simpleEffortBinding: Binding<SimpleEffortLevel> {
        Binding(
            get: { SimpleEffortLevel(effort: appState.reasoningEffort) },
            set: { appState.reasoningEffort = $0.effort }
        )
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

    private var openRouterSettings: some View {
        VStack(alignment: .leading, spacing: 9) {
            keyRow(
                label: "API key",
                placeholder: "sk-or-v1-…",
                field: .openRouterKey,
                isSaved: appState.hasOpenRouterKey,
                input: $openRouterInput,
                onSave: {
                    let savedKey = openRouterInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !savedKey.isEmpty else { return }
                    let status = KeychainStore.saveWithStatus(savedKey, for: .openRouter)
                    guard status == errSecSuccess else {
                        cancelPendingKeyVerification()
                        keyStatusNote = "Could not save key: \(KeychainStore.describeError(status))"
                        return
                    }
                    openRouterInput = ""
                    appState.refreshKeychainStatus()
                    keyStatusNote = "OpenRouter key saved."
                    dismissFocus()
                    verifySavedKey(savedKey, provider: .openRouter)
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
                Link("Get an OpenRouter key", destination: url).font(.caption)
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
                .font(.subheadline)
                .frame(width: 84, alignment: .leading)

            if isSaved && input.wrappedValue.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("Saved in Keychain")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Remove", role: .destructive, action: onClear)
                    .controlSize(.small)
            } else {
                SecureField(placeholder, text: input)
                    .textFieldStyle(.roundedBorder)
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

    private var voiceAndPrivacyCard: some View {
        card("Voice and privacy") {
            HStack {
                Text("Push to talk").fontWeight(.medium)
                Spacer()
                PushToTalkKeyMenu(trigger: $appState.pushToTalkTrigger)
            }
            if appState.pushToTalkTrigger != .off {
                Picker("When I hold the key", selection: $appState.pushToTalkMode) {
                    Text("Give a command").tag(PushToTalkMode.command)
                    Text("Dictate text").tag(PushToTalkMode.smartDictation)
                }.pickerStyle(.segmented).labelsHidden()
                Text(appState.pushToTalkMode == .command
                     ? "Speak while holding the key. Release it to send one request."
                     : "Release the key to insert your words in the active text field.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            advMicrophoneSection
                .onAppear { inputDevices = AudioInputDevices.availableInputs() }
            if appState.isLiveMode || appState.isHoldingToTalk || appState.isSpeakerEnrollingPhrase {
                PopoverLiveMicRow()
            }

            voicePackSummaryRow

            voiceReplyRows

            Divider()

            Toggle(isOn: $appState.enablePrivacyShield) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Privacy Shield")
                        .font(.subheadline)
                    let redNote = appState.lastRedactionCount > 0 ? " · Redacted \(appState.lastRedactionCount) item(s) last shot" : ""
                    Text("Hides blocked apps & masks keys, cards & passwords locally\(redNote)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if appState.enablePrivacyShield {
                VStack(alignment: .leading, spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(appState.excludedAppNamesList(), id: \.self) { app in
                                HStack(spacing: 3) {
                                    Text(app)
                                        .font(.caption2.weight(.medium))
                                    Button {
                                        appState.removeExcludedApp(app)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 8, weight: .bold))
                                            .foregroundStyle(.secondary)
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
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .focused($focusedField, equals: .newBlockedApp)
                            .onSubmit(addBlockedApp)
                        Button("Hide", action: addBlockedApp)
                            .controlSize(.small)
                            .disabled(newBlockedAppInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
    }

    /// One line on the main view about speech recognition. The engine pickers live under More.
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
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Text("Mindsurf already works with the lighter built-in engine and switches over when this finishes.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            HStack(spacing: 6) {
                Image(systemName: (isLocalHybrid && !appState.isParakeetInstalled) ? "sparkles" : "checkmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle((isLocalHybrid && !appState.isParakeetInstalled) ? Color.blue : Color.green)
                    .accessibilityHidden(true)
                Text(voicePackSummaryText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if isLocalHybrid && !appState.isParakeetInstalled {
                    Button("Download") {
                        ParakeetLocalSTT.shared.downloadModel()
                    }
                    .controlSize(.mini)
                    .help("Download the high-accuracy voice pack (~630 MB, one time)")
                }
                Button("Change…") {
                    section = .advanced
                    showAdvVoice = true
                }
                .controlSize(.mini)
                .help("Speech engine options are under More → Voice & Audio")
            }
            if !appState.parakeetStatusNote.isEmpty && !appState.isParakeetInstalled {
                Text(appState.parakeetStatusNote)
                    .font(.caption2)
                    .foregroundStyle(.orange)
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
                    .font(.subheadline)
                    .frame(width: 84, alignment: .leading)
                Picker("Voice Reply", selection: $appState.voiceReplyChoice) {
                    ForEach(selectableVoiceChoices) { choice in
                        Text(choice.displayName).tag(choice)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Voice reply")
                if appState.voiceReplyChoice != .off {
                    Button {
                        DarianTTSPlayer.shared.speak(
                            "Ready whenever you need me.",
                            voice: appState.voiceReplyChoice
                        )
                    } label: {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.caption)
                    }
                    .controlSize(.small)
                    .help("Preview the \(appState.voiceReplyChoice.displayName) voice")
                    .accessibilityLabel("Preview voice")
                }
            }
            if appState.voiceReplyChoice == .system {
                Text("Uses the macOS system voice. Add an Enhanced or Premium voice in System Settings, Accessibility, Spoken Content for a more natural sound.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if appState.voiceReplyChoice != .off && DarianTTSPlayer.helperURL(for: appState.voiceReplyChoice) == nil {
                Text("The \(appState.voiceReplyChoice.displayName) voice is not bundled in this build, so Mindsurf speaks with the macOS system voice.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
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
                    .font(.subheadline)
                    .frame(width: 84, alignment: .leading)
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
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 84, alignment: .leading)
                    Picker("Parakeet Model", selection: $appState.parakeetModelChoice) {
                        ForEach(ParakeetModelChoice.allCases) { choice in
                            Text(choice.displayName).tag(choice)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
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
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                } else if appState.isParakeetInstalled {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.green)
                        Text("\(parakeetName) ready · refines every command on this Mac ($0). Stays loaded for 5 minutes after the session sleeps.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Remove", role: .destructive) {
                            ParakeetLocalSTT.shared.removeDownloadedModel()
                        }
                        .controlSize(.mini)
                    }
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.caption2)
                            .foregroundStyle(.blue)
                        Text("Recommended: add \(parakeetName) (~630 MB, $0) for ~2.5x better accuracy on casual speech")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Download") {
                            ParakeetLocalSTT.shared.downloadModel()
                        }
                        .controlSize(.mini)
                    }
                    if !appState.parakeetStatusNote.isEmpty {
                        Text(appState.parakeetStatusNote)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                if !appState.isEarlybirdAvailable {
                    Text("Using Apple Speech because Earlybird is unavailable")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            } else if appState.sttMode == .openAI {
                if !appState.hasOpenAIKey {
                    Text("Add an OpenAI API key above (reuses the same key for gpt-4o-mini-transcribe).")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                } else {
                    Text("Uses gpt-4o-mini-transcribe (~$0.003/min). Only short command clips are sent.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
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
                        .font(.caption2)
                        .foregroundStyle(.orange)
                } else {
                    Text("Uses Groq whisper-large-v3-turbo (~150-300 ms, ~$0.04/hr). Only short command clips are sent.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Uses built-in on-device Apple Speech Recognition (requires Speech permission).")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Permissions & Quick Test

    // MARK: - Collapsible Advanced

    private var advancedDisclosure: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                advGroupCard("Model & Speed", isExpanded: $showAdvModel) {
                    advModelGroup
                }
                advGroupCard("Voice & Audio", isExpanded: $showAdvVoice) {
                    advVoiceGroup
                }
                advGroupCard("Automation & Privacy", isExpanded: $showAdvAutomation) {
                    advAutomationGroup
                }
                advGroupCard("System & Data", isExpanded: $showAdvSystem) {
                    advSystemGroup
                }

                Divider().padding(.vertical, 5)
                PopoverMemorySubtitleView(isSessionAwake: appState.isLiveMode)
                if hasMonthlyUsageStats {
                    Text("Estimated cost · \(appState.monthlyUsageStats.formattedCost) in 30 days · \(appState.usageStats.formattedCost) this session")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help("\(appState.monthlyUsageStats.cacheHitPercent)% of input tokens came from cache")
                }
                DisclosureGroup("Activity", isExpanded: $showActivity) {
                    activity
                }.padding(.vertical, 8)
            }
            .padding(.top, 2)
            .font(.subheadline)
        }
    }

    private var activity: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Browser: \(SystemToolsEngine.defaultBrowserName()) · Msgs: \(appState.sessionTurnCount)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color.black.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(.top, 8)
    }

    private func advGroupCard<Content: View>(
        _ title: String,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        DisclosureGroup(title, isExpanded: isExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                if isExpanded.wrappedValue { content() }
            }
            .padding(.top, 8)
            .font(.subheadline)
        }
        .font(.subheadline.weight(.medium))
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 0.75)
        )
    }

    @ViewBuilder
    private var advModelGroup: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("Exact Effort")
                    .frame(width: 84, alignment: .leading)
                Picker("Exact Effort", selection: $appState.reasoningEffort) {
                    ForEach(ReasoningEffortLevel.allCases) { level in
                        Text(level.shortLabel).tag(level)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Exact effort level")
            }
            Text(effortNote)
                .font(.caption2)
                .foregroundStyle(.secondary)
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
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }

        Toggle(isOn: $appState.useDeepEscalation) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Deep Model Escalation")
                Text("Escalate hard/stuck turns to Sonnet 5.5 / Sol (otherwise stays fast-only).")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }

        Toggle(isOn: $appState.useSpeculativeTriageOverlap) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Speculative Open-Mic Overlap")
                Text("Starts buffered LLM stream alongside open-mic triage (~120-170 ms faster).")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }

        if appState.providerChoice == .openAI {
            Toggle(isOn: $appState.useOpenAIFastMode) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("OpenAI Fast Mode")
                    Text("Uses service_tier: fast on OpenAI (~2x token cost).")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: $appState.useOpenAIWebSocket) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("OpenAI WebSocket Mode (Beta)")
                    Text("Persistent connection with store: false (auto-falls back to REST).")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var advCustomEndpointSection: some View {
        // Optional Local / Custom Model Endpoint (Vercel AI Gateway / Ollama / LM Studio / MLX / vLLM / oMLX)
        Toggle("Use Local / Custom Endpoint (Experimental)", isOn: Binding(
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
                        .font(.caption2)
                        .foregroundStyle(.orange)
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
                                .font(.caption2.weight(.medium))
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
                                .font(.caption2.weight(.medium))
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                } else if !endpointStatusNote.isEmpty {
                    Text(endpointStatusNote)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Text("Base URL")
                        .frame(width: 84, alignment: .leading)
                    TextField("http://localhost:11434/v1", text: $appState.customBaseURL)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .customBaseURL)
                }
                HStack(spacing: 8) {
                    Text("Model ID")
                        .frame(width: 84, alignment: .leading)
                    TextField("qwen3.5:9b", text: $appState.customModelID)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .customModelID)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Coords")
                            .frame(width: 84, alignment: .leading)
                        Picker("Coords", selection: $appState.customCoordinateSpace) {
                            ForEach(ModelCoordinateSpace.allCases) { space in
                                Text(space.shortLabel).tag(space)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    .help("Click coordinate scale for custom models. Auto picks 0-1000 for Gemini, Qwen3+, Holo, and GUI-Owl; 0-1 for Moondream; exact pixels otherwise.")
                    if appState.customCoordinateSpace == .auto {
                        let resolved = appState.customCoordinateSpace.resolved(
                            modelID: appState.customModelID,
                            baseURL: appState.customBaseURL
                        )
                        Text("Auto currently using: \(resolved.shortLabel)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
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
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var advHelperKeysSection: some View {
        // Optional Speed & Accuracy Helpers
        VStack(alignment: .leading, spacing: 8) {
            Text("Optional Speed & Accuracy Helpers")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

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
                    .font(.caption2)
                    .foregroundStyle(.secondary)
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
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var advVoiceGroup: some View {
        advVoiceEngineSection

        Divider()

        Toggle("Subtle Sound Chimes", isOn: $appState.enableChimes)

        Toggle(isOn: $appState.enableTTSBargeIn) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Interrupt spoken replies during Live")
                Text(bargeInSubtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(appState.voiceReplyChoice == .off)

        Toggle(isOn: $appState.useLocalAddresseeFilter) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Ignore side conversations")
                Text("Filter out words addressed to someone else before sending a request.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        Toggle(isOn: $appState.requireWakeWordDuringMedia) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Pause Live during media")
                Text("Ignore speech from the speakers while media plays. Push to talk still works.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        Divider()

        HStack(spacing: 8) {
            Toggle(isOn: $appState.useSileroVAD) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Smart Speech Detection (Recommended)")
                    Text(sileroVADSubtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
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
                    Text("Smart Turn Detection (Beta)")
                    Text(smartTurnSubtitle)
                        .font(.caption2)
                        .foregroundStyle(appState.smartTurnStatusNote.hasPrefix("Download failed") ? Color.orange : Color.secondary)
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
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            if appState.enableSystemAudioEar {
                HStack(spacing: 8) {
                    Text("Buffer")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 52, alignment: .leading)
                    Picker("Buffer Duration", selection: $appState.systemAudioBufferSeconds) {
                        Text("30s").tag(30)
                        Text("60s").tag(60)
                        Text("90s").tag(90)
                        Text("120s").tag(120)
                        Text("180s").tag(180)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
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
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("Microphone")
                    .frame(width: 84, alignment: .leading)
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
                        .font(.caption)
                }
                .controlSize(.small)
                .help("Refresh the list of microphones")
                .accessibilityLabel("Refresh microphones")
            }
            Toggle(isOn: $appState.preferBuiltInMicWithBluetooth) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Use Built-in Mic with Bluetooth Headphones")
                    Text("Keeps AirPods in high-quality playback instead of call mode while Mindsurf listens. Leave off if you use Mindsurf away from the Mac or with the lid closed.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder
    private var advAutomationGroup: some View {
        Toggle(isOn: $appState.backgroundModeEnabled) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Background Mode")
                    .font(.subheadline)
                Text("Prefer background AX/scripts & restore your mouse cursor after clicks")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }

        Toggle(isOn: $appState.preferActiveWindowCrop) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Crop Screenshots to Active Window")
                Text("Faster & ~40% cheaper vision tokens (off = full display context)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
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
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }

        HStack(alignment: .center, spacing: 8) {
            Toggle(isOn: $appState.enableBrowserCDP) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Background Browser Control (CDP)")
                    Text("Optional · reads pages and opens links through the debug port of Brave, Chrome or Arc. Clicks and typing still use the front window")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            if appState.enableBrowserCDP {
                TextField("9222", value: $appState.cdpPort, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 60)
                    .focused($focusedField, equals: .cdpPort)
                    .help("Local debugging port (default 9222)")
            }
        }

        Toggle(isOn: $appState.requireVoiceConfirmation) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Confirm Before Risky Actions")
                Text("Asks you to click Confirm (or say \"confirm\") before deleting, sending, or running commands. Requests that follow web or message content always ask.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }

        AgentCoreSettingsRows(appState: appState)

        // C17a: Stealth on Screen Share
        Toggle(isOn: $appState.stealthOnScreenShare) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Stealth on Screen Share")
                Text("Hide the status pill and drawings when you share your screen")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var advSystemGroup: some View {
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
                    .font(.caption2)
                    .foregroundStyle(launchAtLoginNote.isEmpty ? Color.secondary : Color.orange)
            }
        }

        // C17b: Configurable Hotkeys
        HStack(spacing: 8) {
            Text("Command bar")
                .frame(width: 84, alignment: .leading)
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
                .frame(width: 84, alignment: .leading)
            Picker("Abort Hotkey", selection: $appState.abortHotkey) {
                ForEach(AbortHotkey.allCases) { hk in
                    Text(hk.displayName).tag(hk)
                }
            }
            .labelsHidden()
        }
        HStack(spacing: 8) {
            Text("Status Pill")
                .frame(width: 84, alignment: .leading)
            Picker("Status Pill Position", selection: $appState.statusPillPlacement) {
                ForEach(StatusPillPlacement.allCases) { placement in
                    Text(placement.displayName).tag(placement)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Status pill position")
        }
        .help("You can also drag the pill to the left, center or right of the top edge")

        Divider()

        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("Diagnostics")
                    .font(.subheadline)
                Text(appState.lastTurnTimingSummary.isEmpty
                     ? "Stage timings, model versions, settings and recent log. No keys, and what was said is reduced to word counts."
                     : "Last command: \(appState.lastTurnTimingSummary)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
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
                    .font(.subheadline)
                Text(memoryClearedNote ? "Memory cleared." : "Say “Remember that…” to save a preference")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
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
                    .font(.subheadline)
                Text(shortcutsClearedNote ? "Shortcuts cleared." : "Say \"when I say <phrase>, <action>\" · 0 I/O when empty")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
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
                    .font(.subheadline)
                Text("Drive Mindsurf safely from Claude Code, Cursor, or Codex")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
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
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(.headline)
            content()
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                    Text("Voice ID (Speaker Verification, Beta)")
                    Text(speakerVerifierSubtitle)
                        .font(.caption2)
                        .foregroundStyle(speakerStatusIsWarning ? Color.orange : Color.secondary)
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
                    Text("Speaker Echo Cancellation (LocalVQE, Beta)")
                    Text(speechEnhancerSubtitle)
                        .font(.caption2)
                        .foregroundStyle(enhancerStatusIsWarning ? Color.orange : Color.secondary)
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
        .font(.caption2.weight(isSelected ? .semibold : .medium))
        .buttonStyle(.bordered)
        .tint(isSelected ? Color.accentColor : nil)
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
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

/// Isolated popover mic meter & preview row observing ONLY `PopoverMetricsState` while popover is visible.
private struct PopoverLiveMicRow: View {
    @ObservedObject private var metrics = PopoverMetricsState.shared

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "mic.fill")
                .font(.caption)
                .foregroundStyle(metrics.micLevel > 0.05 ? .green : .secondary)
                .accessibilityHidden(true)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(Color.green)
                        .frame(width: max(4, geo.size.width * CGFloat(metrics.micLevel)))
                }
            }
            .frame(width: 68, height: 6)

            Text(metrics.lastHeardPreview.isEmpty ? "Listening for speech…" : "\"\(metrics.lastHeardPreview)\"")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.head)
        }
    }
}
