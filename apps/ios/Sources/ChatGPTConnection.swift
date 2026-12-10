import AuthenticationServices
import Foundation
import Network
import SwiftUI
import UIKit

// Connecting a person's own ChatGPT plan to Coach from the iPhone.
//
// OpenAI's ChatGPT plan sign-in only redirects back to a loopback address
// (http://127.0.0.1:<port>/auth/callback) on the device that ran the browser.
// The app listens on that address while the sign-in sheet is open, catches the
// redirect, and hands its query string to the server, which holds the PKCE
// verifier and finishes the exchange. Nothing needs to be copied or pasted.

/// The server's view of this account's ChatGPT connection.
struct ChatGPTConnectionState: Decodable, Equatable {
    enum Status: String, Decodable { case connected, reauthorizationRequired = "reauthorization_required", notConnected = "not_connected" }
    enum Source: String, Decodable { case app, server }
    let status: Status
    let source: Source?
}

private struct ChatGPTConnectRequest: Encodable {
    let port: Int
    let consent: Bool
}

private struct ChatGPTConnectStart: Decodable {
    let ok: Bool
    let authorizeURL: String?
    let code: String?
    enum CodingKeys: String, CodingKey {
        case ok, code
        case authorizeURL = "authorize_url"
    }
}

private struct ChatGPTCallbackRequest: Encodable { let callback: String }

struct ChatGPTCallbackResult: Decodable {
    let ok: Bool
    let result: String?
    let code: String?
}

enum ChatGPTConnectError: Error, Equatable {
    case canceled
    case listenerFailed
    case server(String)

    var message: String {
        switch self {
        case .canceled: return "ChatGPT sign-in was canceled."
        case .listenerFailed: return "Couldn’t start the ChatGPT sign-in on this iPhone. Try again."
        case let .server(code): return ChatGPTConnectError.copy[code] ?? ChatGPTConnectError.copy["unavailable"]!
        }
    }

    static let copy: [String: String] = [
        "denied": "ChatGPT access wasn’t approved.",
        "different_account": "That’s a different ChatGPT account. Disconnect first to switch accounts.",
        "expired": "ChatGPT didn’t accept that sign-in anymore. Try again.",
        "no_pending": "This sign-in expired. Try again.",
        "invalid_callback": "ChatGPT returned an unexpected sign-in response. Try again.",
        "unavailable": "ChatGPT sign-in is temporarily unavailable. Try again shortly.",
    ]
}

/// Accepts one HTTP GET on 127.0.0.1 and reports its path and query.
final class LoopbackCallbackListener {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.georgenijo.coach.chatgpt-loopback")
    private var onCallback: ((String) -> Void)?
    private var delivered = false

    init() throws {
        let parameters = NWParameters.tcp
        // Bound to loopback, so only this iPhone can connect. (acceptLocalOnly
        // must stay off: on iOS it also rejects loopback connections.)
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    /// Starts listening and returns the bound port.
    func start(onCallback: @escaping (String) -> Void) async throws -> Int {
        self.onCallback = onCallback
        listener.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
        return try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            listener.stateUpdateHandler = { [weak self] state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    resumed = true
                    if let port = self?.listener.port?.rawValue {
                        continuation.resume(returning: Int(port))
                    } else {
                        continuation.resume(throwing: ChatGPTConnectError.listenerFailed)
                    }
                case .failed, .cancelled:
                    resumed = true
                    continuation.resume(throwing: ChatGPTConnectError.listenerFailed)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, _, _ in
            guard let self else { connection.cancel(); return }
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let target = LoopbackCallbackListener.requestTarget(request)
            let isCallback = target?.hasPrefix("/auth/callback") == true
            let body = isCallback
                ? "<!doctype html><meta name=viewport content=\"width=device-width\"><title>Coach</title><body style=\"font:17px -apple-system;padding:24px\">ChatGPT sign-in received. Returning to Coach…</body>"
                : "Not found"
            let status = isCallback ? "200 OK" : "404 Not Found"
            let response = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\nConnection: close\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            if isCallback, let target, !self.delivered {
                self.delivered = true
                let query = target.firstIndex(of: "?").map { String(target[$0...]) } ?? ""
                DispatchQueue.main.async { self.onCallback?(query) }
            }
        }
    }

    /// The request target of an HTTP/1.x GET request line, or nil.
    static func requestTarget(_ request: String) -> String? {
        guard let line = request.split(separator: "\r\n", maxSplits: 1).first ?? request.split(separator: "\n").first else { return nil }
        let parts = line.split(separator: " ")
        guard parts.count >= 3, parts[0] == "GET", parts[2].hasPrefix("HTTP/1.") else { return nil }
        return String(parts[1])
    }
}

/// Presents ChatGPT's sign-in and returns the loopback callback's query.
@MainActor
final class ChatGPTSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func connect(api: APIClient, consent: Bool) async throws -> ChatGPTCallbackResult {
        let listener = try LoopbackCallbackListener()
        defer { listener.stop() }
        var callbackHandler: ((String) -> Void)?
        let port = try await listener.start { query in callbackHandler?(query) }

        let started: ChatGPTConnectStart = try await api.post(
            "/api/me/chatgpt/connect", body: ChatGPTConnectRequest(port: port, consent: consent)
        )
        guard started.ok, let raw = started.authorizeURL, let url = URL(string: raw) else {
            throw ChatGPTConnectError.server(started.code ?? "unavailable")
        }

