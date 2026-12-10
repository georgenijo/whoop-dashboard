import Foundation

// Garmin Connect ("workouts to your watch"): Coach signs in to Garmin Connect
// once with the person's Garmin email and password, keeps only encrypted
// sign-in tokens, and uses them to put planned workouts on the watch. This is
// not the Garmin personal API key under Devices (that one reads data).
//
// The password is sent in one request and dropped: it is cleared from the
// model before the request starts, and never logged, stored or kept in a
// failure. Mirrors the web card (`GarminConnectCard.tsx`) and its routes
// under /api/connectors/garmin-connect.

/// Where the connection stands.
enum GarminConnectStatus: String, Equatable {
    case connected
    case needsReconnect = "needs_reconnect"
    case disconnected
}

/// `GET /api/connectors/garmin-connect`.
struct GarminConnectState: Decodable, Equatable {
    var status: GarminConnectStatus
    /// A sign-in is waiting for Garmin's one-time code.
    var mfaPending: Bool

    init(status: GarminConnectStatus, mfaPending: Bool = false) {
        self.status = status
        self.mfaPending = mfaPending
    }

    enum CodingKeys: String, CodingKey {
        case status
        case mfaPending = "mfa_pending"
    }

    /// An unknown status reads as not connected: the safe thing to offer is Connect.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try? c.decode(String.self, forKey: .status)
        status = raw.flatMap(GarminConnectStatus.init(rawValue:)) ?? .disconnected
        mfaPending = (try? c.decode(Bool.self, forKey: .mfaPending)) ?? false
    }
}

/// What a sign-in or code answered.
enum GarminConnectProgress: Equatable {
    case connected
    /// Garmin sent a one-time code; send it to the code route.
    case needsCode
}

/// A failed Garmin Connect request, as the server answers it:
/// `{error, message, retry_after_s?}`.
struct GarminConnectFailure: Error, Equatable {
    let code: String
    /// The server's own words; shown as they are.
    let message: String?
    let retryAfterSeconds: Int?

    static let unreachable = GarminConnectFailure(code: "network", message: nil, retryAfterSeconds: nil)

    /// What to show: the server's message, else our words for its code.
    var text: String {
        if let message, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return message }
        return Self.fallback[code] ?? "Couldn’t sign in to Garmin Connect."
    }

    /// Used only when the server sent no message (older server, or a body that wasn't JSON).
    static let fallback: [String: String] = [
        "invalid_input": "Enter your Garmin Connect email and password.",
        "invalid_credentials": "Garmin didn’t accept that email and password.",
        "account_locked": "Garmin says this account is locked. Unlock it at garmin.com, then try again.",
        "rate_limited": "Too many attempts. Wait a few minutes before trying again so Garmin doesn’t lock your account.",
        "blocked": "Garmin refused the sign-in request. Try again later.",
        "mfa_invalid": "That code wasn’t accepted. Check it and try again.",
        "mfa_expired": "That sign-in expired. Start again with your email and password.",
        "unreachable": "Couldn’t reach Garmin. Try again in a moment.",
        "network": "Couldn’t reach the server. Check your connection and try again.",
    ]

    /// A non-2xx response's body. Never throws: a body that isn't ours still
    /// becomes a failure, with the status as its code.
    static func parse(status: Int, data: Data) -> GarminConnectFailure {
        struct Body: Decodable {
            let error: String?
            let message: String?
            let retryAfterS: Int?
            enum CodingKeys: String, CodingKey {
                case error, message
                case retryAfterS = "retry_after_s"
            }
        }
        let body = try? JSONDecoder().decode(Body.self, from: data)
        return GarminConnectFailure(code: body?.error ?? "http_\(status)", message: body?.message,
                                    retryAfterSeconds: body?.retryAfterS)
    }
}

/// One row of `GET /api/scheduled-workouts`: a workout Coach scheduled.
struct GarminScheduledWorkout: Decodable, Equatable, Identifiable {
    let id: Int
    /// The day it is scheduled for, "2026-12-09".
    let date: String
    let name: String
    /// "pending", "created", "scheduled", "sent" or "failed".
    let deliveryState: String
    let sentToDevice: Bool
    /// Why the last step toward the watch failed; nil once a step succeeds.
    let lastError: String?

    enum CodingKeys: String, CodingKey {
        case id, date, name
        case deliveryState = "delivery_state"
        case sentToDevice = "sent_to_device"
        case lastError = "last_error"
    }

    init(id: Int, date: String, name: String, deliveryState: String, sentToDevice: Bool = false,
         lastError: String? = nil) {
        self.id = id
        self.date = date
        self.name = name
        self.deliveryState = deliveryState
        self.sentToDevice = sentToDevice
        self.lastError = lastError
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        date = try c.decode(String.self, forKey: .date)
        name = try c.decode(String.self, forKey: .name)
        deliveryState = (try? c.decode(String.self, forKey: .deliveryState)) ?? "pending"
        sentToDevice = (try? c.decode(Bool.self, forKey: .sentToDevice)) ?? false
        lastError = try? c.decodeIfPresent(String.self, forKey: .lastError)
    }

