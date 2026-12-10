import SwiftUI

extension Notification.Name {
    /// The Garmin Connect sign-in changed (connected, reconnected, disconnected).
    static let garminConnectDidChange = Notification.Name("com.georgenijo.coach.garminConnectDidChange")
}

/// Settings → Garmin Connect: sign in so Coach can put planned workouts on the
/// watch. A page, since it takes an email, a password and sometimes a code.
struct GarminConnectPage: View {
    @Environment(\.api) private var api

    var body: some View {
        GarminConnectContent(service: GarminConnectService(api: api))
    }
}

private struct GarminConnectContent: View {
    @State private var model: GarminConnectModel
    @State private var confirmingDisconnect = false
    @FocusState private var focus: Field?

    private enum Field: Hashable { case email, password, code }

    init(service: any GarminConnectServing) {
        _model = State(initialValue: GarminConnectModel(service: service))
    }

    var body: some View {
        SettingsPage(title: "Garmin Connect") {
            connectionGroup
            if let message = model.message {
                SettingsNote(message, color: model.messageIsError ? Theme.Palette.danger : Theme.Palette.ink)
                    .accessibilityIdentifier("garmin-connect-message")
            }
            if model.load == .loaded {
                if model.status == .connected {
                    upcomingGroup
                    SettingsDestructiveGroup(title: "Disconnect Garmin Connect", enabled: !model.working) {
                        confirmingDisconnect = true
                    }
                    .accessibilityIdentifier("garmin-connect-disconnect")
                } else if model.step == .code {
                    codeForm
                } else {
                    signInForm
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .task {
            model.onChange = { NotificationCenter.default.post(name: .garminConnectDidChange, object: nil) }
            await model.refresh()
        }
        .alert(GarminConnectPresentation.confirmDisconnectTitle, isPresented: $confirmingDisconnect) {
            Button("Cancel", role: .cancel) {}
            Button("Disconnect", role: .destructive) { Task { await model.disconnect() } }
        } message: {
            Text(GarminConnectPresentation.confirmDisconnect)
        }
    }

    // MARK: Groups

    /// What the connection is, and where it stands.
    private var connectionGroup: some View {
        SettingsNotedGroup(
            title: "Connection",
            note: model.status == .connected
                ? GarminConnectPresentation.explanation
                : GarminConnectPresentation.explanation + " " + GarminConnectPresentation.unofficial
        ) {
            switch model.load {
            case .loading:
                SettingsRow(title: "Checking…", accessory: .busy)
            case .failed:
                Button { Task { await model.refresh() } } label: {
                    SettingsRow(title: "Status unavailable", detail: "Couldn’t load your Garmin Connect status.",
                                value: "Retry", accessory: .refresh)
                }
                .buttonStyle(MarginRowButtonStyle())
                .accessibilityIdentifier("garmin-connect-retry")
            case .loaded:
                SettingsRow(title: GarminConnectPresentation.value(model.status) ?? "",
                            detail: GarminConnectPresentation.detail(model.status),
                            valueColor: Theme.Palette.ink2,
                            accessory: model.working ? .busy : SettingsRowLayout.Accessory.none)
                    .accessibilityIdentifier("garmin-connect-status")
            }
        }
    }

    /// Email and password, then the one action.
    private var signInForm: some View {
        VStack(alignment: .leading, spacing: 20) {
            InsetGroup(title: "Garmin Connect account") {
                GarminTextField(label: "Email", identifier: "garmin-connect-email") {
                    TextField("Email", text: $model.email,
                              prompt: Text("Email").foregroundStyle(Theme.Palette.ink2))
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.next)
                        .focused($focus, equals: .email)
                        .onSubmit { focus = .password }
                }
                InsetGroupDivider()
                GarminTextField(label: "Password", identifier: "garmin-connect-password") {
                    SecureField("Password", text: $model.password,
                                prompt: Text("Password").foregroundStyle(Theme.Palette.ink2))
                        .textContentType(.password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($focus, equals: .password)
                        .onSubmit { signIn() }
                }
            }
            .disabled(model.working)
            SettingsPrimaryAction(title: GarminConnectPresentation.signInTitle(model.status, working: model.working),
                                  enabled: model.canSignIn, action: signIn)
                .accessibilityIdentifier("garmin-connect-sign-in")
        }
    }

    /// Garmin's one-time code.
    private var codeForm: some View {
        VStack(alignment: .leading, spacing: 20) {
            InsetGroup(title: "One-time code") {
                GarminTextField(label: "Code", identifier: "garmin-connect-code") {
                    TextField("Code", text: $model.code,
                              prompt: Text("One-time code").foregroundStyle(Theme.Palette.ink2))
                        .textContentType(.oneTimeCode)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($focus, equals: .code)
                        .onSubmit { submitCode() }
                }
                .task {
                    await Task.yield()
                    focus = .code
                }
            }
            .disabled(model.working)
            SettingsPrimaryAction(title: model.working ? "Checking…" : "Verify code",
                                  enabled: model.canSubmitCode, action: submitCode)
                .accessibilityIdentifier("garmin-connect-verify")
            InkLink(title: "Start over") { model.startOver() }
                .disabled(model.working)
                .padding(.leading, InsetGroupMetrics.rowInset)
                .accessibilityIdentifier("garmin-connect-start-over")
        }
    }

    /// Workouts Coach scheduled, and where each is on its way to the watch.
    @ViewBuilder
    private var upcomingGroup: some View {
        if !model.upcoming.isEmpty {
            InsetGroup(title: "Upcoming on your watch") {
                ForEach(Array(model.upcoming.enumerated()), id: \.element.id) { index, workout in
                    if index > 0 { InsetGroupDivider() }
                    SettingsRow(title: workout.name, detail: GarminConnectPresentation.day(workout.date),
                                value: workout.deliveryText,
                                valueColor: workout.isFailed ? Theme.Palette.danger : Theme.Palette.ink2,
                                valueSymbol: workout.isFailed ? "exclamationmark.triangle.fill" : nil)
                }
            }
            .accessibilityIdentifier("garmin-connect-upcoming")
        }
    }

    // MARK: Actions

    private func signIn() {
        guard model.canSignIn else { return }
        focus = nil
        Task { await model.signIn() }
    }

    private func submitCode() {
        guard model.canSubmitCode else { return }
        focus = nil
        Task { await model.submitCode() }
    }
}

/// One field on a group's surface: the same inset and height as the key field.
private struct GarminTextField<Field: View>: View {
    let label: String
    let identifier: String
    @ViewBuilder var field: () -> Field

    var body: some View {
        field()
            .typeRole(.value)
            .foregroundStyle(Theme.Palette.ink)
            .frame(minHeight: 52)
            .padding(.horizontal, InsetGroupMetrics.rowInset)
            .accessibilityLabel(label)
            .accessibilityIdentifier(identifier)
    }
}
