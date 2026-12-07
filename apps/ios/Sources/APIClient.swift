import Foundation
import SwiftUI

enum APIError: Error {
    case network(Error)
    case unauthorized
    case serverError(Int)
    case decode(Error)
    case badResponse
    /// The Coach Lab bridge answered 403: the pairing key is missing or wrong.
    /// Deliberately not `unauthorized`, so it never signs the user out.
    case bridgeKeyRejected
}

enum BridgeMessages {
    static let keyWrong = "Bridge pairing key is wrong"
}

extension APIError {
    /// True when the request was abandoned rather than failed: the task was
    /// cancelled (view went away, pull-to-refresh superseded) or URLSession
    /// reported `.cancelled`. Callers should drop these silently.
    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if (error as? URLError)?.code == .cancelled { return true }
        if case APIError.network(let underlying) = error { return isCancellation(underlying) }
        return false
    }
}

extension Notification.Name {
    static let apiUnauthorized = Notification.Name("com.georgenijo.coach.apiUnauthorized")
}

struct APIEmptyResponse: Decodable {}

struct SyncResponse: Decodable {
    let ok: Bool
    let skipped: Bool?
    let lastSyncAt: Date?
    let durationMs: Int?
    let recovery: Int?
    let sleep: Int?
    let workouts: Int?
    let error: String?
}

struct MultipartFile: Equatable {
    let fieldName: String
    let filename: String
    let mimeType: String
    let data: Data

    init(
        fieldName: String = "images",
        filename: String,
        mimeType: String,
        data: Data
    ) {
        self.fieldName = fieldName
        self.filename = filename
        self.mimeType = mimeType
        self.data = data
    }
}

enum MultipartFormData {
    static func contentType(boundary: String) -> String {
        "multipart/form-data; boundary=\(boundary)"
    }

    static func encode(
        fields: [String: String],
        files: [MultipartFile],
        boundary: String
    ) -> Data {
        var body = Data()
        for (name, value) in fields.sorted(by: { $0.key < $1.key }) {
            body.appendUTF8("--\(boundary)\r\n")
            body.appendUTF8(
                "Content-Disposition: form-data; name=\"\(quoted(name))\"\r\n\r\n"
            )
            body.appendUTF8(value)
            body.appendUTF8("\r\n")
        }
        for file in files {
            body.appendUTF8("--\(boundary)\r\n")
            body.appendUTF8(
                "Content-Disposition: form-data; name=\"\(quoted(file.fieldName))\"; "
                    + "filename=\"\(quoted(file.filename))\"\r\n"
            )
            body.appendUTF8("Content-Type: \(singleLine(file.mimeType))\r\n\r\n")
            body.append(file.data)
            body.appendUTF8("\r\n")
        }
        body.appendUTF8("--\(boundary)--\r\n")
        return body
    }

    private static func quoted(_ value: String) -> String {
        singleLine(value)
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func singleLine(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
    }
}

private extension Data {
    mutating func appendUTF8(_ value: String) {
        append(contentsOf: value.utf8)
    }
}

final class APIClient {
    #if COACH_LAB
    /// Coach Lab: the lab server (sanitized copy of the data). Coach chat goes
    /// to the bridge instead; see `BridgeSettings`.
    static let productionBaseURL = URL(string: "https://georges-mac-mini-1.tail1fdfb0.ts.net:8790")!
    #else
    static let productionBaseURL = URL(string: "https://coach-api.georgenijo.com")!
    #endif
    static var defaultBaseURL: URL { DebugSession.apiBase ?? productionBaseURL }

    private let baseURLProvider: () -> URL
    var baseURL: URL { baseURLProvider() }
    /// Non-nil only on the Coach Lab bridge client. It supplies the
    /// `X-Bridge-Key` header and makes a 403 mean "pairing key is wrong".
    private let bridgeKey: (() -> String?)?
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    convenience init(
        baseURL: URL = APIClient.defaultBaseURL,
        session: URLSession = .shared
    ) {
        self.init(baseURLProvider: { baseURL }, bridgeKey: nil, session: session)
    }

    init(
        baseURLProvider: @escaping () -> URL,
        bridgeKey: (() -> String?)?,
        session: URLSession = .shared
    ) {
        self.baseURLProvider = baseURLProvider
        self.bridgeKey = bridgeKey
        self.session = session

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = APIDateDecoding.strategy()
        self.decoder = decoder
        self.encoder = JSONEncoder()
    }

