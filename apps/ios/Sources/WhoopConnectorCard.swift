import SwiftUI

private let isoWithFractional: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
}()

private let isoPlain: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f
}()

private struct WhoopDisconnectBody: Encodable {}
private struct WhoopDisconnectResult: Decodable {
    let ok: Bool
    let dbRemoved: Bool
    let revoked: Bool?
    enum CodingKeys: String, CodingKey { case ok, revoked; case dbRemoved = "db_removed" }
}

/// The Whoop sign-in as groups for a `SettingsPage`: its state and last sync,
/// then the one action that state allows. `middle` is what the
/// page says about the connection in one column: it goes before Disconnect,
/// so the destructive action is the last thing on the page, and after
/// Connect or Reconnect, which come first.
struct WhoopConnectorCard<Middle: View>: View {
    @ViewBuilder var middle: () -> Middle

    @Environment(\.api) private var api
    @Environment(\.scenePhase) private var scenePhase

    @State private var connector: WhoopConnector?
    @State private var loading = false
    @State private var operationMessage: String?
    @State private var loadError: String?
    @State private var reconnecting = false
    @State private var lastRefreshAt: Date?
    @State private var confirmingDisconnect = false

    var body: some View {
        Group {
            InsetGroup(title: "Connection") {
                SettingsRow(title: "Whoop account", detail: detailText,
                            value: reconnecting ? "Updating…" : statusLabel,
                            valueColor: connector?.status == .needsReconnect ? Theme.Palette.danger : Theme.Palette.ink2)
                    .accessibilityIdentifier("whoop-status")
            }
            // Only the destructive action waits for the end of the page: an
            // account that isn't connected is offered Connect straight away.
            if connector?.status == .connected { middle() }
            if let status = connector?.status {
                if status == .connected {
                    SettingsDestructiveGroup(title: "Disconnect Whoop", enabled: !reconnecting) {
                        confirmingDisconnect = true
                    }
                } else {
                    SettingsPrimaryAction(title: status == .disconnected ? "Connect Whoop" : "Reconnect Whoop",
                                          enabled: !reconnecting) {
                        Task { await handleReconnect() }
                    }
                }
            } else if loadError != nil {
                SettingsPrimaryAction(title: "Try again", enabled: !loading) {
                    Task { await refresh(force: true) }
                }
            }
            if connector?.status != .connected { middle() }
        }
        .alert("Disconnect Whoop?", isPresented: $confirmingDisconnect) {
            Button("Cancel", role: .cancel) {}
            Button("Disconnect", role: .destructive) { Task { await disconnect() } }
        } message: {
            Text("New Whoop data will stop syncing. Your saved history stays in Coach.")
        }
        .task { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .coachDataDidSync)) { _ in
            Task { await refresh(force: true) }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active { Task { await refresh() } }
        }
    }

    private var statusLabel: String {
        if let status = connector?.status { return SettingsFormat.connectionLabel(status) }
        return loading ? "Checking…" : ""
    }

    private var detailText: String {
        if let operationMessage { return operationMessage }
        if let err = loadError { return err }
        guard let connector else { return "Loading…" }
        if let last = connector.lastSyncAt, let date = isoWithFractional.date(from: last) ?? isoPlain.date(from: last) {
            return "Last sync \(SettingsFormat.syncTime(date))"
        }
        return "No sync yet"
    }

    @MainActor
    private func disconnect() async {
        guard !reconnecting else { return }
        reconnecting = true
        operationMessage = nil
        defer { reconnecting = false }
        do {
            let result: WhoopDisconnectResult = try await api.post("/api/auth/whoop/disconnect", body: WhoopDisconnectBody())
            guard result.ok else { throw APIError.badResponse }
            await refresh(force: true)
            if connector?.status != .disconnected {
                operationMessage = "Couldn’t remove the connection. Please try again."
            } else if result.revoked != true {
                operationMessage = "Disconnected locally. Whoop could not confirm revocation; you can also revoke access in Whoop."
            }
            NotificationCenter.default.post(name: .coachDataDidSync, object: nil)
        } catch {
            operationMessage = "Couldn’t disconnect. Please try again."
        }
    }

    @MainActor
    private func handleReconnect() async {
        guard !reconnecting else { return }
        reconnecting = true
        operationMessage = nil
        defer { reconnecting = false }
        loadError = nil
        do {
            let service = WhoopConnectorService(api: api)
            let authorizeURL = try await service.startIosAuthorizeURL()
            let session = OAuthSession()
            let callback = try await session.start(
                authorizeURL: authorizeURL,
                callbackScheme: "coach"
            )
            handle(callback: callback)
        } catch OAuthSessionError.canceled {
            // User dismissed the in-app browser. No-op — leave existing state intact.
        } catch OAuthSessionError.failed(let message) {
            operationMessage = "Reconnect failed: \(message)"
        } catch {
            operationMessage = "Reconnect failed."
        }
        // Always re-fetch — the backend may have updated tokens even on a
        // surface-level "canceled" if the user completed Whoop's screen first.
        await refresh(force: true)
        NotificationCenter.default.post(name: .coachDataDidSync, object: nil)
    }

    private func handle(callback url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return
        }
        let status = components.queryItems?.first { $0.name == "status" }?.value
        if status == "error" {
            let code = components.queryItems?.first { $0.name == "code" }?.value
            operationMessage = "Reconnect failed (\(code ?? "unknown"))."
        }
    }

    @MainActor
    private func refresh(force: Bool = false) async {
        if loading { return }
        // Debounce — `.task` and `scenePhase == .active` both fire when the
        // OAuth sheet dismisses. Without this, the connector endpoint sees
        // two back-to-back GETs.
        if !force, let last = lastRefreshAt, Date().timeIntervalSince(last) < 0.5 {
            return
        }
        loading = true
        defer {
            loading = false
            lastRefreshAt = Date()
        }
        do {
            let service = WhoopConnectorService(api: api)
            connector = try await service.fetch()
            loadError = nil
        } catch APIError.unauthorized {
            // APIClient.handleUnauthorized already posted .apiUnauthorized
            // and wiped the keychain; CoachApp will bounce to AuthView.
            // Surface a hint in case the unmount lags by a frame.
            loadError = "Sign in expired."
        } catch {
            loadError = "Couldn't load connector status."
        }
    }
}

extension WhoopConnectorCard where Middle == EmptyView {
    init() { self.init(middle: { EmptyView() }) }
}
