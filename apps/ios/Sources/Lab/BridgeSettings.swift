import Foundation

/// Coach Lab: where Coach chat runs. The LLM lives on the user's own
/// computer behind a "bridge" service; the app reaches it with the usual
/// session bearer token plus a pairing key kept in the Keychain.
///
/// This file is compiled into every build but only used by `#if COACH_LAB`
/// call sites, so the production code path never touches it.
enum BridgeSettings {
    static let defaultURL = URL(string: "https://georges-mac-mini-1.tail1fdfb0.ts.net:8791")!
    static let urlDefaultsKey = "coach_lab_bridge_url"

    // MARK: URL

    static func url(defaults: UserDefaults = .standard) -> URL {
        if let raw = defaults.string(forKey: urlDefaultsKey), let url = parse(raw) {
            return url
        }
        return defaultURL
    }

    /// Accepts an http(s) URL with a host. An empty string resets to the
    /// default. Returns false (and stores nothing) for anything else.
    @discardableResult
    static func saveURL(_ raw: String, defaults: UserDefaults = .standard) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            defaults.removeObject(forKey: urlDefaultsKey)
            return true
        }
        guard let url = parse(trimmed) else { return false }
        defaults.set(url.absoluteString, forKey: urlDefaultsKey)
        return true
    }

    static func parse(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            let url = URL(string: trimmed),
            let scheme = url.scheme?.lowercased(),
            scheme == "https" || scheme == "http",
            let host = url.host, !host.isEmpty
        else { return nil }
        return url
    }

    // MARK: Pairing key

    /// In DEBUG a launch override wins so the simulator needs no Keychain write.
    static func pairingKey(store: BridgeKeyStoring = KeychainBridgeKeyStore()) -> String? {
        if let override = LabDebug.bridgeKey { return override }
        guard let key = store.load(), !key.isEmpty else { return nil }
        return key
    }

    /// Stores the trimmed key; an empty key clears it.
    @discardableResult
    static func savePairingKey(_ raw: String, store: BridgeKeyStoring = KeychainBridgeKeyStore()) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            store.delete()
            return true
        }
        return store.save(trimmed)
    }

    // MARK: Client

    /// The client Coach chat uses in lab builds. The base URL and key are read
    /// on every request so changing them in Settings takes effect without a
    /// relaunch.
    static func makeClient(
        session: URLSession = .shared,
        defaults: UserDefaults = .standard,
        keyStore: BridgeKeyStoring = KeychainBridgeKeyStore()
    ) -> APIClient {
        APIClient(
            baseURLProvider: { url(defaults: defaults) },
            bridgeKey: { pairingKey(store: keyStore) },
            session: session
        )
    }
}

/// Where the pairing key lives. The Keychain in the app; a fake in tests,
/// because unsigned simulator test runs have no Keychain access.
protocol BridgeKeyStoring {
    func load() -> String?
    func save(_ key: String) -> Bool
    func delete()
}

struct KeychainBridgeKeyStore: BridgeKeyStoring {
    func load() -> String? { KeychainStore.loadBridgeKey() }
    func save(_ key: String) -> Bool { KeychainStore.saveBridgeKey(key) }
    func delete() { KeychainStore.deleteBridgeKey() }
}

/// `GET /status` on the bridge.
struct BridgeStatus: Decodable, Equatable {
    struct Claude: Decodable, Equatable {
        let loggedIn: Bool
        let authMethod: String?
        let subscriptionType: String?
    }

    let ok: Bool
    let bridgeVersion: String?
    let claude: Claude?
}

enum BridgeConnection {
    struct Outcome: Equatable {
        let message: String
        let isConnected: Bool
    }

    static func check(client: APIClient) async -> Outcome {
        do {
            let status: BridgeStatus = try await client.get("/status")
            return outcome(for: .success(status))
        } catch {
            return outcome(for: .failure(error))
        }
    }

    static func outcome(for result: Result<BridgeStatus, Error>) -> Outcome {
        switch result {
        case .success(let status):
            guard status.ok else {
                return Outcome(message: "The bridge reported a problem", isConnected: false)
            }
            guard let claude = status.claude, claude.loggedIn else {
                return Outcome(message: "Claude isn't signed in on that computer", isConnected: false)
            }
            let plan = [claude.subscriptionType, claude.authMethod]
                .compactMap { $0 }
                .first { !$0.isEmpty }
            let suffix = plan.map { " (\($0))" } ?? ""
            return Outcome(message: "Connected · Claude signed in\(suffix)", isConnected: true)
        case .failure(let error):
            switch error {
            case APIError.bridgeKeyRejected:
                return Outcome(message: BridgeMessages.keyWrong, isConnected: false)
            case APIError.unauthorized:
                return Outcome(message: "Session expired. Sign in again.", isConnected: false)
            default:
                return Outcome(message: "Can't reach the bridge", isConnected: false)
            }
        }
    }
}

/// DEBUG-only launch hooks for simulator tests: skip Sign in with Apple and
/// pairing. `override` reads the process environment (or a `-KEY value`
/// launch argument) and compiles to nil outside DEBUG.
enum LabDebug {
    static var sessionToken: String? { DebugSession.override("COACH_LAB_SESSION_TOKEN") }
    static var bridgeKey: String? { DebugSession.override("COACH_LAB_BRIDGE_KEY") }
    static var bridgeURL: String? { DebugSession.override("COACH_LAB_BRIDGE_URL") }

    /// Called once at launch. Persists the overrides so Settings shows them
    /// and the Keychain/UserDefaults hold them like a real pairing would.
    static func applyAtLaunch() {
        #if DEBUG
        if let token = sessionToken {
            _ = KeychainStore.saveSessionToken(token)
            _ = KeychainStore.saveSessionExpiresAt(Date().addingTimeInterval(60 * 60 * 24 * 30))
        }
        if let key = bridgeKey { _ = KeychainStore.saveBridgeKey(key) }
        if let url = bridgeURL { BridgeSettings.saveURL(url) }
        #endif
    }
}
