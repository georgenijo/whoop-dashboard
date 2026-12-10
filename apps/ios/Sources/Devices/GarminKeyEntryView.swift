import SwiftUI

/// Pasting a Garmin personal API key: how to get one, a labelled field with
/// Paste beside it, and the connect action. Used by "What do you wear?"
/// (where success also makes Garmin the main device) and by Settings →
/// Devices. It only draws and collects the key; `submit` does the connecting
/// and answers with what happened.
struct GarminKeyEntryView: View {
    /// Where the step is shown, which decides its pages and its actions.
    enum Style {
        /// A pushed step of "What do you wear?": two pages around iPhone
        /// Duo's hinge (`DevicePages`; the enclosing scroll view carries
        /// `measuresFold()`), the system's Back, and the app's capsule.
        case step
        /// The Settings sheet: the sheet's own pages (`SheetPages`), Cancel
        /// and Connect in the sheet's bar (`SheetActions`), where the
        /// keyboard never covers them, and the field focused on open.
        case sheet(onCancel: () -> Void)
    }

    /// Connects with the pasted key. `.finished` closes the screen; `.stay`
    /// keeps it with a note (a bad key, Garmin unreachable).
    let submit: (String) async -> DeviceOnboardingOutcome
    /// Called when the key is connected and the person is done.
    let onFinish: () -> Void
    var style = Style.step

    @State private var key = ""
    @State private var working = false
    @State private var message: String?
    /// Garmin connected but could not become the main device: offer Continue.
    @State private var connectedWithNote = false
    @FocusState private var keyFocused: Bool

    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canConfirm: Bool { connectedWithNote || !trimmedKey.isEmpty }

    private func confirm() {
        if connectedWithNote { onFinish() } else { Task { await connect() } }
    }

    var body: some View {
        Group {
            switch style {
            case .step:
                DevicePages { head } detail: { form }
            case .sheet(let onCancel):
                SheetPages(spacing: 20, firstLines: (.pageTitle, .sectionLabel)) { head } trailing: { form }
                    .scrollDismissesKeyboard(.interactively)
                    .modifier(PageDrawnTitle(title: "Garmin"))
                    .sheetActions(
                        confirm: .init(title: connectedWithNote ? "Continue" : "Connect",
                                       identifier: "garmin-key-connect", enabled: canConfirm,
                                       busyTitle: working ? "Connecting…" : nil, action: confirm),
                        cancel: .init(title: "Cancel", identifier: "garmin-key-cancel", enabled: !working,
                                      action: onCancel))
                    // Opened to paste a key, so the field is ready for it.
                    .onAppear { keyFocused = true }
            }
        }
        .onDisappear { key = "" }
    }

    /// What this step is, and where the key comes from. Reading only: in a
    /// sheet this page is pinned and takes no touches, so the link to
    /// Garmin's page is with the field.
    private var head: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Your Garmin key")
                .typeRole(.pageTitle)
                .foregroundStyle(Theme.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(DevicesPresentation.garminKeyInstructions)
                .typeRole(.heroCaption)
                .foregroundStyle(Theme.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
    }

    /// The key field, where the key comes from, and the one action.
    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            InsetGroup(title: GarminKeyField.label) {
                HStack(spacing: 8) {
                    SecureField(GarminKeyField.label, text: $key,
                                prompt: Text(GarminKeyField.prompt).foregroundStyle(Theme.Palette.ink2))
                        .textContentType(.password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .typeRole(.value)
                        .foregroundStyle(Theme.Palette.ink)
                        .focused($keyFocused)
                        .submitLabel(.go)
                        .onSubmit { Task { await connect() } }
                        .frame(minHeight: 52)
                        .accessibilityIdentifier("garmin-key-field")
                    PasteButton(payloadType: String.self) { pasted in
                        guard let text = GarminKeyField.pasted(pasted) else { return }
                        key = text
                    }
                    .labelStyle(.titleOnly)
                    .buttonBorderShape(.capsule)
                    .tint(Theme.Palette.ink3)
                    .accessibilityIdentifier("garmin-key-paste")
                }
                .padding(.leading, InsetGroupMetrics.rowInset)
                .padding(.trailing, 10)
                .disabled(working || connectedWithNote)
            }
            Link(destination: DevicesPresentation.garminKeyURL) {
                HStack(spacing: 6) {
                    Text("Open Garmin’s API key page")
                        .typeRole(.link)
                        .multilineTextAlignment(.leading)
                    Image(systemName: "arrow.up.right")
                        .font(Theme.FontStyle.sans(11, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(Theme.Palette.ink)
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .padding(.leading, InsetGroupMetrics.rowInset)
            .padding(.top, 4)
            .accessibilityIdentifier("garmin-key-link")
            if let message {
                Text(message)
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, InsetGroupMetrics.rowInset)
                    .padding(.top, 4)
                    .accessibilityIdentifier("garmin-key-message")
            }
            if case .step = style {
                if connectedWithNote {
                    InkCapsule(title: "Continue") { onFinish() }
                        .padding(.top, 20)
                } else {
                    SettingsPrimaryAction(title: working ? "Connecting…" : "Connect Garmin",
                                          enabled: !working && !trimmedKey.isEmpty) { Task { await connect() } }
                        .padding(.top, 20)
                        .accessibilityIdentifier("garmin-key-connect")
                }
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

/// The key field's words, and what a paste puts in it.
enum GarminKeyField {
    /// The field's visible name, above it.
    static let label = "Garmin API key"
    /// Shown in the empty field.
    static let prompt = "Paste your key"

    /// The key in what was pasted: the first item that isn't blank, without
    /// the spaces and line breaks a copy often carries. Nil when there is none.
    static func pasted(_ items: [String]) -> String? {
        items.lazy
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }
}
