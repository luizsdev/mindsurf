import SwiftUI

struct CodexAccountView: View {
    @ObservedObject var state: AppState
    @State private var checking = false
    @State private var status = ""
    @State private var check: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("ChatGPT plan", systemImage: "person.crop.circle")
                .font(.headline)
            Text("Codex sends commands, app context and any required screenshots to OpenAI. Uses your plan limits and the CLI’s default model. No API key needed.")
                .font(.caption)
                .foregroundStyle(.secondary)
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
                .buttonStyle(.borderedProminent)
                .disabled(checking)
                if state.codexEnabled {
                    Button("Disconnect") {
                        state.codexEnabled = false
                        status = ""
                    }
                    .disabled(checking)
                }
            }
            Text(status.isEmpty ? (state.codexEnabled ? "Enabled on this Mac" : "First time? Run codex login in Terminal.") : status)
                .font(.caption).foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onDisappear { check?.cancel(); checking = false }
    }
}
