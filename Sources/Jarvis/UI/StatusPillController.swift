import AppKit
import Combine
import QuartzCore
import SwiftUI

/// Non-activating floating panel that accepts clicks ONLY on the compact Skydive-style
/// "Working [■]" pill (never steals keyboard focus from the user's active app).
private final class StatusPillPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Observable visibility gate so hidden `.repeatForever` animations and active glass backdrop compositing
/// pause cleanly at 0% idle GPU/CPU while preserving 0 ms show readiness and identical visuals when visible.
@MainActor
final class StatusPillVisibilityState: ObservableObject {
    @Published var isVisible: Bool = false
    @Published var isPresented: Bool = false
}

/// Skydive-inspired top-center floating status widget:
/// - Luminous organic blue glass orb with directional cursor emblem inside
/// - C16a: Frosted dark single-line narrating pill ("Listening", "Opening YouTube", "Clicking Export", "Recording in 5…") + white circular `[■]` stop button
/// - C10: Interactive Guide Mode `Step k/N` + `Next` / `Done` buttons
/// - C11a: Confirm popover with `reason`, `commandPreview`, `Confirm`, `Allow this session`, and `Cancel`
/// - C11b: Brief 4s `↩ Undo` chip on completion when reversible steps ran
/// - C13: Clickable Background Browser Mini-PiP preview tucked cleanly beneath the pill
/// - C17a: Live Stealth on Screen Share (`panel.sharingType = .none / .readOnly`)
@MainActor
public final class StatusPillController {
    public static let shared = StatusPillController()

    private var panel: StatusPillPanel?
    private let visibilityState = StatusPillVisibilityState()
    private var cancellables: Set<AnyCancellable> = []
    private var spaceObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var hideDebounceTask: Task<Void, Never>?
    private var presentTask: Task<Void, Never>?
    private var visibilityToken: UInt64 = 0
    private var isTemporarilyDodged: Bool = false
    private let panelWidth: CGFloat = 368
    /// Display chosen when the pill appeared (the one in use), kept until it hides again so the
    /// pill never jumps between displays mid-task.
    private var pinnedScreenFrame: NSRect?
    /// Horizontal offset applied while the pill is being dragged.
    private var dragOriginX: CGFloat?

    /// Fixed, transcription-free set of 1-word action labels permitted in the floating status pill during `.acting`.
    public nonisolated static let allowedActingLabels: Set<String> = [
        "Opening", "Clicking", "Typing", "Scrolling", "Searching", "Reading", "Waiting", "Working", "Noted",
        PausePolicy.pausedStatusLabel
    ]

    /// Resolves the floating status pill title to a strict fixed-word vocabulary so spoken user transcripts
    /// or arbitrary target strings never flash inside the pill.
    public nonisolated static func resolvedStatusTitle(
        phase: JarvisPhase,
        liveStatusText: String,
        isScreenRecording: Bool,
        recordingCountdown: Int?,
        isGuideActive: Bool,
        guideProgressLabel: String,
        liveStatusTarget: String = "",
        errorLabel: String? = nil
    ) -> String {
        if let cd = recordingCountdown, cd > 0 {
            return "Recording in \(cd)…"
        }
        if isScreenRecording && phase == .sleeping {
            return "Recording"
        }
        // A recent failure owns the pill until it is dismissed or something new starts.
        if let errorLabel, phase == .error || phase == .sleeping {
            let clean = errorLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? "Error" : String(clean.prefix(24))
        }
        switch phase {
        case .listening:
            return "Listening"
        case .thinking:
            return "Thinking"
        case .acting:
            let live = liveStatusText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard allowedActingLabels.contains(live) else { return "Working" }
            // Verb plus a known app or site ("Opening YouTube"). The target only ever comes from
            // Mindsurf's own table of apps and sites, never from the transcript or the screen.
            if live == "Opening", let target = sanitizedPillTarget(liveStatusTarget) {
                return "Opening \(target)"
            }
            return live
        case .confirming:
            return "Confirm action"
        case .error:
            return "Error"
        case .sleeping:
            if isGuideActive {
                return "Guide \(guideProgressLabel)"
            }
            return "Working"
        }
    }

