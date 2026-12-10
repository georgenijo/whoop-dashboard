import XCTest
@testable import Coach

/// Answers the two calls the live Garmin step makes and records them.
private final class GarminStub: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var log: [(method: String, path: String, body: String)] = []
    nonisolated(unsafe) private static var connectStatus = 200
    nonisolated(unsafe) private static var mainStatus = 200

    static func reset(connect: Int = 200, main: Int = 200) {
        lock.withLock {
            log = []
            connectStatus = connect
            mainStatus = main
        }
    }
    static var seen: [(method: String, path: String, body: String)] { lock.withLock { log } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path ?? ""
        var bodyText = ""
        if let data = request.httpBody {
            bodyText = String(decoding: data, as: UTF8.self)
        } else if let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                data.append(buffer, count: n)
            }
            stream.close()
            bodyText = String(decoding: data, as: UTF8.self)
        }
        let (status, body): (Int, String) = Self.lock.withLock {
            Self.log.append((request.httpMethod ?? "GET", path, bodyText))
            switch path {
            case "/api/connectors/garmin":
                return (Self.connectStatus, Self.connectStatus == 200 ? #"{"provider":"garmin","status":"connected"}"# : #"{"error":"key_rejected"}"#)
            case "/api/me/devices":
                return (Self.mainStatus, Self.mainStatus == 200 ? #"{"main_device":"garmin","devices":[]}"# : #"{"error":"not_connected"}"#)
            default:
                return (404, #"{"error":"not found"}"#)
            }
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class GarminOnboardingTests: XCTestCase {
    override func setUp() {
        super.setUp()
        GarminStub.reset()
    }

    private func client() -> APIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GarminStub.self]
        return APIClient(baseURL: URL(string: "https://example.invalid")!, session: URLSession(configuration: config))
    }

    func testConnectsWithTheTrimmedKeyThenMakesGarminTheMainDevice() async {
        let outcome = await LiveDeviceOnboardingActions(api: client()).connectGarmin(key: "  my-key \n")
        XCTAssertEqual(outcome, .finished)
        let seen = GarminStub.seen
        XCTAssertEqual(seen.map { "\($0.method) \($0.path)" }, ["POST /api/connectors/garmin", "PUT /api/me/devices"])
        XCTAssertEqual(seen[0].body, #"{"api_key":"my-key"}"#)
        XCTAssertEqual(seen[1].body, #"{"main_device":"garmin"}"#)
    }

    func testARejectedKeyStaysWithTheErrorAndNeverSetsTheMainDevice() async {
        GarminStub.reset(connect: 400)
        let outcome = await LiveDeviceOnboardingActions(api: client()).connectGarmin(key: "bad")
        guard case .stay(let message, let pending) = outcome else { return XCTFail("expected .stay, got \(outcome)") }
        XCTAssertTrue(message?.contains("didn’t accept that key") == true)
        XCTAssertFalse(pending)
        XCTAssertEqual(GarminStub.seen.map(\.path), ["/api/connectors/garmin"])
    }

    func testAConnectedKeyThatCannotBecomeMainSaysSoAndOffersContinue() async {
        GarminStub.reset(main: 409)
        let outcome = await LiveDeviceOnboardingActions(api: client()).connectGarmin(key: "good")
        XCTAssertEqual(outcome, .stay(message: DevicesPresentation.garminNotMainMessage, appleHealthPending: true))
    }

    func testTheOnboardingModeUsesTheLiveActionsToConnectGarmin() {
        XCTAssertTrue(DeviceOnboardingMode.live.actions(api: client()) is LiveDeviceOnboardingActions)
    }
}
