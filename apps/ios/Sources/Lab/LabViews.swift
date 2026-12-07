import SwiftUI

/// Small "LAB" tag so the lab app is never mistaken for the real one.
struct LabBadge: View {
    var body: some View {
        Text("LAB")
            .font(Theme.FontStyle.mono(11, weight: .semibold))
            .foregroundStyle(Theme.Palette.bg0)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Theme.Palette.accent)
            .clipShape(Capsule())
            .accessibilityLabel("Coach Lab build")
    }
}

/// Settings → "Claude on your computer": where the bridge lives, the pairing
/// key, and a connection check.
struct BridgeSettingsSection: View {
    @Environment(\.chatAPI) private var chatAPI

    @State private var urlText = BridgeSettings.url().absoluteString
    @State private var keyText = ""
    @State private var hasStoredKey = BridgeSettings.pairingKey() != nil
    @State private var isChecking = false
    @State private var outcome: BridgeConnection.Outcome?
    @State private var inputError: String?

    var body: some View {
        VStack(spacing: 0) {
            field(title: "Bridge URL") {
                TextField(BridgeSettings.defaultURL.absoluteString, text: $urlText)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { _ = commit() }
                    .accessibilityIdentifier("bridge-url-field")
            }
            CoachLedgerRule()
            field(title: "Pairing key") {
                SecureField(hasStoredKey ? "Saved in Keychain" : "Paste the key from your computer", text: $keyText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { _ = commit() }
                    .accessibilityIdentifier("bridge-key-field")
            }
            CoachLedgerRule()
            Button {
                Task { await check() }
            } label: {
                HStack(spacing: Theme.Spacing.sm) {
                    LedgerIcon(systemName: "bolt.horizontal", tint: Theme.Palette.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Check connection")
                            .font(Theme.FontStyle.sans(15, weight: .medium))
                            .foregroundStyle(Theme.Palette.accent)
                        if let line = inputError ?? outcome?.message {
                            Text(line)
                                .font(Theme.FontStyle.sans(13))
                                .foregroundStyle(statusColor)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("bridge-status-message")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if isChecking { ProgressView().controlSize(.small).tint(Theme.Palette.fg2) }
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, 10)
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(ChatPressStyle())
            .disabled(isChecking)
            .accessibilityIdentifier("bridge-check-button")
        }
        .coachLedgerOutline()
    }

    private var statusColor: Color {
        if inputError != nil { return Theme.Palette.danger }
        guard let outcome else { return Theme.Palette.fg2 }
        return outcome.isConnected ? Theme.Palette.recovery : Theme.Palette.danger
    }

    private func field<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(Theme.FontStyle.sans(13))
                .foregroundStyle(Theme.Palette.fg2)
            content()
                .font(Theme.FontStyle.mono(14))
                .foregroundStyle(Theme.Palette.fg0)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, 10)
    }

    /// Saves both fields. An empty key field leaves a stored key untouched.
    @discardableResult
    private func commit() -> Bool {
        guard BridgeSettings.saveURL(urlText) else {
            inputError = "That isn't a valid http(s) URL"
            return false
        }
        inputError = nil
        urlText = BridgeSettings.url().absoluteString
        if !keyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard BridgeSettings.savePairingKey(keyText) else {
                inputError = "Couldn't save the pairing key to the Keychain"
                return false
            }
            keyText = ""
            hasStoredKey = true
        }
        return true
    }

    @MainActor
    private func check() async {
        guard commit() else { return }
        isChecking = true
        outcome = nil
        let client = chatAPI ?? BridgeSettings.makeClient()
        outcome = await BridgeConnection.check(client: client)
        isChecking = false
    }
}