    /// Accepts only short, plain names for the pill ("YouTube", "Google Chrome", "poki.com").
    public nonisolated static func sanitizedPillTarget(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...24).contains(trimmed.count),
              trimmed.allSatisfy({ $0.isLetter || $0.isNumber || $0 == " " || $0 == "." || $0 == "-" }) else {
            return nil
        }
        return trimmed
    }

    /// The known app or site a command names, resolved through the same fixed table the instant
    /// "open X" commands use. Returns nil for anything that is not in that table.
    public nonisolated static func knownTarget(inCommand command: String) -> String? {
        let edgeTrim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?,;:"))
        var low = command.lowercased().trimmingCharacters(in: edgeTrim)
        guard !low.isEmpty, !WakeAndSTTManager.looksLikeThirdPersonOrHypothetical(low) else { return nil }
        for polite in ["please ", "can you ", "could you ", "would you "] where low.hasPrefix(polite) {
            low = String(low.dropFirst(polite.count))
            break
        }
        func label(_ target: SpeculativeTarget?) -> String? {
            switch target {
            case .app(let name): return sanitizedPillTarget(name)
            case .url(_, let name): return sanitizedPillTarget(name)
            case .none: return nil
            }
        }
        if let lead = label(WakeAndSTTManager.extractSpeculativeTarget(from: low)) {
            return lead
        }
        for prefix in VoiceLexicon.active.lexicon.endpoint.instantNavigationPrefixes where low.hasPrefix(prefix) {
            var rest = String(low.dropFirst(prefix.count)).trimmingCharacters(in: edgeTrim)
            for article in ["the ", "my "] where rest.hasPrefix(article) {
                rest = String(rest.dropFirst(article.count))
            }
            if rest.split(separator: " ").count <= 2, let direct = label(WakeAndSTTManager.resolveSiteOrAppTarget(for: rest)) {
                return direct
            }
        }
        return nil
    }

    /// True when the compact undo chip should own the pill instead of the full orb and status bar.
    /// An active error, user pause, confirmation, recording or guide always takes priority.
    public nonisolated static func showsUndoChipOnly(
        phase: JarvisPhase,
        canUndoLastTask: Bool,
        hasPendingConfirmation: Bool,
        isScreenRecording: Bool,
        recordingCountdown: Int?,
        isGuideActive: Bool,
        errorPillLabel: String?,
        pausedByUserTakeover: Bool
    ) -> Bool {
        canUndoLastTask
            && phase == .sleeping
            && !hasPendingConfirmation
            && !isScreenRecording
            && (recordingCountdown ?? 0) == 0
            && !isGuideActive
            && errorPillLabel == nil
            && !pausedByUserTakeover
    }

    /// True when any higher-priority pill content (active phase, error, user pause, confirm, undo,
    /// recording or guide) should take the pill instead of the open-mic indicator.
    public nonisolated static func hasBlockingPillContent(
        phase: JarvisPhase,
        hasPendingConfirmation: Bool,
        isScreenRecording: Bool,
        recordingCountdown: Int?,
        canUndoLastTask: Bool,
        errorPillLabel: String?,
        pausedByUserTakeover: Bool,
        isGuideActive: Bool
    ) -> Bool {
        phase == .listening
            || phase == .thinking
            || phase == .acting
            || phase == .confirming
            || phase == .error
            || hasPendingConfirmation
            || isScreenRecording
            || (recordingCountdown ?? 0) > 0
            || canUndoLastTask
            || errorPillLabel != nil
            || pausedByUserTakeover
            || isGuideActive
    }

    /// The open-mic window used to be invisible: for up to a minute after each command Mindsurf
    /// accepts follow-ups without the wake word. A small dimmed orb with a countdown shows it,
    /// and a click ends it.
    public nonisolated static func showsOpenMicIndicator(
        phase: JarvisPhase,
        isSessionAwake: Bool,
        isListeningEnabled: Bool,
        isPausedForLock: Bool,
        hasOtherPillContent: Bool
    ) -> Bool {
        phase == .sleeping && isSessionAwake && isListeningEnabled && !isPausedForLock && !hasOtherPillContent
    }

    /// Left edge of the pill panel for a placement on a given screen.
    public nonisolated static func panelOriginX(
        placement: StatusPillPlacement,
        screenFrame: NSRect,
        panelWidth: CGFloat,
        margin: CGFloat = 8
    ) -> CGFloat {
        switch placement {
        case .topLeft:
            return screenFrame.minX + margin
        case .topCenter:
            return screenFrame.midX - panelWidth / 2.0
        case .topRight:
            return screenFrame.maxX - panelWidth - margin
        }
    }

    /// Which slot a pill dropped with its center at `centerX` snaps to (thirds of the screen).
    public nonisolated static func placement(forCenterX centerX: CGFloat, screenFrame: NSRect) -> StatusPillPlacement {
        guard screenFrame.width > 0 else { return .topCenter }
        let fraction = (centerX - screenFrame.minX) / screenFrame.width
        if fraction < 1.0 / 3.0 { return .topLeft }
        if fraction > 2.0 / 3.0 { return .topRight }
        return .topCenter
    }

    /// The screen the user is working on: the one under the mouse, else the main one.
    public nonisolated static func screenFrameInUse(mouseLocation: NSPoint, screenFrames: [NSRect]) -> NSRect? {
        screenFrames.first(where: { $0.contains(mouseLocation) }) ?? screenFrames.first
    }

    private init() {}

    public func start(appState: AppState) {
        cancellables.removeAll()
        appState.$phase
            .combineLatest(appState.$pendingConfirmation, appState.$canUndoLastTask, appState.$backgroundPiPThumbnail)
            .combineLatest(appState.$isScreenRecording, appState.$screenRecordingCountdown)
            .combineLatest(GuideModeController.shared.$activeSteps)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in
                self?.sync(appState: appState)
            }
            .store(in: &cancellables)

        // The open-mic indicator, the error state, user pause and the chosen position also drive the pill.
        appState.$isSessionAwake
            .combineLatest(appState.$errorPillLabel, appState.$statusPillPlacement, appState.$isLiveMode)
            .combineLatest(appState.$isListeningPausedForLock, appState.$pausedByUserTakeover)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _ in
                self?.sync(appState: appState)
            }
            .store(in: &cancellables)

        // C17a: Live Stealth on Screen Share sharingType toggle
        appState.$stealthOnScreenShare
            .receive(on: RunLoop.main)
            .sink { [weak self] stealth in
                self?.panel?.sharingType = stealth ? .none : .readOnly
            }
            .store(in: &cancellables)

        if spaceObserver == nil {
            spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let panel = self.panel, self.isActiveState(appState: appState) else { return }
                    panel.orderFrontRegardless()
                }
            }
        }
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.sync(appState: appState)
                }
            }
        }
        // Pre-warm the hidden NSPanel + SwiftUI host so waking via "Jarvis" shows with 0 ms layout lag!
        ensurePanelCreated(appState: appState)
    }

    /// Synchronously show/update the orb on the current MainActor turn (0 ms delay on wake word).
    public func syncNow(appState: AppState = .shared) {
        sync(appState: appState)
    }

    /// Global macOS top-left rect of the visible Status Pill panel (nil when hidden).
    public var visibleCGFrame: CGRect? {
        guard let panel, panel.isVisible, let primaryH = NSScreen.screens.first?.frame.height else { return nil }
        let f = panel.frame
        return CGRect(x: f.origin.x, y: primaryH - f.origin.y - f.height, width: f.width, height: f.height)
    }

    /// True if a global macOS top-left point intersects the currently visible Status Pill panel.
    public func overlapsGlobalPoint(_ pt: CGPoint, padding: CGFloat = 16) -> Bool {
        guard let rect = visibleCGFrame else { return false }
        return rect.insetBy(dx: -padding, dy: -padding).contains(pt)
    }

    private func computeConfirmationCardCGFrame(panelFrame: NSRect) -> CGRect? {
        guard let primaryH = NSScreen.screens.first?.frame.height else { return nil }
        let panelCG = CGRect(
            x: panelFrame.origin.x,
            y: primaryH - panelFrame.origin.y - panelFrame.height,
            width: panelFrame.width,
            height: panelFrame.height
        )
        let cardW: CGFloat = min(344, panelCG.width)
        let topOffset: CGFloat = 42
        let cardH: CGFloat = max(80, panelCG.height - topOffset)
        return CGRect(
            x: panelCG.midX - cardW * 0.5,
            y: panelCG.minY + topOffset,
            width: cardW,
            height: cardH
        )
    }

    private func syncConfirmationCardAccessibility(appState: AppState, panelFrame: NSRect?) {
        if appState.pendingConfirmation != nil {
            let rect = panelFrame.flatMap { computeConfirmationCardCGFrame(panelFrame: $0) }
            AccessibilityEngine.setConfirmationCardVisible(true, cgFrame: rect)
        } else {
            AccessibilityEngine.setConfirmationCardVisible(false)
        }
    }

    /// True if a global macOS top-left point lands on (or within `padding` of) an active confirmation card.
    public func overlapsActiveConfirmation(_ pt: CGPoint, padding: CGFloat = 12) -> Bool {
        guard AppState.shared.pendingConfirmation != nil else { return false }
        if let panel, let rect = computeConfirmationCardCGFrame(panelFrame: panel.frame) {
            return rect.insetBy(dx: -padding, dy: -padding).contains(pt)
        }
        return AccessibilityEngine.isPointInsideActiveConfirmationCard(pt, padding: padding)
    }

    /// Briefly yields the floating Status Pill panel during a hit-test / click / drag targeting the top-center
    /// area (such as Brave/X/YouTube URL & Search bars or browser tab close buttons) so it NEVER blocks clicks or trips SafetyGate!
    public func withTemporaryDodge<T>(for point: CGPoint, _ body: @MainActor () async -> T) async -> T {
        guard AppState.shared.pendingConfirmation == nil,
              overlapsGlobalPoint(point, padding: 36),
              let panel, panel.isVisible else {
            return await body()
        }
        isTemporarilyDodged = true
        panel.ignoresMouseEvents = true
        panel.orderOut(nil)
        CATransaction.flush()
        try? await Task.sleep(nanoseconds: 25_000_000)
        defer {
            self.isTemporarilyDodged = false
            panel.ignoresMouseEvents = false
            if self.isActiveState(appState: AppState.shared) {
                panel.orderFrontRegardless()
            }
        }
        return await body()
    }

    public func hide() {
        visibilityToken &+= 1
        hideDebounceTask?.cancel()
        hideDebounceTask = nil
        presentTask?.cancel()
        presentTask = nil
        isTemporarilyDodged = false
        visibilityState.isPresented = false
        visibilityState.isVisible = false
        panel?.orderOut(nil)
        AccessibilityEngine.setConfirmationCardVisible(false)
    }

    /// Everything that shows the full pill (or the undo chip, guide bar or confirm card).
    private func hasPillContent(appState: AppState) -> Bool {
        Self.hasBlockingPillContent(
            phase: appState.phase,
            hasPendingConfirmation: appState.pendingConfirmation != nil,
            isScreenRecording: appState.isScreenRecording,
            recordingCountdown: appState.screenRecordingCountdown,
            canUndoLastTask: appState.canUndoLastTask,
            errorPillLabel: appState.errorPillLabel,
            pausedByUserTakeover: appState.pausedByUserTakeover,
            isGuideActive: GuideModeController.shared.isActive
        )
    }

    private func isOpenMicIndicatorOnly(appState: AppState) -> Bool {
        Self.showsOpenMicIndicator(
            phase: appState.phase,
            isSessionAwake: appState.isSessionAwake,
            isListeningEnabled: appState.isLiveMode,
            isPausedForLock: appState.isListeningPausedForLock,
            hasOtherPillContent: hasPillContent(appState: appState)
        )
    }

    private func isActiveState(appState: AppState) -> Bool {
        hasPillContent(appState: appState) || isOpenMicIndicatorOnly(appState: appState)
    }

    private func desiredPanelHeight(for appState: AppState) -> CGFloat {
        if appState.pendingConfirmation != nil {
            return 288
        }
        if appState.backgroundPiPThumbnail != nil {
            return 268
        }
        if GuideModeController.shared.isActive {
            return 146
        }
        let isUndoChipOnly = Self.showsUndoChipOnly(
            phase: appState.phase,
            canUndoLastTask: appState.canUndoLastTask,
            hasPendingConfirmation: appState.pendingConfirmation != nil,
            isScreenRecording: appState.isScreenRecording,
            recordingCountdown: appState.screenRecordingCountdown,
            isGuideActive: GuideModeController.shared.isActive,
            errorPillLabel: appState.errorPillLabel,
            pausedByUserTakeover: appState.pausedByUserTakeover
        )
        // Keep the orb and label inside the same bounds through both directions.
        if appState.isLiveMode { return 104 }
        if isUndoChipOnly || isOpenMicIndicatorOnly(appState: appState) {
            return 74
        }
        return 128
    }

    // MARK: - Dragging the pill to another slot along the top edge

    /// Follows the pointer horizontally while the pill is dragged.
    func continueDrag() {
        guard let panel, let screenFrame = pinnedScreenFrame ?? NSScreen.main?.frame else { return }
        let mouseX = NSEvent.mouseLocation.x
        let minX = screenFrame.minX + 4
        let maxX = screenFrame.maxX - panelWidth - 4
        let originX = min(max(mouseX - panelWidth / 2.0, minX), max(minX, maxX))
        dragOriginX = originX
        panel.setFrameOrigin(NSPoint(x: originX, y: panel.frame.origin.y))
    }

    /// Snaps the pill to the nearest slot (left, center or right) and remembers it.
    func finishDrag(appState: AppState) {
        defer {
            dragOriginX = nil
            sync(appState: appState)
        }
        guard let panel, let screenFrame = pinnedScreenFrame ?? NSScreen.main?.frame else { return }
        let slot = Self.placement(forCenterX: panel.frame.midX, screenFrame: screenFrame)
        if appState.statusPillPlacement != slot {
            appState.statusPillPlacement = slot
        }
    }

    private func sync(appState: AppState) {
        let shouldShow = isActiveState(appState: appState)
        guard shouldShow else {
            pinnedScreenFrame = nil
            AccessibilityEngine.setConfirmationCardVisible(false)
            presentTask?.cancel()
            presentTask = nil
            guard let panel, panel.isVisible else {
                hideDebounceTask?.cancel()
                hideDebounceTask = nil
                if visibilityState.isPresented { visibilityState.isPresented = false }
                if visibilityState.isVisible { visibilityState.isVisible = false }
                return
            }
            // Don't reset an already-running hide fade when unrelated Combine publishers tick.
            guard hideDebounceTask == nil else { return }
            visibilityToken &+= 1
            let token = visibilityToken
            // Smooth 220 ms hide debounce prevents brief phase handoffs from blinking the status pill off mid-task,
            // followed by a 160 ms fade-out before releasing the window.
            hideDebounceTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 220_000_000)
                guard !Task.isCancelled, let self, self.visibilityToken == token else { return }
                guard !self.isActiveState(appState: appState) else {
                    self.hideDebounceTask = nil
                    return
                }
                let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                self.visibilityState.isPresented = false
                if !reduceMotion {
                    try? await Task.sleep(nanoseconds: 160_000_000)
                    guard !Task.isCancelled, self.visibilityToken == token else { return }
                    guard !self.isActiveState(appState: appState) else {
                        self.hideDebounceTask = nil
                        return
                    }
                }
                self.hideDebounceTask = nil
                self.visibilityState.isVisible = false
                self.panel?.orderOut(nil)
                AccessibilityEngine.setConfirmationCardVisible(false)
            }
            return
        }

        // A synchronous wake is followed by published changes in this run loop.
        // Never cancel the first presentation frame for a redundant active update.
        if hideDebounceTask != nil {
            visibilityToken &+= 1
            hideDebounceTask?.cancel()
            hideDebounceTask = nil
        }

        // Show the pill on the display in use (the one under the pointer when it appears), then keep
        // it there until it hides, so activating an app on another monitor never teleports it mid-task.
        if pinnedScreenFrame == nil || !NSScreen.screens.contains(where: { $0.frame == pinnedScreenFrame }) {
            pinnedScreenFrame = Self.screenFrameInUse(
                mouseLocation: NSEvent.mouseLocation,
                screenFrames: NSScreen.screens.map(\.frame)
            )
        }
        let screen = NSScreen.screens.first(where: { $0.frame == pinnedScreenFrame }) ?? NSScreen.screens.first ?? NSScreen.main
        guard let screen else {
            syncConfirmationCardAccessibility(appState: appState, panelFrame: nil)
            return
        }

        let targetHeight = desiredPanelHeight(for: appState)
        let notchTop = max(screen.safeAreaInsets.top, 24)
        let originX = dragOriginX ?? Self.panelOriginX(
            placement: appState.statusPillPlacement,
            screenFrame: screen.frame,
            panelWidth: panelWidth
        )
        let originY = screen.frame.maxY - notchTop - targetHeight - 2
        let frame = NSRect(x: originX, y: originY, width: panelWidth, height: targetHeight)

        let existing = ensurePanelCreated(appState: appState, initialFrame: frame)
        existing.sharingType = appState.stealthOnScreenShare ? .none : .readOnly
        if !visibilityState.isVisible {
            visibilityState.isVisible = true
        }
        if existing.frame != frame {
            existing.setFrame(frame, display: true)
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !existing.isVisible && !isTemporarilyDodged {
            presentTask?.cancel()
            presentTask = nil
            visibilityToken &+= 1
            let token = visibilityToken
            if reduceMotion {
                visibilityState.isPresented = true
                existing.orderFrontRegardless()
            } else {
                var snap = Transaction(animation: nil)
                snap.disablesAnimations = true
                withTransaction(snap) {
                    visibilityState.isPresented = false
                }
                existing.orderFrontRegardless()
                presentTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 16_000_000)
                    guard !Task.isCancelled, let self, self.visibilityToken == token, self.visibilityState.isVisible else { return }
                    self.presentTask = nil
                    self.visibilityState.isPresented = true
                }
            }
        } else if !visibilityState.isPresented && presentTask == nil {
            visibilityState.isPresented = true
        }
        syncConfirmationCardAccessibility(appState: appState, panelFrame: existing.frame)
    }

    @discardableResult
    private func ensurePanelCreated(appState: AppState, initialFrame: NSRect? = nil) -> StatusPillPanel {
        if let existing = panel { return existing }
        let defaultHeight: CGFloat = 128
        let frame: NSRect
        if let initialFrame {
            frame = initialFrame
        } else if let screen = NSScreen.screens.first ?? NSScreen.main {
            let notchTop = max(screen.safeAreaInsets.top, 24)
            frame = NSRect(
                x: screen.frame.midX - panelWidth / 2.0,
                y: screen.frame.maxY - notchTop - defaultHeight - 2,
                width: panelWidth,
                height: defaultHeight
            )
        } else {
            frame = NSRect(x: 0, y: 0, width: panelWidth, height: defaultHeight)
        }

        let p = StatusPillPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        p.appearance = NSAppearance(named: .darkAqua)
        p.sharingType = appState.stealthOnScreenShare ? .none : .readOnly
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.isReleasedWhenClosed = false

        let host = NSHostingView(
            rootView: SkydiveStatusWidgetView(
                appState: appState,
                visibility: visibilityState,
                guideController: GuideModeController.shared
            )
        )
        host.frame = NSRect(origin: .zero, size: frame.size)
        host.autoresizingMask = [.width, .height]
        p.contentView = host
        self.panel = p
        return p
    }
}

