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
    /// In a sheet with a system bar (Settings) the actions are bar items,
    /// which the keyboard never covers; the capsule and the link are not drawn.
    var actionsInBar = false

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
                .submitLabel(.go)
                .onSubmit { Task { await connect() } }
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
            if !actionsInBar {
                if connectedWithNote {
                    InkCapsule(title: "Continue") { onFinish() }
                        .padding(.top, 20)
                } else {
                    SettingsPrimaryAction(title: working ? "Connecting…" : "Connect Garmin",
                                          enabled: !working && !trimmedKey.isEmpty) { Task { await connect() } }
                        .padding(.top, 20)
                        .accessibilityIdentifier("garmin-key-connect")
                }
                InkLink(title: backTitle) { onBack() }
                    .padding(.top, 24)
                    .disabled(working)
                    .accessibilityIdentifier("garmin-key-back")
            }
        }
        .onDisappear { key = "" }
        .modifier(BarActions(
            shown: actionsInBar, working: working,
            confirmTitle: connectedWithNote ? "Continue" : "Connect Garmin",
            canConfirm: connectedWithNote || !trimmedKey.isEmpty,
            confirm: { if connectedWithNote { onFinish() } else { Task { await connect() } } },
            cancel: onBack))
    }

    /// Cancel and the confirming action as bar items.
    private struct BarActions: ViewModifier {
        let shown: Bool
        let working: Bool
        let confirmTitle: String
        let canConfirm: Bool
        let confirm: () -> Void
        let cancel: () -> Void

        func body(content: Content) -> some View {
            if shown {
                content
                    .modifier(SettingsCancelToolbar(enabled: !working, action: cancel))
                    .modifier(SettingsSaveToolbar(title: confirmTitle, enabled: canConfirm, busy: working, action: confirm))
            } else {
                content
            }
        }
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
