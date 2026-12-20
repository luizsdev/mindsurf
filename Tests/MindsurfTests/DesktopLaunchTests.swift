import Foundation
import Testing
@testable import JarvisCore

extension MindsurfTests {
    @Test func desktopVoiceRequestStaysLocal() throws {
        for input in [
            "Hi, can you open file code?", "Open Claude Code.", "Open cloud code", "Hi, can you open clawed code?",
            "Could you please launch Claude Code?", "Open the Claude Code app, please!",
            "Bring up ClaudeCode", "Hello, open Claude Code."
        ] {
            #expect(VoiceEndpointPolicy.isCompleteInstantCommand(input))
            #expect(OpenMicAddressee.assess(input) == .addressed)
            #expect(WakeAndSTTManager.shouldSkipCloudRefine(for: input))
            let request = DesktopLaunch.voiceCommand(input)
            let app = try #require(DesktopLaunch.parse(request))
            #expect(app == .code)
            #expect(app.destination?.absoluteString == "claude://code/new")
            #expect(SafetyGate.evaluateRisk(for: ActionStep(op: "open_app", target: app.rawValue),
                                            webTainted: true, shellCommandsEnabled: false) == nil)
        }
        for phrase in ["open claw desk top", "Open clog desktop.", "open clock desktop"] {
            #expect(DesktopLaunch.parse(phrase) == nil)
            #expect(DesktopLaunch.voiceCommand(phrase) == "open Claude")
            #expect(VoiceEndpointPolicy.isCompleteInstantCommand(phrase))
        }
        #expect(DesktopLaunch.parse("Open Claude") == .claude)
        #expect(DesktopLaunch.parse("Open Claude Desktop") == .claude)
        #expect(DesktopLaunch.parse("Open file code") == nil)
        #expect(DesktopLaunch.parse("open cloud code") == nil)
        #expect(WakeAndSTTManager.extractSpeculativeTarget(from: "open Claude Code please") == nil)
        #expect(WakeAndSTTManager.extractSpeculativeTarget(from: "open Claude Code and look") == nil)
        #expect(JarvisOrchestrator.navigationRequest("Hi, can you open Notes") == "open Notes")
        #expect(JarvisOrchestrator.navigationRequest("Hi, type hello") == "Hi, type hello")
    }

    @Test func desktopRoutingHonorsBoundaries() {
        for phrase in [
            "Don't open Claude Code", "if I say open Claude Code", "open Claude Code in terminal",
            "Open Claude Code and send this", "open Claude Code; open Mail", "Open Claude Code\nthen enter",
            "open Claude Code?folder=/tmp", "open claude.ai", "open the file code",
            "open file code.txt", "open a file called code", "type open file code", "open VS Code",
            "go to Claude", "open Claude Code website", "read Claude Code", "open file code in Finder"
        ] {
            #expect(DesktopLaunch.parse(phrase, speech: true) == nil)
            #expect(DesktopLaunch.voiceCommand(phrase) == phrase)
        }
    }

    @Test func appDiscoveryFiltersAndRespectsPrivacy() async throws {
        let props = try #require(JarvisPrompts.executeBatchJSONSchema["properties"] as? [String: Any])
        let actions = try #require(props["actions"] as? [String: Any])
        let items = try #require(actions["items"] as? [String: Any])
        let fields = try #require(items["properties"] as? [String: Any])
        #expect(fields["kind"] != nil)
        let engine = SystemToolsEngine.shared
        let matches = await engine.installedAppNames(matching: "Calculator", excludedApps: [], privacyOn: true)
        #expect(matches.contains("Calculator"))
        let blocked = await engine.installedAppNames(matching: "Calculator", excludedApps: ["Calculator"], privacyOn: true)
        #expect(!blocked.contains("Calculator"))
        let empty = await engine.installedAppNames(matching: "*", excludedApps: [], privacyOn: true)
        #expect(empty.isEmpty)
        let result = await engine.openApp("Claude Code", excludedAppNames: ["Claude Code"], privacyShieldEnabled: true)
        #expect(!result.ok)
        #expect(result.output.contains("Blocked"))
    }

    @Test func webContextStillProtectsCommands() throws {
        // This is input to the pure evaluator. No process is started.
        let search = ActionStep(op: "shell", command: #"mdfind 'kMDItemFSName == "*code*.app"cd || kMDItemFSName == "file code"cd' | head -25"#)
        let script = ActionStep(op: "applescript", script: "return 1")
        for step in [search, script] {
            let risk = try #require(SafetyGate.evaluateRisk(for: step, webTainted: true))
            #expect(!risk.hardBlocked)
            #expect(!risk.allowSessionRemember)
            #expect(risk.ignoresGlobalToggle)
            for tainted in [false, true] {
                let disabled = try #require(SafetyGate.evaluateRisk(
                    for: step, webTainted: tainted, shellCommandsEnabled: false
                ))
                #expect(disabled.hardBlocked)
                #expect(!disabled.allowSessionRemember)
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["MINDSURF_TEST_CLAUDE_DESKTOP"] == "1"))
    func openEmptyClaudeDesktopCodeWindow() async throws {
        let command = DesktopLaunch.voiceCommand("Hi, can you open file code?")
        let app = try #require(DesktopLaunch.parse(command))
        let engine = SystemToolsEngine.shared
        let matches = await engine.installedAppNames(matching: "Claude", excludedApps: [], privacyOn: true)
        #expect(matches.contains("Claude"))
        #expect(!matches.contains("Claude Code URL Handler"))
        let blocked = await engine.openApp(app.rawValue, excludedAppNames: [DesktopLaunch.bundleID])
        #expect(!blocked.ok)
        let start = ContinuousClock.now
        let result = await engine.openApp(app.rawValue)
        #expect(result.ok)
        print("Claude Desktop launch handoff took \(start.duration(to: .now))")
    }
}