    /// `quietStatuses`: non-2xx statuses the caller expects (e.g. 404 for a
    /// feature that is off on the server); still thrown, just not logged.
    func get<T: Decodable>(_ path: String, query: [URLQueryItem]? = nil, quietStatuses: Set<Int> = []) async throws -> T {
        let request = makeRequest(path: path, query: query, method: "GET", bodyData: nil)
        return try await execute(request, path: path, quietStatuses: quietStatuses)
    }

    func post<T: Decodable, U: Encodable>(
        _ path: String,
        query: [URLQueryItem]? = nil,
        body: U
    ) async throws -> T {
        let bodyData: Data
        do {
            bodyData = try encoder.encode(body)
        } catch {
            ClientLogger.shared.error(
                "api_failure",
                details: ["endpoint": path, "stage": "encode", "error": String(describing: error)]
            )
            throw APIError.decode(error)
        }
        let request = makeRequest(path: path, query: query, method: "POST", bodyData: bodyData)
        return try await execute(request, path: path)
    }

    func delete<T: Decodable>(_ path: String) async throws -> T {
        let request = makeRequest(path: path, query: nil, method: "DELETE", bodyData: nil)
        return try await execute(request, path: path)
    }

    func postSync() async throws -> SyncResponse {
        var request = makeRequest(path: "/api/sync", query: nil, method: "POST", bodyData: nil)
        request.timeoutInterval = 130
        return try await execute(request, path: "/api/sync")
    }

    func openSSE<U: Encodable>(
        _ path: String,
        query: [URLQueryItem]? = nil,
        body: U
    ) async throws -> (headers: HTTPURLResponse, lines: SSELineSequence<URLSession.AsyncBytes>) {
        let bodyData: Data
        do {
            bodyData = try encoder.encode(body)
        } catch {
            ClientLogger.shared.error(
                "api_failure",
                details: ["endpoint": path, "stage": "encode", "error": String(describing: error)]
            )
            throw APIError.decode(error)
        }
        var request = makeRequest(path: path, query: query, method: "POST", bodyData: bodyData)
        request.timeoutInterval = 130
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        return try await openSSERequest(request, path: path)
    }

    func openMultipartSSE(
        _ path: String,
        query: [URLQueryItem]? = nil,
        fields: [String: String],
        files: [MultipartFile]
    ) async throws -> (
        headers: HTTPURLResponse,
        lines: SSELineSequence<URLSession.AsyncBytes>
    ) {
        let boundary = "CoachBoundary-\(UUID().uuidString)"
        let body = MultipartFormData.encode(
            fields: fields,
            files: files,
            boundary: boundary
        )
        var request = makeRequest(path: path, query: query, method: "POST", bodyData: body)
        request.timeoutInterval = 130
        request.setValue(
            MultipartFormData.contentType(boundary: boundary),
            forHTTPHeaderField: "Content-Type"
        )
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        return try await openSSERequest(request, path: path)
    }

    func getData(_ path: String, query: [URLQueryItem]? = nil) async throws -> Data {
        let request = makeRequest(path: path, query: query, method: "GET", bodyData: nil)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            ClientLogger.shared.error(
                "api_failure",
                details: ["endpoint": path, "error": String(describing: error)]
            )
            throw APIError.network(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIError.badResponse
        }
        switch http.statusCode {
        case 200..<300:
            return data
        case 401:
            if request.value(forHTTPHeaderField: "Authorization") != nil {
                await handleUnauthorized()
            }
            throw APIError.unauthorized
        case 403 where bridgeKey != nil:
            throw APIError.bridgeKeyRejected
        default:
            throw APIError.serverError(http.statusCode)
        }
    }

    private func openSSERequest(
        _ request: URLRequest,
        path: String
    ) async throws -> (
        headers: HTTPURLResponse,
        lines: SSELineSequence<URLSession.AsyncBytes>
    ) {
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch {
            ClientLogger.shared.error(
                "api_failure",
                details: ["endpoint": path, "error": String(describing: error)]
            )
            throw APIError.network(error)
        }

        guard let http = response as? HTTPURLResponse else {
            ClientLogger.shared.error(
                "api_failure",
                details: ["endpoint": path, "error": "non-http response"]
            )
            throw APIError.badResponse
        }

        switch http.statusCode {
        case 200..<300:
            return (http, SSELineSequence(base: bytes))
        case 401:
            if request.value(forHTTPHeaderField: "Authorization") != nil {
                await handleUnauthorized()
            }
            throw APIError.unauthorized
        case 403 where bridgeKey != nil:
            throw APIError.bridgeKeyRejected
        default:
            var preview = ""
            var count = 0
            for try await line in bytes.lines {
                preview += line + "\n"
                count += 1
                if preview.count > 500 || count > 20 { break }
            }
            ClientLogger.shared.warn(
                "api_non2xx",
                details: [
                    "endpoint": path,
                    "status": http.statusCode,
                    "body_preview": String(preview.prefix(500)),
                ]
            )
            throw APIError.serverError(http.statusCode)
        }
    }

