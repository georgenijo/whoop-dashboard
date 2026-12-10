import Foundation
import SwiftUI

enum APIError: Error {
    case network(Error)
    case unauthorized
    case serverError(Int)
    /// 409, with the body's `code` (for a chat send, "model_changed").
    case conflict(code: String?)
    case decode(Error)
    case badResponse
}

extension APIError {
    /// True when the request was abandoned rather than failed: the task was
    /// cancelled (view went away, pull-to-refresh superseded) or URLSession
    /// reported `.cancelled`. Callers should drop these silently.
    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if (error as? URLError)?.code == .cancelled { return true }
        if case APIError.network(let underlying) = error { return isCancellation(underlying) }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return true }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error { return isCancellation(underlying) }
        return false
    }
}

extension APIClient {
    /// Whether a request that threw before any response is worth an
    /// `api_failure` event. A cancelled request (the view or task went away,
    /// Stop was pressed) is not a failure, and the log endpoint never logs
    /// its own failures.
    static func logsTransportFailure(path: String, error: Error, taskCancelled: Bool = Task.isCancelled) -> Bool {
        path != "/api/log/client" && !taskCancelled && !APIError.isCancellation(error)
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
    static let productionBaseURL = URL(string: "https://coach-api.georgenijo.com")!
    static var defaultBaseURL: URL { DebugSession.apiBase ?? productionBaseURL }

    let baseURL: URL
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    /// The session a client uses unless handed one: the shared session, or
    /// the in-process fixtures when a DEBUG run has them on, so no client made
    /// anywhere in the app (push, Health, the client log) reaches a server
    /// during a fixture run.
    static var defaultSession: URLSession {
        #if DEBUG
        if UIFixtures.isOn { return UIFixtures.stubbedSession }
        #endif
        return .shared
    }

    init(
        baseURL: URL = APIClient.defaultBaseURL,
        session: URLSession = APIClient.defaultSession
    ) {
        self.baseURL = baseURL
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
        body: U,
        timeout: TimeInterval? = nil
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
        var request = makeRequest(path: path, query: query, method: "POST", bodyData: bodyData)
        if let timeout { request.timeoutInterval = timeout }
        return try await execute(request, path: path)
    }

    func put<T: Decodable, U: Encodable>(
        _ path: String,
        body: U,
        quietStatuses: Set<Int> = []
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
        let request = makeRequest(path: path, query: nil, method: "PUT", bodyData: bodyData)
        return try await execute(request, path: path, quietStatuses: quietStatuses)
    }

    func patch<T: Decodable, U: Encodable>(_ path: String, body: U) async throws -> T {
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
        let request = makeRequest(path: path, query: nil, method: "PATCH", bodyData: bodyData)
        return try await execute(request, path: path)
    }

    func delete<T: Decodable>(_ path: String, query: [URLQueryItem]? = nil) async throws -> T {
        let request = makeRequest(path: path, query: query, method: "DELETE", bodyData: nil)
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
        body: U,
        authorization: String?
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
        var request = makeRequest(path: path, query: query, method: "POST", bodyData: bodyData,
                                  authorization: authorization)
        request.timeoutInterval = 130
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        return try await openSSERequest(request, path: path)
    }

    func openMultipartSSE(
        _ path: String,
        query: [URLQueryItem]? = nil,
        fields: [String: String],
        files: [MultipartFile],
        authorization: String?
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
        var request = makeRequest(path: path, query: query, method: "POST", bodyData: body,
                                  authorization: authorization)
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
            if Self.logsTransportFailure(path: path, error: error) {
                ClientLogger.shared.error(
                    "api_failure",
                    details: ["endpoint": path, "error": String(describing: error)]
                )
            }
            throw APIError.network(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIError.badResponse
        }
        switch http.statusCode {
        case 200..<300:
            return data
        case 401:
            await handleUnauthorized(for: request)
            throw APIError.unauthorized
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
            if Self.logsTransportFailure(path: path, error: error) {
                ClientLogger.shared.error(
                    "api_failure",
                    details: ["endpoint": path, "error": String(describing: error)]
                )
            }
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
            await handleUnauthorized(for: request)
            throw APIError.unauthorized
        default:
            ClientLogger.shared.warn(
                "api_non2xx",
                details: [
                    "endpoint": path,
                    "status": http.statusCode,
                ]
            )
            let payload = try await Self.readChatFailure(bytes)
            if http.statusCode == 409 {
                let code = payload?.code ?? payload?.reason
                throw APIError.conflict(code: code)
            }
            throw ChatRequestRejected(status: http.statusCode, payload: payload)
        }
    }

    private static func readChatFailure(_ bytes: URLSession.AsyncBytes) async throws -> ChatErrorPayload? {
        var body = Data()
        do {
            for try await byte in bytes {
                guard body.count < 8_192 else { return nil }
                body.append(byte)
            }
        } catch {
            try Task.checkCancellation()
            // The HTTP status still resolves the turn if its body is truncated.
            return nil
        }
        return ChatErrorPayload.decode(body)
    }

    private func makeRequest(
        path: String,
        query: [URLQueryItem]?,
        method: String,
        bodyData: Data?,
        authorization: String? = APIClient.sessionAuthorization()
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
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.httpBody = bodyData
        return request
    }

    private func execute<T: Decodable>(_ request: URLRequest, path: String, quietStatuses: Set<Int> = []) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            // A cancelled request (a tab switch ended its task) is not a failure.
            if Self.logsTransportFailure(path: path, error: error) {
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
            await handleUnauthorized(for: request)
            throw APIError.unauthorized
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

    static func sessionAuthorization() -> String? {
        #if DEBUG
        // The injected token also works before a fresh simulator's first unlock.
        if let token = DebugSession.token { return "Bearer \(token)" }
        #endif
        return KeychainStore.loadSessionToken().map { "Bearer \($0)" }
    }

    static func matchesAuthorization(_ request: URLRequest, current: String?) -> Bool {
        guard let current else { return false }
        return request.value(forHTTPHeaderField: "Authorization") == current
    }

    @MainActor
    private func handleUnauthorized(for request: URLRequest) {
        // A request from a previous account can finish after another sign-in.
        guard Self.matchesAuthorization(request, current: Self.sessionAuthorization()) else { return }
        KeychainStore.deleteSessionToken()
        NotificationCenter.default.post(name: .apiUnauthorized, object: nil)
    }
}

private struct APIClientKey: EnvironmentKey {
    static let defaultValue = APIClient()
}

extension EnvironmentValues {
    var api: APIClient {
        get { self[APIClientKey.self] }
        set { self[APIClientKey.self] = newValue }
    }
}

/// A response's status and body, for routes whose error bodies the caller reads.
struct APIRawResponse {
    let status: Int
    let data: Data
}

extension APIClient {
    /// Sends a request and answers with the status and body of any response
    /// but a 401 (which signs the app out, as everywhere else). `execute`
    /// throws away a failure's body; Garmin Connect's errors carry the words
    /// to show, so they come through here. Nothing is logged: the body of a
    /// sign-in request holds a password.
    func rawRequest<U: Encodable>(_ method: String, _ path: String, body: U?) async throws -> APIRawResponse {
        var bodyData: Data?
        if let body {
            do { bodyData = try JSONEncoder().encode(body) } catch { throw APIError.decode(error) }
        }
        let request = makeRequest(path: path, query: nil, method: method, bodyData: bodyData)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIError.network(error)
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
        if http.statusCode == 401 {
            await handleUnauthorized(for: request)
            throw APIError.unauthorized
        }
        return APIRawResponse(status: http.statusCode, data: data)
    }
}
