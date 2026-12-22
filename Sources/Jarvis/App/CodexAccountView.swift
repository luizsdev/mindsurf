import SwiftUI

struct CodexAccountView: View {
    @ObservedObject var state: AppState
    @State private var checking = false
    @State private var status = ""
    @State private var check: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("ChatGPT through Codex", systemImage: "person.crop.circle")
                .font(.headline)
            Text("Use your ChatGPT sign-in without an API key. Codex sends requests, app context and any needed screenshots to OpenAI. Your plan limits and Codex model apply.")
                .font(MindsurfPanel.note)
                .foregroundStyle(MindsurfTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(checking ? "Checking…" : (state.codexEnabled ? "Check sign-in" : "Use ChatGPT plan")) {
                    checking = true
                    status = ""
                    check = Task { @MainActor in
                        do {
                            CodexPlanner.shared.disconnect()
                            try await CodexPlanner.shared.warm()
                            guard !Task.isCancelled else { return }
                            state.codexEnabled = true
                            status = "Connected through Codex"
                        } catch {
                            guard !Task.isCancelled else { return }
                            state.codexEnabled = false
                            status = (error as? CodexFailure)?.localizedDescription ?? "Check your Codex installation."
                        }
                        checking = false
                    }
                }
                .buttonStyle(MindsurfButton(primary: true))
                .disabled(checking)
                if state.codexEnabled {
                    Button("Disconnect") {
                        state.codexEnabled = false
                        status = ""
                    }
                    .buttonStyle(MindsurfButton())
                    .disabled(checking)
                }
            }
            if state.codexEnabled {
                MindsurfSegments("Live model", selection: $state.useTerraForLive,
                                 options: [(false, "Account default"), (true, "GPT-6.1 Terra")])
                    .disabled(checking || JarvisOrchestrator.shared.hasRunningTask)
                Text("Applies to Live until you quit Mindsurf. Other requests use your Codex default.")
                    .font(MindsurfPanel.note).foregroundStyle(MindsurfTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(status.isEmpty ? (state.codexEnabled ? "Enabled on this Mac" : "First time? Sign in to Codex with ChatGPT using “codex login” in Terminal.") : status)
                .font(MindsurfPanel.note).foregroundStyle(MindsurfTheme.textSecondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onDisappear { check?.cancel(); checking = false }
    }
}