    func makeRequest(
        path: String,
        query: [URLQueryItem]?,
        method: String,
        bodyData: Data?
    ) -> URLRequest {
        let pathURL = baseURL.appendingPathComponent(path)
        var components = URLComponents(url: pathURL, resolvingAgainstBaseURL: false)
            ?? URLComponents()
        if let query, !query.isEmpty {
            components.queryItems = (components.queryItems ?? []) + query
        }
        let url = components.url ?? pathURL
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        #if DEBUG
        // Local-test bypass: prefer the launch-injected token so a fresh-sim
        // Keychain (AfterFirstUnlock refuses writes pre-unlock) doesn't leave
        // requests unauthenticated. DEBUG-only; never shipped.
        if let dbg = DebugSession.token {
            request.setValue("Bearer \(dbg)", forHTTPHeaderField: "Authorization")
        } else if let token = KeychainStore.loadSessionToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        #else
        if let token = KeychainStore.loadSessionToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        #endif
        if let key = bridgeKey?(), !key.isEmpty {
            request.setValue(key, forHTTPHeaderField: "X-Bridge-Key")
        }
        request.httpBody = bodyData
        return request
    }

    private func execute<T: Decodable>(_ request: URLRequest, path: String, quietStatuses: Set<Int> = []) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if path != "/api/log/client" {
                ClientLogger.shared.error(
                    "api_failure",
                    details: ["endpoint": path, "error": String(describing: error)]
                )
            }
            throw APIError.network(error)
        }

        guard let http = response as? HTTPURLResponse else {
            if path != "/api/log/client" {
                ClientLogger.shared.error(
                    "api_failure",
                    details: ["endpoint": path, "error": "non-http response"]
                )
            }
            throw APIError.badResponse
        }

        switch http.statusCode {
        case 200..<300:
            if http.statusCode == 204, let empty = APIEmptyResponse() as? T {
                return empty
            }
            do {
                return try decoder.decode(T.self, from: data)
            } catch {
                if path != "/api/log/client" {
                    ClientLogger.shared.error(
                        "api_failure",
                        details: [
                            "endpoint": path,
                            "stage": "decode",
                            "error": String(describing: error),
                        ]
                    )
                }
                throw APIError.decode(error)
            }
        case 401:
            if request.value(forHTTPHeaderField: "Authorization") != nil {
                await handleUnauthorized()
            }
            throw APIError.unauthorized
        case 403 where bridgeKey != nil:
            throw APIError.bridgeKeyRejected
        default:
            if path != "/api/log/client", !quietStatuses.contains(http.statusCode) {
                let bodyPreview = String(data: data.prefix(500), encoding: .utf8) ?? ""
                ClientLogger.shared.warn(
                    "api_non2xx",
                    details: [
                        "endpoint": path,
                        "status": http.statusCode,
                        "body_preview": bodyPreview,
                    ]
                )
            }
            throw APIError.serverError(http.statusCode)
        }
    }

    @MainActor
    private func handleUnauthorized() {
        KeychainStore.deleteSessionToken()
        NotificationCenter.default.post(name: .apiUnauthorized, object: nil)
    }
}

private struct APIClientKey: EnvironmentKey {
    static let defaultValue = APIClient()
}

private struct ChatAPIClientKey: EnvironmentKey {
    static let defaultValue: APIClient? = nil
}

extension EnvironmentValues {
    var api: APIClient {
        get { self[APIClientKey.self] }
        set { self[APIClientKey.self] = newValue }
    }

    /// The client Coach chat (threads and `/api/chat`) talks to. nil outside
    /// Coach Lab builds, where chat uses `api` like everything else.
    var chatAPI: APIClient? {
        get { self[ChatAPIClientKey.self] }
        set { self[ChatAPIClientKey.self] = newValue }
    }
}