    /// Plain words for where this workout is on its way to the watch.
    var deliveryText: String {
        switch deliveryState {
        case "sent": return "On your watch"
        case "scheduled": return sentToDevice ? "On your watch" : "On your Garmin calendar"
        case "created": return "Saved to Garmin"
        case "failed": return "Couldn’t send"
        default: return "Waiting to send"
        }
    }

    var isFailed: Bool { deliveryState == "failed" }
}

/// The Garmin Connect routes. A protocol so the screen's state machine can be
/// driven without a network.
protocol GarminConnectServing {
    func state() async throws -> GarminConnectState
    func signIn(email: String, password: String) async throws -> GarminConnectProgress
    func submit(code: String) async throws -> GarminConnectProgress
    func disconnect() async throws
    func upcoming() async throws -> [GarminScheduledWorkout]
}

struct GarminConnectService: GarminConnectServing {
    let api: APIClient

    static let path = "/api/connectors/garmin-connect"

    private struct SignInBody: Encodable {
        let email: String
        let password: String
    }

    private struct CodeBody: Encodable { let code: String }
    private struct NoBody: Encodable {}

    func state() async throws -> GarminConnectState {
        let response = try await api.rawRequest("GET", Self.path, body: NoBody?.none)
        return try Self.decode(GarminConnectState.self, from: response)
    }

    func signIn(email: String, password: String) async throws -> GarminConnectProgress {
        let response = try await api.rawRequest("POST", Self.path, body: SignInBody(email: email, password: password))
        return try Self.progress(from: response)
    }

    func submit(code: String) async throws -> GarminConnectProgress {
        let response = try await api.rawRequest("POST", Self.path + "/mfa", body: CodeBody(code: code))
        return try Self.progress(from: response)
    }

    func disconnect() async throws {
        let response = try await api.rawRequest("DELETE", Self.path, body: NoBody?.none)
        guard (200..<300).contains(response.status) else {
            throw GarminConnectFailure.parse(status: response.status, data: response.data)
        }
    }

    /// Today through the next four weeks (the route's default range).
    func upcoming() async throws -> [GarminScheduledWorkout] {
        struct Rows: Decodable { let rows: [Lossy<GarminScheduledWorkout>] }
        let response = try await api.rawRequest("GET", "/api/scheduled-workouts", body: NoBody?.none)
        return try Self.decode(Rows.self, from: response).rows.compactMap(\.value)
    }

    private static func decode<T: Decodable>(_ type: T.Type, from response: APIRawResponse) throws -> T {
        guard (200..<300).contains(response.status) else {
            throw GarminConnectFailure.parse(status: response.status, data: response.data)
        }
        do { return try JSONDecoder().decode(T.self, from: response.data) } catch { throw APIError.decode(error) }
    }

    /// `{status: "connected" | "needs_mfa"}`. Anything else is not a connection.
    private static func progress(from response: APIRawResponse) throws -> GarminConnectProgress {
        struct Body: Decodable { let status: String? }
        guard (200..<300).contains(response.status) else {
            throw GarminConnectFailure.parse(status: response.status, data: response.data)
        }
        switch (try? JSONDecoder().decode(Body.self, from: response.data))?.status {
        case "connected": return .connected
        case "needs_mfa": return .needsCode
        default: throw GarminConnectFailure(code: "incomplete", message: nil, retryAfterSeconds: nil)
        }
    }
}

// MARK: - Presentation

/// The words for the Settings row and the page.
enum GarminConnectPresentation {
    static let rowTitle = "Garmin Connect"
    static let rowDetail = "Workouts to your watch"

    static let explanation = "Coach signs in to Garmin Connect to put your planned workouts on your watch. Your password is used once and never stored."
    static let unofficial = "This uses Garmin Connect’s own web sign-in, not an official Garmin integration, so it can stop working if Garmin changes it."
    static let codeSent = "Garmin sent you a one-time code. Enter it below."
    static let connectedMessage = "Connected. Ask Coach to put a workout on your watch."
    static let disconnectedMessage = "Disconnected from Garmin Connect."
    static let confirmDisconnectTitle = "Disconnect Garmin Connect?"
    static let confirmDisconnect = "Workouts already on your Garmin calendar stay there; Coach can’t add new ones until you reconnect."
    static let unreachable = "Couldn’t reach the server. Check your connection and try again."

    /// The Settings row's value: "Connected", "Reconnect needed", "Not connected"
    /// (nil while the status is unknown).
    static func value(_ status: GarminConnectStatus?) -> String? {
        switch status {
        case .connected: return "Connected"
        case .needsReconnect: return "Reconnect needed"
        case .disconnected: return "Not connected"
        case nil: return nil
        }
    }

    /// What the status means, under its row on the page.
    static func detail(_ status: GarminConnectStatus) -> String {
        switch status {
        case .connected: return "Coach can schedule workouts. Your watch picks them up the next time it syncs."
        case .needsReconnect: return "Garmin no longer accepts the saved sign-in. Reconnect to keep sending workouts."
        case .disconnected: return "Sign in to let Coach schedule workouts on your Garmin."
        }
    }

