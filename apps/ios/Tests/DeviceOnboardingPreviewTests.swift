import XCTest
@testable import Coach

/// Any request that reaches the network while a test runs is recorded.
private final class Tripwire: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var log: [String] = []

    static func reset() { lock.withLock { log = [] } }
    static var seen: [String] { lock.withLock { log } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.withLock { Self.log.append("\(request.httpMethod ?? "GET") \(request.url?.path ?? "")") }
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    override func stopLoading() {}
}

final class DeviceOnboardingPreviewTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Tripwire.reset()
        DeviceOnboardingState.skipped = false
    }

    override func tearDown() {
        DeviceOnboardingState.skipped = false
        super.tearDown()
    }

    private func trippedClient() -> APIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Tripwire.self]
        return APIClient(baseURL: URL(string: "https://example.invalid")!, session: URLSession(configuration: config))
    }

    func testPreviewWhoopFinishesWithoutAnyRequest() async {
        let actions = DeviceOnboardingMode.preview.actions(api: trippedClient())
        let outcome = await actions.connectWhoop()
        XCTAssertEqual(outcome, .finished)
        XCTAssertEqual(Tripwire.seen, [])
    }

    func testPreviewAppleHealthShowsThePendingScreenWithoutRequests() async {
        let actions = DeviceOnboardingMode.preview.actions(api: trippedClient())
        let outcome = await actions.connectAppleHealth()
        XCTAssertEqual(outcome, .stay(message: LiveDeviceOnboardingActions.appleHealthPendingMessage, appleHealthPending: true))
        XCTAssertEqual(Tripwire.seen, [])
    }

    func testPreviewGarminAcceptsAnyKeyWithoutAnyRequest() async {
        let actions = DeviceOnboardingMode.preview.actions(api: trippedClient())
        let outcome = await actions.connectGarmin(key: "anything at all")
        XCTAssertEqual(outcome, .finished)
        XCTAssertEqual(Tripwire.seen, [])
    }

    func testPreviewLaterDoesNotChangeTheStoredSkippedState() {
        let actions = DeviceOnboardingMode.preview.actions(api: trippedClient())
        actions.later()
        XCTAssertFalse(DeviceOnboardingState.skipped)
        XCTAssertEqual(Tripwire.seen, [])
    }

    func testPreviewPostsNoNotifications() async {
        let names: [Notification.Name] = [.coachDevicesDidChange, .coachDataDidSync]
        let counter = Counter()
        let tokens = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in counter.bump() }
        }
        defer { tokens.forEach(NotificationCenter.default.removeObserver) }
        let actions = DeviceOnboardingMode.preview.actions(api: trippedClient())
        _ = await actions.connectWhoop()
        _ = await actions.connectAppleHealth()
        actions.later()
        XCTAssertEqual(counter.value, 0)
    }

    func testLiveLaterIsRemembered() {
        DeviceOnboardingMode.live.actions(api: trippedClient()).later()
        XCTAssertTrue(DeviceOnboardingState.skipped)
    }

    func testModeSelectsTheMatchingActions() {
        XCTAssertTrue(DeviceOnboardingMode.preview.actions(api: trippedClient()) is PreviewDeviceOnboardingActions)
        XCTAssertTrue(DeviceOnboardingMode.live.actions(api: trippedClient()) is LiveDeviceOnboardingActions)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func bump() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}