// MARK: - Frosted Dark Glass Backdrop

private struct DarkGlassPillBackdrop: NSViewRepresentable {
    var cornerRadius: CGFloat = 20
    var isActive: Bool = true

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.appearance = NSAppearance(named: .darkAqua)
        v.blendingMode = .behindWindow
        v.state = isActive ? .active : .inactive
        v.wantsLayer = true
        v.layer?.cornerRadius = cornerRadius
        v.layer?.masksToBounds = true
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.state = isActive ? .active : .inactive
        nsView.layer?.cornerRadius = cornerRadius
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSVisualEffectView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }
}

struct MindsurfCloud: View {
    let size: CGFloat
    var lift: CGFloat = 0
    var body: some View {
        ZStack {
            // The back arc passes behind the left lobe. Its tangent meets the
            // front ribbon at the turn so neither edge jumps during a voice pulse.
            Path { p in
                func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * size, y: y * size) }
                p.move(to: pt(0.38, 0.21))
                p.addCurve(to: pt(-0.048, 0.57), control1: pt(0.17, 0.22), control2: pt(-0.048, 0.37))
                p.addLine(to: pt(0.013, 0.57))
                p.addCurve(to: pt(0.38, 0.21), control1: pt(0.013, 0.42), control2: pt(0.19, 0.24))
                p.closeSubpath()
            }
            .fill(LinearGradient(colors: [Color(red: 0.06, green: 0.52, blue: 0.37),
                                          Color(red: 0.14, green: 0.75, blue: 0.55)],
                                 startPoint: UnitPoint(x: 0, y: 0.27), endPoint: UnitPoint(x: 0, y: 0.55)))
            .frame(width: size, height: size * 0.84)
            .offset(x: size * 0.019 * lift, y: -size * 0.027 * lift)
            Capsule().fill(LinearGradient(colors: [.mint, Color(red: 0.02, green: 0.55, blue: 0.39)], startPoint: .top, endPoint: .bottom))
                .frame(width: size * 0.91, height: size * 0.39).offset(y: size * 0.11)
            puff(0.47, -0.25, 0.06 - lift * 0.07)
            puff(0.62, -0.02, -0.065 - lift * 0.11)
            puff(0.49, 0.24, 0.04 + lift * 0.035)
            // One translucent ribbon cut into the lit face of the cloud.
            // The two curves converge at a point, so the tail has no separate shaft.
            current
                .fill(LinearGradient(stops: [
                    .init(color: Color(red: 0.14, green: 0.75, blue: 0.55), location: 0.18),
                    .init(color: Color(red: 0.44, green: 1, blue: 0.77).opacity(0.81), location: 0.43),
                    .init(color: Color(red: 0.76, green: 1, blue: 0.87).opacity(0.96), location: 1)
                ], startPoint: UnitPoint(x: 0, y: 0.68), endPoint: UnitPoint(x: 0.8, y: 0.29)))
                .shadow(color: Color(red: 0.01, green: 0.41, blue: 0.24).opacity(0.42),
                        radius: size * 0.027, y: size * 0.018)
                .frame(width: size, height: size * 0.84)
                .offset(x: size * 0.019 * lift, y: -size * 0.027 * lift)
        }.frame(width: size, height: size * 0.84).accessibilityHidden(true)
    }

    private var current: Path {
        Path { path in
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: size*x, y: size*y) }
            path.move(to: point(0.013, 0.568))
            path.addCurve(to: point(0.566, 0.443), control1: point(0.013, 0.773), control2: point(0.388, 0.672))
            path.addQuadCurve(to: point(0.445, 0.404), control: point(0.492, 0.43))
            path.addQuadCurve(to: point(0.451, 0.38), control: point(0.423, 0.391))
            path.addQuadCurve(to: point(0.765, 0.262), control: point(0.62, 0.335))
            path.addQuadCurve(to: point(0.79, 0.28), control: point(0.797, 0.244))
            path.addQuadCurve(to: point(0.703, 0.576), control: point(0.764, 0.424))
            path.addQuadCurve(to: point(0.676, 0.575), control: point(0.688, 0.605))
            path.addLine(to: point(0.632, 0.493))
            path.addCurve(to: point(-0.048, 0.568), control1: point(0.409, 0.81), control2: point(-0.048, 0.877))
            path.closeSubpath()
        }
    }

    private func puff(_ d: CGFloat, _ x: CGFloat, _ y: CGFloat) -> some View {
        Circle().fill(RadialGradient(colors: [Color(red: 0.93, green: 1, blue: 0.96),
            Color(red: 0.53, green: 0.99, blue: 0.76), Color(red: 0.11, green: 0.78, blue: 0.53),
            Color(red: 0.01, green: 0.50, blue: 0.38)], center: UnitPoint(x: 0.36, y: 0.13),
            startRadius: 0, endRadius: size * d * 0.92))
            .frame(width: size * d, height: size * d).offset(x: size * x, y: size * y)
    }
}

