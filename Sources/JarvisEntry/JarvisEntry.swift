import Darwin
import Foundation
import JarvisCore

@main
struct JarvisEntry {
    static func main() {
        if CommandLine.arguments.contains("--mcp") {
            JarvisMCPServer.runStdio()
            exit(0)
        }
        // Headless voice regression report (no mic, no network): see VoiceRegressionHarness.
        if CommandLine.arguments.contains("--voice-regression") {
            exit(VoiceRegressionHarness.runCommandLine(arguments: CommandLine.arguments))
        }
        // Headless / MindsurfTestHost verification harness (scripted turns, never auto-approves confirmations).
        if AgentTestRunner.shouldHandle(arguments: CommandLine.arguments) {
            exit(AgentTestRunner.runCommandLine(arguments: CommandLine.arguments))
        }
        JarvisApp.main()
    }
}
