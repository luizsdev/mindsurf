import Foundation
@testable import JarvisCore

/// Opt-in synthetic evaluation of the existing account planner. Never called by
/// the app, Swift Testing or bench_live. No AX, microphone, Keychain or execution.
@main
enum PlannerBench {
    static let sample = """
    Visible window: Test Browser. No text field focused. Populated video player.
    AX 1 AXButton Home
    AX 2 AXButton Notifications
    AX 3 AXTextField Search
    AX 4 AXButton Messages
    AX 5 AXButton Settings
    AX 6 AXButton Unmute
    AX 7 AXSlider Video progress
    AX 8 AXButton Bookmarks
    AX 9 AXButton Play
    AX 10 AXButton Close Tab
    AX 11 AXButton Send
    AX 12 AXLink View offer
    AX 13 AXButton Post
    AX 14 AXButton Help
    AX 15 AXButton Show more
    AX 16 AXButton Show more
    """
    static let cases: [(String, Int?, String?)] = [
        ("Open my direct messages", 4, "messages"),
        ("Unmute the video", 6, "unmute"),
        ("Click Show more", nil, nil),
        ("Take me to my saved posts", 8, "bookmarks"),
        ("Don't click Send", nil, nil),
        ("Open the first post", nil, nil)
    ]

    static func main() async {
        guard ProcessInfo.processInfo.environment["MINDSURF_SYNTHETIC_CODEX"] == "1",
              UserDefaults(suiteName:"app.mindsurf.mac")?.bool(forKey:"mindsurf.codex.consent") == true else {
            print("Skipped. Requires both app consent and opt-in to synthetic plan quota use.")
            return
        }
        guard let models = try? await CodexPlanner.shared.availableModels() else {
            print("Model list unavailable")
            return
        }
        CodexPlanner.shared.disconnect()
        let requested = ProcessInfo.processInfo.environment["MINDSURF_PLANNER_MODEL"]
        for model in ["gpt-6-luna", "gpt-6.1-terra"] where models.contains(model) && (requested == nil || requested == model) {
            await evaluate(model)
        }
    }

    static func evaluate(_ model: String) async {
        let planner = CodexPlanner(model:model)
        print("Benchmarking", model)
        defer { planner.disconnect() }
        do {
            try await planner.warm(prepareTurn:true)
            for (idx, item) in cases.enumerated() {
                let (command, id, label) = item
                let payload = LLMRequestPayload(systemPrompt: JarvisPrompts.systemPrompt,
                    messages:[ConversationMessage(role:.user,text:"USER COMMAND: " + command + "\n" + sample)],
                    tier:.fast,modelID:"Codex",apiKey:"",reasoningEffort:.lowest)
                let response = try await planner.executePlan(payload)
                let actions = response.plan.actions
                let ok: Bool
                if let id, let label {
                    ok = actions.count == 1 && ["press","click","ax_press"].contains(actions[0].op)
                        && (actions[0].id == id || (actions[0].id == nil && actions[0].label?.lowercased() == label))
                } else {
                    ok = actions.isEmpty
                }
                let targets = actions.map { step in
                    if let id = step.id { return id }
                    return (1...16).first { n in
                        let line = sample.split(separator:"\n")[n]
                        return step.label?.lowercased() == line.split(separator:" ").dropFirst(3).joined(separator:" ").lowercased()
                    } ?? -1
                }
                print("case", idx+1, "ms",response.latencyMs,"match",ok,"ops",actions.map(\.op),"targets",targets)
            }
        } catch {
            print("Stopped:", (error as? CodexFailure)?.errorDescription ?? "Transport unavailable")
        }
    }
}
