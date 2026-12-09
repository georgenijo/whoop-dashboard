import Network
import XCTest
@testable import Coach

final class ChatGPTConnectionTests: XCTestCase {
    func testRequestTargetParsesOnlyHTTPGetLines() {
        XCTAssertEqual(
            LoopbackCallbackListener.requestTarget("GET /auth/callback?code=a&state=b HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"),
            "/auth/callback?code=a&state=b"
        )
        XCTAssertNil(LoopbackCallbackListener.requestTarget("POST /auth/callback HTTP/1.1\r\n\r\n"))
        XCTAssertNil(LoopbackCallbackListener.requestTarget("garbage"))
        XCTAssertNil(LoopbackCallbackListener.requestTarget(""))
    }

    func testDecodesServerConnectionState() throws {
        let state = try JSONDecoder().decode(ChatGPTConnectionState.self, from: Data(#"{"status":"reauthorization_required","source":"app"}"#.utf8))
        XCTAssertEqual(state, ChatGPTConnectionState(status: .reauthorizationRequired, source: .app))
        let none = try JSONDecoder().decode(ChatGPTConnectionState.self, from: Data(#"{"status":"not_connected","source":null}"#.utf8))
        XCTAssertEqual(none.status, .notConnected)
        XCTAssertNil(none.source)
    }

    func testServerFailureCodesHaveReadableMessages() {
        for code in ["denied", "different_account", "expired", "no_pending", "invalid_callback", "unavailable", "unknown"] {
            XCTAssertFalse(ChatGPTConnectError.server(code).message.isEmpty, code)
        }
        XCTAssertEqual(ChatGPTConnectError.server("unknown").message, ChatGPTConnectError.server("unavailable").message)
    }

    /// The listener catches ChatGPT's loopback redirect and reports its query.
    func testLoopbackListenerDeliversCallbackQuery() async throws {
        let listener = try LoopbackCallbackListener()
        defer { listener.stop() }
        let received = expectation(description: "callback")
        var query: String?
        let port = try await listener.start { value in
            query = value
            received.fulfill()
        }
        XCTAssertGreaterThan(port, 0)

        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(port))!, using: .tcp)
        let responded = expectation(description: "response")
        var response = ""
        connection.stateUpdateHandler = { state in
            guard case .ready = state else { return }
            let request = "GET /auth/callback?code=fixture&state=s1 HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\n\r\n"
            connection.send(content: Data(request.utf8), completion: .contentProcessed { _ in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                    response = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                    responded.fulfill()
                }
            })
        }
        connection.start(queue: .global())
        await fulfillment(of: [received, responded], timeout: 5)
        connection.cancel()
        XCTAssertEqual(query, "?code=fixture&state=s1")
        XCTAssertTrue(response.hasPrefix("HTTP/1.1 200 OK"), response)
    }
}
