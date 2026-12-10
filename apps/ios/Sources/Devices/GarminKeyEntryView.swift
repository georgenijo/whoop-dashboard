import SwiftUI

/// Pasting a Garmin personal API key: how to get one, a masked field, and the
/// connect button. Used by "What do you wear?" (where success also makes Garmin
/// the main device) and by Settings → Devices. It only draws and collects the
/// key; `submit` does the connecting and answers with what happened.
struct GarminKeyEntryView: View {
    /// Connects with the pasted key. `.finished` closes the screen; `.stay`
    /// keeps it with a note (a bad key, Garmin unreachable).
    let submit: (String) async -> DeviceOnboardingOutcome
    /// "← Choose a different device", or "Cancel" in Settings.
    let backTitle: String
    let onBack: () -> Void
    /// Called when the key is connected and the person is done.
    let onFinish: () -> Void

    @State private var key = ""
    @State private var working = false
    @State private var message: String?
    /// Garmin connected but could not become the main device: offer Continue.
    @State private var connectedWithNote = false

    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Connect your Garmin")
                .typeRole(.pageTitle)
                .foregroundStyle(Theme.Palette.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 8)
            Text(DevicesPresentation.garminKeyInstructions)
                .typeRole(.heroCaption)
                .foregroundStyle(Theme.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            Link(destination: DevicesPresentation.garminKeyURL) {
                HStack(spacing: 6) {
                    Text("Open Garmin’s API key page").typeRole(.link)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 11, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(Theme.Palette.ink)
                .frame(minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("garmin-key-link")
            SecureField("Garmin API key", text: $key)
                .textContentType(.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .typeRole(.rowLabel)
                .foregroundStyle(Theme.Palette.ink)
                .frame(minHeight: 44)
                .disabled(working || connectedWithNote)
                .accessibilityIdentifier("garmin-key-field")
            Divider()
            if let message {
                Text(message)
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                    .accessibilityIdentifier("garmin-key-message")
            }
            if connectedWithNote {
                InkCapsule(title: "Continue") { onFinish() }
                    .padding(.top, 20)
            } else {
                InkCapsule(title: working ? "Connecting…" : "Connect Garmin") { Task { await connect() } }
                    .disabled(working || trimmedKey.isEmpty)
                    .opacity(working || trimmedKey.isEmpty ? 0.4 : 1)
                    .padding(.top, 20)
                    .accessibilityIdentifier("garmin-key-connect")
            }
            InkLink(title: backTitle) { onBack() }
                .padding(.top, 24)
                .disabled(working)
                .accessibilityIdentifier("garmin-key-back")
        }
        .onDisappear { key = "" }
    }

    @MainActor
    private func connect() async {
        guard !working, !trimmedKey.isEmpty else { return }
        working = true
        message = nil
        defer { working = false }
        switch await submit(trimmedKey) {
        case .finished:
            key = ""
            onFinish()
        case .stay(let note, let pending):
            message = note
            if pending { connectedWithNote = true; key = "" }
        }
    }
}