    /// The sign-in button.
    static func signInTitle(_ status: GarminConnectStatus, working: Bool) -> String {
        if working { return "Signing in…" }
        return status == .needsReconnect ? "Reconnect Garmin Connect" : "Connect Garmin Connect"
    }

    /// "Dec 9" for a scheduled day, or the raw day when it can't be read.
    static func day(_ day: String) -> String {
        DevicesPresentation.shortDate(day) ?? day
    }
}

// MARK: - State machine

/// The Garmin Connect page's state: loading the status, then either the
/// email-and-password step or the one-time-code step, then connected. All
/// transitions live here so they can be tested without a view or a network.
@MainActor
@Observable
final class GarminConnectModel {
    enum Load: Equatable {
        case loading
        case failed
        case loaded
    }

    /// Which form a not-connected person sees.
    enum Step: Equatable {
        case credentials
        case code
    }

    private let service: any GarminConnectServing

    private(set) var load = Load.loading
    private(set) var status = GarminConnectStatus.disconnected
    private(set) var step = Step.credentials
    private(set) var working = false
    /// What the last action came to, and whether it is a problem.
    private(set) var message: String?
    private(set) var messageIsError = false
    private(set) var upcoming: [GarminScheduledWorkout] = []

    var email = ""
    var password = ""
    var code = ""

    /// Called when the connection changed, so Settings can redraw its row.
    var onChange: (() -> Void)?

    init(service: any GarminConnectServing) {
        self.service = service
    }

    var canSignIn: Bool {
        !working && !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
    }

    var canSubmitCode: Bool {
        !working && !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Loads the status (and, when connected, what is on its way to the watch).
    func refresh() async {
        guard !working else { return }
        do {
            let state = try await service.state()
            status = state.status
            if state.status == .connected {
                step = .credentials
            } else if state.mfaPending {
                // A sign-in is waiting for its code, from here or from the web.
                step = .code
            } else if step == .code {
                step = .credentials
            }
            load = .loaded
            await loadUpcoming()
        } catch {
            if APIError.isCancellation(error) { return }
            // A status already shown stays: only a first load can fail the page.
            if load != .loaded { load = .failed }
        }
    }

    private func loadUpcoming() async {
        guard status == .connected else {
            upcoming = []
            return
        }
        // Best effort: the list is a nicety, never a reason to fail the page.
        if let rows = try? await service.upcoming() { upcoming = rows }
    }

    func signIn() async {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSignIn else { return }
        // The password leaves the model before the request starts and is
        // never kept, whether or not the sign-in works.
        let secret = password
        password = ""
        working = true
        message = nil
        defer { working = false }
        do {
            switch try await service.signIn(email: trimmedEmail, password: secret) {
            case .needsCode:
                step = .code
                code = ""
                show(GarminConnectPresentation.codeSent)
            case .connected:
                finishConnecting()
            }
        } catch {
            fail(error)
            return
        }
        await refresh(afterChange: true)
    }

    func submitCode() async {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSubmitCode else { return }
        code = ""
        working = true
        message = nil
        defer { working = false }
        do {
            switch try await service.submit(code: trimmed) {
            case .connected:
                finishConnecting()
            case .needsCode:
                show(GarminConnectPresentation.codeSent)
            }
        } catch {
            if let failure = error as? GarminConnectFailure, failure.code == "mfa_expired" {
                // The pending sign-in is gone: start again from the password.
                step = .credentials
            }
            fail(error)
            return
        }
        await refresh(afterChange: true)
    }

    /// Abandons a code step and goes back to email and password.
    func startOver() {
        guard !working else { return }
        step = .credentials
        code = ""
        message = nil
    }

    func disconnect() async {
        guard !working else { return }
        working = true
        message = nil
        defer { working = false }
        do {
            try await service.disconnect()
            step = .credentials
            upcoming = []
            show(GarminConnectPresentation.disconnectedMessage)
        } catch {
            fail(error)
            return
        }
        await refresh(afterChange: true)
    }

    // MARK: Helpers

    private func finishConnecting() {
        step = .credentials
        email = ""
        password = ""
        code = ""
        show(GarminConnectPresentation.connectedMessage)
    }

    private func show(_ text: String) {
        message = text
        messageIsError = false
    }

    private func fail(_ error: Error) {
        messageIsError = true
        if APIError.isCancellation(error) {
            message = nil
        } else if let failure = error as? GarminConnectFailure {
            message = failure.text
        } else {
            message = GarminConnectPresentation.unreachable
        }
    }

    /// Reloads the status after a change and tells Settings. `working` is
    /// still true here (it ends with the action), so it is released first.
    private func refresh(afterChange: Bool) async {
        working = false
        let kept = (message, messageIsError)
        await refresh()
        // A reload never replaces what the action said.
        if kept.0 != nil { (message, messageIsError) = kept }
        onChange?()
    }
}