        let query: String = try await withCheckedThrowingContinuation { continuation in
            var finished = false
            func finish(_ result: Result<String, Error>) {
                guard !finished else { return }
                finished = true
                continuation.resume(with: result)
            }
            callbackHandler = { [weak self] query in
                finish(.success(query))
                self?.session?.cancel()
            }
            // The scheme never fires: the redirect goes to the loopback
            // listener, which ends the session.
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "coach-chatgpt-loopback") { _, error in
                if let authError = error as? ASWebAuthenticationSessionError, authError.code == .canceledLogin {
                    finish(.failure(ChatGPTConnectError.canceled))
                } else {
                    finish(.failure(ChatGPTConnectError.server("unavailable")))
                }
            }
            // Reuse the person's ChatGPT login from Safari when there is one.
            session.prefersEphemeralWebBrowserSession = false
            session.presentationContextProvider = self
            self.session = session
            if !session.start() { finish(.failure(ChatGPTConnectError.listenerFailed)) }
        }
        session = nil

        let result: ChatGPTCallbackResult = try await api.post(
            "/api/me/chatgpt/callback", body: ChatGPTCallbackRequest(callback: query)
        )
        guard result.ok else { throw ChatGPTConnectError.server(result.code ?? "unavailable") }
        return result
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap { $0.windows }
                .first { $0.isKeyWindow } ?? ASPresentationAnchor()
        }
    }
}

/// Settings screen for this account's ChatGPT connection.
struct ChatGPTConnectionSettings: View {
    @Environment(\.api) private var api
    @State private var state: ChatGPTConnectionState?
    @State private var loadFailed = false
    @State private var busy = false
    @State private var message: String?
    @State private var confirmingDisconnect = false
    @State private var signIn = ChatGPTSignIn()

    var body: some View {
        SettingsPage(title: "ChatGPT") {
            SettingsNotedGroup(
                title: "Connection",
                note: "Sign in with your own ChatGPT account. Coach uses your plan’s models and limits for your replies only. Your sign-in is encrypted on the server, and you can disconnect at any time."
            ) {
                if let state {
                    SettingsRow(title: statusTitle(state), detail: statusText(state))
                        .accessibilityIdentifier("chatgpt-status")
                } else if loadFailed {
                    Button { Task { await load() } } label: {
                        SettingsRow(title: "Status unavailable", detail: "Couldn’t load your ChatGPT connection.",
                                    value: "Retry", accessory: .refresh)
                    }
                    .buttonStyle(MarginRowButtonStyle())
                    .disabled(busy)
                } else {
                    SettingsRow(title: "Checking…")
                }
            }
            if let message {
                SettingsNote(message, color: Theme.Palette.ink)
            }
            if let state, state.status != .connected || state.source == .server {
                SettingsPrimaryAction(title: busy ? "Waiting for ChatGPT…" : connectTitle(state), enabled: !busy) {
                    Task { await connect() }
                }
                .accessibilityIdentifier("chatgpt-connect")
            }
            if state?.source == .app {
                SettingsDestructiveGroup(title: "Disconnect ChatGPT", enabled: !busy) { confirmingDisconnect = true }
            }
        }
        .task { await load() }
        .alert("Disconnect ChatGPT?", isPresented: $confirmingDisconnect) {
            Button("Cancel", role: .cancel) {}
            Button("Disconnect", role: .destructive) { Task { await disconnect() } }
        } message: {
            Text("Coach stops using your ChatGPT plan until you connect again.")
        }
    }

    private func statusTitle(_ state: ChatGPTConnectionState) -> String {
        switch state.status {
        case .connected: return "Connected"
        case .reauthorizationRequired: return "Reconnect needed"
        case .notConnected: return "Not connected"
        }
    }

    private func statusText(_ state: ChatGPTConnectionState) -> String {
        switch (state.status, state.source) {
        case (.connected, .server?): return "Through this server’s ChatGPT setup"
        case (.connected, _): return "Coach can use your ChatGPT plan"
        case (.reauthorizationRequired, _): return "Reconnect ChatGPT and allow Coach to use your plan"
        case (.notConnected, _): return "Sign in with your ChatGPT account to use your plan"
        }
    }

    private func connectTitle(_ state: ChatGPTConnectionState) -> String {
        switch state.status {
        case .connected: return "Connect your own ChatGPT"
        case .reauthorizationRequired: return "Reconnect ChatGPT"
        case .notConnected: return "Connect ChatGPT"
        }
    }

    @MainActor
    private func load() async {
        do {
            state = try await api.get("/api/me/chatgpt")
            loadFailed = false
        } catch {
            if !APIError.isCancellation(error) { loadFailed = true }
        }
    }

    @MainActor
    private func connect() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        message = nil
        do {
            let result = try await signIn.connect(api: api, consent: state?.status == .reauthorizationRequired)
            message = result.result == "plan_declined"
                ? "ChatGPT signed in, but plan usage wasn’t allowed. Connect again and allow Coach to use your plan."
                : "ChatGPT is connected. Choose a ChatGPT model in Coach to use your plan."
            NotificationCenter.default.post(name: .coachSettingsDidChange, object: nil)
        } catch let error as ChatGPTConnectError {
            if error != .canceled { message = error.message }
        } catch {
            if !APIError.isCancellation(error) { message = ChatGPTConnectError.server("unavailable").message }
        }
        await load()
    }

    @MainActor
    private func disconnect() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            state = try await api.delete("/api/me/chatgpt")
            message = "ChatGPT disconnected."
            NotificationCenter.default.post(name: .coachSettingsDidChange, object: nil)
        } catch {
            message = "Couldn’t disconnect ChatGPT. Please try again."
        }
    }
}