private struct VoiceCloud: View {
    @ObservedObject private var meter = VoiceMeterState.shared
    @Environment(\.accessibilityReduceMotion) private var reduced
    let phase: JarvisPhase
    let size: CGFloat
    @State private var drift = false
    var body: some View {
        let working = phase == .thinking || phase == .acting
        let level = reduced ? 0 : (phase == .listening ? min(1, CGFloat(meter.level) * 2) : 0)
        MindsurfCloud(size: size, lift: working && drift ? 0.82 : level)
            .rotationEffect(.degrees(working && drift ? -7 : 0))
            .animation(reduced ? nil : .easeOut(duration: 0.105), value: level)
            .task(id: working && !reduced) {
                drift = false
                guard working && !reduced else { return }
                while !Task.isCancelled {
                    withAnimation(.easeInOut(duration: 0.78)) { drift.toggle() }
                    try? await Task.sleep(for: .milliseconds(800))
                }
            }
    }
}

/// 1.5 pt bottom hairline progress bar that pauses cleanly at 0% CPU when hovered or hidden.
private struct DrainingHairlineBar: View {
    let startedAt: Date?
    let duration: Double
    let isPaused: Bool
    let color: Color

    @State private var frozenFraction: CGFloat? = nil

    private func fraction(at now: Date) -> CGFloat {
        guard let startedAt, duration > 0 else { return 0 }
        let elapsed = now.timeIntervalSince(startedAt)
        let rem = 1.0 - (elapsed / duration)
        return CGFloat(min(1.0, max(0.0, rem)))
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: isPaused || startedAt == nil)) { context in
            let f = isPaused ? (frozenFraction ?? fraction(at: context.date)) : fraction(at: context.date)
            GeometryReader { geo in
                Rectangle()
                    .fill(color)
                    .frame(width: geo.size.width * f, height: 1.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(height: 1.5)
        .allowsHitTesting(false)
        .onChange(of: isPaused) { _, paused in
            frozenFraction = paused ? fraction(at: Date()) : nil
        }
        .onChange(of: startedAt) { _, _ in
            if isPaused {
                frozenFraction = fraction(at: Date())
            }
        }
    }
}

// MARK: - Skydive-Inspired Organic Orb + Narrating Dark Pill + Mini-PiP + Confirm + Undo

/// Both halves follow the same interruptible spring. The badge recedes
/// toward the orb while the full-size controls unfold below the notch.
struct ListeningHandoff: AnimatableModifier {
    nonisolated var progress: CGFloat
    let compact: Bool

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    nonisolated var visibility: Double {
        let t = Double(min(1, max(0, progress)))
        return compact ? max(0, 4 * t - 3) : min(1, 1.45 * t)
    }

    func body(content: Content) -> some View {
        let t = min(1, max(0, progress))
        let scale = compact ? 0.76 + 0.24 * t : 0.69 + 0.31 * t
        content
            .compositingGroup()
            .scaleEffect(scale, anchor: .top)
            .offset(y: (compact ? 6 : -6) * (1 - t))
            .opacity(visibility)
    }

    static func transition(compact: Bool) -> AnyTransition {
        .modifier(active: Self(progress: 0, compact: compact),
                  identity: Self(progress: 1, compact: compact))
    }
}

struct SkydiveStatusWidgetView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var visibility: StatusPillVisibilityState
    @ObservedObject var guideController: GuideModeController
    @State private var isHoveringStop: Bool = false
    @State private var confirmArmedAt: Date? = nil
    @State private var confirmReady: Bool = false

    private var isUndoChipOnly: Bool {
        StatusPillController.showsUndoChipOnly(
            phase: appState.phase,
            canUndoLastTask: appState.canUndoLastTask,
            hasPendingConfirmation: appState.pendingConfirmation != nil,
            isScreenRecording: appState.isScreenRecording,
            recordingCountdown: appState.screenRecordingCountdown,
            isGuideActive: guideController.isActive,
            errorPillLabel: appState.errorPillLabel,
            pausedByUserTakeover: appState.pausedByUserTakeover
        )
    }

    private var statusTitle: String {
        StatusPillController.resolvedStatusTitle(
            phase: appState.phase,
            liveStatusText: appState.liveStatusText,
            isScreenRecording: appState.isScreenRecording,
            recordingCountdown: appState.screenRecordingCountdown,
            isGuideActive: guideController.isActive,
            guideProgressLabel: guideController.stepProgressLabel,
            liveStatusTarget: appState.liveStatusTarget,
            errorLabel: appState.errorPillLabel
        )
    }

    /// The pill is showing a recent failure rather than live activity.
    private var isErrorState: Bool {
        appState.errorPillLabel != nil && (appState.phase == .error || appState.phase == .sleeping)
    }

    private var hasExpandedContent: Bool {
        StatusPillController.hasBlockingPillContent(
            phase: appState.phase,
            hasPendingConfirmation: appState.pendingConfirmation != nil,
            isScreenRecording: appState.isScreenRecording,
            recordingCountdown: appState.screenRecordingCountdown,
            canUndoLastTask: appState.canUndoLastTask,
            errorPillLabel: appState.errorPillLabel,
            pausedByUserTakeover: appState.pausedByUserTakeover,
            isGuideActive: guideController.isActive
        )
    }

    /// Hover text for the pill: what Mindsurf heard, when that is recent, else the steering hint.
    private var pillHoverText: String {
        if isErrorState {
            return appState.lastErrorSummary ?? "Something went wrong. Click for details."
        }
        if let heard = appState.recentHeardCommand() {
            return "Heard: \"\(heard)\""
        }
        if appState.phase == .thinking || appState.phase == .acting {
            return "Click to steer Mindsurf. Drag to move the pill."
        }
        return "Drag to move the pill to the left, center or right"
    }

    private func isConfirmationCooldownElapsed() -> Bool {
        guard let armedAt = confirmArmedAt else { return false }
        let now = Date()
        if let gateStarted = SafetyGate.shared.confirmationStartedAt,
           now.timeIntervalSince(gateStarted) < 0.30 {
            return false
        }
        return now.timeIntervalSince(armedAt) >= 0.30
    }

    var body: some View {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let expanded = hasExpandedContent
        let compact = StatusPillController.showsOpenMicIndicator(
            phase: appState.phase, isSessionAwake: appState.isSessionAwake,
            isListeningEnabled: appState.isLiveMode,
            isPausedForLock: appState.isListeningPausedForLock, hasOtherPillContent: expanded)
        let undo = isUndoChipOnly
        let animate = !reduceMotion && appState.pendingConfirmation == nil
        ZStack(alignment: .top) {
            if undo {
                undoChip
                    .transition(ListeningHandoff.transition(compact: true))
            } else if compact || expanded {
                content(compact: compact)
            }
        }
        // This panel stays presented between utterances. Animate only the change
        // of shape, without waiting on a timer or recreating the window.
        .animation(animate ? .smooth(duration: 0.26) : nil, value: compact || undo)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .opacity(visibility.isPresented ? 1.0 : 0.0)
        .scaleEffect(visibility.isPresented ? 1.0 : 0.88, anchor: .top)
        .offset(y: visibility.isPresented ? 0 : -12)
        .animation(
            reduceMotion
                ? nil
                : (visibility.isPresented
                   ? .spring(response: 0.28, dampingFraction: 0.82)
                   : .easeOut(duration: 0.16)),
            value: visibility.isPresented
        )
        .task(id: appState.pendingConfirmation) {
            guard appState.pendingConfirmation != nil else {
                confirmArmedAt = nil
                confirmReady = false
                return
            }
            confirmArmedAt = Date()
            confirmReady = false
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            confirmReady = true
        }
    }

    var expandedContent: some View { content(compact: false) }
    var openMicIndicator: some View { content(compact: true) }

    @ViewBuilder private func content(compact: Bool) -> some View {
        VStack(spacing: 3) {
            if let pending = appState.pendingConfirmation {
                confirmPill(pending)
            } else if guideController.isActive && appState.phase == .sleeping {
                guideModePill
            } else {
                statusPill(compact: compact)
            }

            // 3. C13: Clickable Background Browser Mini-PiP tucked cleanly beneath the pill
            if appState.pendingConfirmation == nil,
               let thumbData = appState.backgroundPiPThumbnail,
               let nsImage = NSImage(data: thumbData) {
                backgroundPiPCard(image: nsImage, title: appState.backgroundPiPTabTitle, tabID: appState.backgroundPiPTabID)
            }
        }
    }

    private func statusPill(compact: Bool) -> some View {
        let isRecActive = appState.isScreenRecording || (appState.screenRecordingCountdown ?? 0) > 0
        let canSteer = (appState.phase == .thinking || appState.phase == .acting)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let label = compact ? (appState.isOpenMicHeldForMedia ? "Live · Media" : "Live") : statusTitle
        return HStack(spacing: 7) {
            VoiceCloud(phase: appState.phase, size: compact ? 23 : 34)
            Rectangle().fill(Color.white.opacity(0.28)).frame(width: 1, height: compact ? 14 : 19)
            HStack(spacing: 8) {
                if isRecActive {
                    Circle()
                        .fill(Color(red: 1.0, green: 0.30, blue: 0.30))
                        .frame(width: 7, height: 7)
                }

                Text(label)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: label)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if compact { WakeAndSTTManager.shared.toggleLiveMode() } else if isErrorState {
                    PopoverMetricsState.shared.onRequestOpenSettingsPopover?()
                } else if canSteer {
                    NotchCommandBarController.shared.show()
                }
            }
            // Drag along the top edge to park the pill left, center or right.
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { _ in StatusPillController.shared.continueDrag() }
                    .onEnded { _ in StatusPillController.shared.finishDrag(appState: appState) }
            )
            .help(compact ? "End Live" : pillHoverText)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Mindsurf status: \(label)")

            if compact {
                Button { WakeAndSTTManager.shared.toggleLiveMode() } label: {
                    Image(systemName: "mic.fill").foregroundStyle(Color.mint).frame(width: 19, height: 24)
                }.buttonStyle(.plain).help("End Live").accessibilityLabel("End Live")
            } else {
            PauseResumeButton(appState: appState)

            if isErrorState {
                Button {
                    appState.errorPillLabel = nil
                    if appState.phase == .error {
                        appState.phase = .sleeping
                    }
                    StatusPillController.shared.syncNow(appState: appState)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.86))
                        .frame(width: 19, height: 19)
                        .background(Color.white.opacity(0.16), in: Circle())
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss error")
                .help("Dismiss")
            } else {
            Button {
                if isRecActive && !JarvisOrchestrator.shared.hasRunningTask {
                    Task { await ScreenRecorderEngine.shared.stopRecording() }
                } else {
                    JarvisOrchestrator.shared.emergencyStop(reason: "Stopped via status pill.")
                }
            } label: {
                ZStack {
                    Circle()
                        .fill(isHoveringStop ? Color.white : Color.white.opacity(0.94))
                        .frame(width: 19, height: 19)
                    RoundedRectangle(cornerRadius: 2.0, style: .continuous)
                        .fill(Color(red: 0.08, green: 0.09, blue: 0.12))
                        .frame(width: 7, height: 7)
                }
                // 28×28 hit target per HIG Accessibility (macOS default); visual stays 19 pt.
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in isHoveringStop = hovering }
            .accessibilityLabel(isRecActive ? "Stop screen recording" : "Stop Mindsurf immediately")
            .help(isRecActive ? "Stop screen recording" : "Stop Mindsurf immediately")
            }
        }
        }
        .padding(.leading, 11)
        .padding(.trailing, 8)
        .frame(minWidth: compact ? 98 : 156, minHeight: compact ? 34 : 44)
        .background(Capsule().fill(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.065)],
                                                  startPoint: .top, endPoint: .bottom)))
        .overlay(Capsule().strokeBorder(appState.steeringNotedFlash ? Color.mint : Color.white.opacity(0.2), lineWidth: 1))
        .shadow(color: .black.opacity(0.23), radius: 8, y: 3)
        .frame(maxWidth: appState.pausedByUserTakeover ? 336 : 270)
    }

    private var guideModePill: some View {
        HStack(spacing: 8) {
            Text("Step \(guideController.stepProgressLabel)")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color(red: 0.39, green: 0.70, blue: 1.0))

            Button {
                guideController.advanceStep()
            } label: {
                Text("Next")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3.5)
                    .background(Color.white, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next guide step")

            Button {
                // "Done" means the user is finished: it gets the done chime, not the failure one.
                guideController.stop(completed: false, dismissedByUser: true)
            } label: {
                Text("Done")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.86))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3.5)
                    .background(Color.white.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("End guide")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background {
            if #available(macOS 26.0, *) {
                MindsurfGlass.darkBackdrop(in: Capsule())
            } else {
                ZStack {
                    DarkGlassPillBackdrop(cornerRadius: 18, isActive: visibility.isVisible)
                    Capsule()
                        .fill(Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.88))
                    Capsule()
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8)
                }
            }
        }
        .shadow(color: Color.black.opacity(0.28), radius: 14, y: 5)
    }

    private var undoChip: some View {
        Button {
            JarvisOrchestrator.shared.undoLastTask()
        } label: {
            HStack(spacing: 6) {
                Text("↩ Undo")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.white)
                if !appState.lastTaskUndoSummary.isEmpty {
                    Text("·")
                        .foregroundStyle(Color.white.opacity(0.45))
                    Text(appState.lastTaskUndoSummary)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.72))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background {
                if #available(macOS 26.0, *) {
                    MindsurfGlass.darkBackdrop(in: Capsule())
                } else {
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .environment(\.colorScheme, .dark)
                        .overlay(
                            Capsule()
                                .fill(MindsurfGlass.darkTint.opacity(MindsurfGlass.legacyScrimOpacity))
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8)
                        )
                }
            }
            .overlay(alignment: .bottom) {
                DrainingHairlineBar(
                    startedAt: appState.undoChipStartedAt,
                    duration: appState.undoChipDuration,
                    isPaused: appState.isUndoHoverPaused || !visibility.isVisible,
                    color: Color.white.opacity(0.55)
                )
            }
            .clipShape(Capsule())
            .shadow(color: Color.black.opacity(0.28), radius: 12, y: 4)
            .frame(maxWidth: 280)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            appState.setUndoHoverPaused(hovering)
        }
        .help("Rewind Mindsurf's last reversible actions")
        .accessibilityLabel(appState.lastTaskUndoSummary.isEmpty ? "Undo last task" : "Undo: \(appState.lastTaskUndoSummary)")
    }

    private func backgroundPiPCard(image: NSImage, title: String, tabID: String?) -> some View {
        Button {
            if let tabID {
                let port = AppState.shared.cdpPort
                Task {
                    await SystemToolsEngine.shared.cdpFocusTab(port: port, tabID: tabID)
                }
            }
        } label: {
            VStack(spacing: 0) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color(red: 0.36, green: 0.88, blue: 0.54))
                        .frame(width: 6, height: 6)
                    Text(title.isEmpty ? "Background Tab" : title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer()
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.6))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.black)

                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 192, height: 100)
                    .clipped()
            }
            .frame(width: 192)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.8)
            )
            .shadow(color: Color.black.opacity(0.34), radius: 14, y: 6)
        }
        .buttonStyle(.plain)
        .help("Click to focus background browser tab")
        .accessibilityLabel("Background browser tab\(title.isEmpty ? "" : ": \(title)"). Focus it")
    }

    private func confirmPill(_ pending: PendingConfirmation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            confirmHeader(pending)

            commandPreviewBox(pending)

            Rectangle()
                .fill(Color.white.opacity(0.09))
                .frame(height: 0.7)

            confirmActionButtons(pending)

            // Keyboard and voice alternatives to clicking. (Was 10 pt at 42% white, about 4:1 contrast.)
            Text(appState.requireVoiceConfirmation
                 ? "⌃⌥↩ confirm · ⌃⌥⎋ cancel · or say \"confirm\" or \"cancel\""
                 : "⌃⌥↩ confirm · ⌃⌥⎋ cancel")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.68))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.top, -5)
                .accessibilityLabel(appState.requireVoiceConfirmation
                    ? "Press Control Option Return to confirm, Control Option Escape to cancel, or say confirm or cancel"
                    : "Press Control Option Return to confirm, or Control Option Escape to cancel")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 344)
        .background {
            confirmCardBackground()
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: Color.black.opacity(0.44), radius: 24, y: 10)
        // Accessibility: this is the app's safety-critical surface, so it must be visible to
        // VoiceOver (the panel itself is non-activating) and announced when it appears.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel("Confirmation required. \(pending.summary)")
        .onAppear {
            Self.postVoiceOverAnnouncement("Mindsurf needs confirmation: \(pending.summary)")
        }
        .onChange(of: pending.summary) { _, newValue in
            Self.postVoiceOverAnnouncement("Mindsurf needs confirmation: \(newValue)")
        }
    }

    /// Asks VoiceOver to speak `message` via the public AppKit announcement API
    /// (`NSAccessibilityAnnouncementRequestedNotification`, macOS 10.7+). The confirmation
    /// card lives in a non-activating panel, so a spoken announcement is the only way an
    /// assistive user learns a destructive action is awaiting them.
    private static func postVoiceOverAnnouncement(_ message: String) {
        guard let app = NSApp else { return }
        NSAccessibility.post(
            element: app,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSNumber(value: NSAccessibilityPriorityLevel.high.rawValue)
            ]
        )
    }

    /// Shield badge + summary/reason header of the confirmation card.
    @ViewBuilder
    private func confirmHeader(_ pending: PendingConfirmation) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color(red: 1.0, green: 0.74, blue: 0.30).opacity(0.16))
                    .frame(width: 28, height: 28)
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.36))
            }
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2.5) {
                Text(pending.summary)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                if !pending.reason.isEmpty {
                    Text(pending.reason)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.68))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// Monospaced preview of the command awaiting confirmation.
    @ViewBuilder
    private func commandPreviewBox(_ pending: PendingConfirmation) -> some View {
        if !pending.commandPreview.isEmpty {
            Text(pending.commandPreview)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.86))
                .lineLimit(2)
                .truncationMode(.tail)
                .accessibilityLabel("Command to run: \(pending.commandPreview)")
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.7)
                        )
                )
        }
    }

    /// Cancel / This-session / Confirm triage row, extracted so the compiler type-checks
    /// it independently of the (large) confirm-card expression.
    @ViewBuilder
    private func confirmActionButtons(_ pending: PendingConfirmation) -> some View {
        HStack(spacing: 6) {
            Button {
                SafetyGate.shared.resolveConfirmation(approved: false)
            } label: {
                Text("Cancel")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.78))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(Color.white.opacity(0.09), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel and do not run")

            Spacer(minLength: 4)

            if pending.allowSessionRemember {
                Button {
                    guard confirmReady && isConfirmationCooldownElapsed() else { return }
                    SafetyGate.shared.resolveConfirmation(approved: true, allowSession: true)
                } label: {
                    Text("This session")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.90))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5.5)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(0.08))
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.7)
                                )
                        )
                }
                .buttonStyle(.plain)
                .opacity(confirmReady ? 1.0 : 0.70)
                .animation(.easeOut(duration: 0.12), value: confirmReady)
                .help("Allow this action for the rest of the session")
                .accessibilityLabel("Approve for the rest of this session")
            }

            Button {
                guard confirmReady && isConfirmationCooldownElapsed() else { return }
                SafetyGate.shared.resolveConfirmation(approved: true)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                    Text("Confirm")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(Color(red: 0.06, green: 0.07, blue: 0.09))
                .padding(.horizontal, 13)
                .padding(.vertical, 5.5)
                .background(Color.white, in: Capsule())
            }
            .buttonStyle(.plain)
            .opacity(confirmReady ? 1.0 : 0.70)
            .animation(.easeOut(duration: 0.12), value: confirmReady)
            .accessibilityLabel("Confirm and run now")
        }
    }

    /// Real Liquid Glass card background on macOS 26+; the painted frosted-dark stack
    /// (hudWindow backdrop + gradient + hairline stroke) below that, unchanged.
    @ViewBuilder
    private func confirmCardBackground() -> some View {
        if #available(macOS 26.0, *) {
            MindsurfGlass.darkBackdrop(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        } else {
            ZStack {
                DarkGlassPillBackdrop(cornerRadius: 20, isActive: visibility.isVisible)
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.09, green: 0.10, blue: 0.13).opacity(0.94),
                                Color(red: 0.05, green: 0.06, blue: 0.08).opacity(0.96)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.22),
                                Color.white.opacity(0.08)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.8
                    )
            }
        }
    }
}

private struct OrbPointerEmblem: View {
    let isListening: Bool
    var level: CGFloat = 0

    var body: some View {
        if isListening {
            HStack(spacing: 2.0) {
                ForEach(0..<3, id: \.self) { idx in
                    let weight: CGFloat = (idx == 1) ? 1.0 : 0.65
                    let baseH: CGFloat = (idx == 1) ? 6.0 : 4.0
                    let h = min(13.0, baseH + level * 9.0 * weight)
                    Capsule()
                        .fill(Color(red: 0.08, green: 0.14, blue: 0.24))
                        .frame(width: 2.3, height: h)
                }
            }
            .animation(
                NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeOut(duration: 0.08),
                value: level
            )
        } else {
            // Sleek tilted Skydive-style pointer triangle inside the luminous blue orb
            Path { p in
                p.move(to: CGPoint(x: 2.5, y: 1.8))
                p.addLine(to: CGPoint(x: 13.4, y: 6.4))
                p.addLine(to: CGPoint(x: 8.6, y: 8.5))
                p.addLine(to: CGPoint(x: 6.2, y: 13.4))
                p.closeSubpath()
            }
            .fill(Color(red: 0.08, green: 0.16, blue: 0.28))
        }
    }
}
