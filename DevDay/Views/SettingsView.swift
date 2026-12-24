import SwiftUI

struct SettingsView: View {
    @Environment(AppStore.self) private var store

    @State private var githubToken = ""
    @State private var linearToken = ""
    @State private var slackToken = ""
    @State private var stored: [IntegrationKind: Bool] = [:]

    var body: some View {
        Form {
            Section {
                Text("Tokens are stored in your macOS Keychain and only sent to the matching service. Save a token to start refreshing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(IntegrationKind.allCases) { kind in
                tokenSection(for: kind)
            }
        }
        .formStyle(.grouped)
        .frame(width: 580, height: 480)
        .onAppear { loadStoredTokens() }
    }

    @ViewBuilder
    private func tokenSection(for kind: IntegrationKind) -> some View {
        Section {
            HStack(spacing: 8) {
                SecureField(kind.tokenPlaceholder, text: tokenBinding(for: kind))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { saveToken(kind) }

                Button("Save") { saveToken(kind) }
                    .disabled(tokenBinding(for: kind).wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if stored[kind] == true {
                    Button("Clear", role: .destructive) { clearToken(kind) }
                }
            }

            Text(kind.helpText)
                .font(.caption)
                .foregroundStyle(.secondary)

            if store.refreshingProviders.contains(kind) {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Refreshing…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if let error = store.integrationErrors[kind] {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            } else if stored[kind] == true {
                Label("Saved in Keychain", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        } header: {
            Text(kind.title)
        }
    }

    private func tokenBinding(for kind: IntegrationKind) -> Binding<String> {
        switch kind {
        case .github:
            return Binding(get: { githubToken }, set: { githubToken = $0 })
        case .linear:
            return Binding(get: { linearToken }, set: { linearToken = $0 })
        case .slack:
            return Binding(get: { slackToken }, set: { slackToken = $0 })
        }
    }

    private func loadStoredTokens() {
        for kind in IntegrationKind.allCases {
            let token = KeychainStore.token(for: kind.tokenAccount) ?? ""
            setTokenValue(token, for: kind)
            stored[kind] = !token.isEmpty
        }
    }

    private func setTokenValue(_ value: String, for kind: IntegrationKind) {
        switch kind {
        case .github: githubToken = value
        case .linear: linearToken = value
        case .slack: slackToken = value
        }
    }

    private func saveToken(_ kind: IntegrationKind) {
        let token = tokenBinding(for: kind).wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        KeychainStore.setToken(token, for: kind.tokenAccount)
        stored[kind] = true
        store.tokenChanged(for: kind)
    }

    private func clearToken(_ kind: IntegrationKind) {
        KeychainStore.deleteToken(for: kind.tokenAccount)
        setTokenValue("", for: kind)
        stored[kind] = false
        store.tokenRemoved(for: kind)
    }
}
