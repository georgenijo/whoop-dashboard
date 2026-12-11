#if DEBUG
import XCTest
@testable import Coach

/// Coach Lab's demo: routing to the in-process fixtures, and how choosing a
/// device changes what the fake server then says. The unit tests run in the
/// Coach target, which is not a lab build, so every demo here starts with
/// `isLab: true` and the Coach default is checked to refuse.
final class DemoModeTests: XCTestCase {
    override func setUp() {
        super.setUp()
        DemoSession.end()
    }

    override func tearDown() {
        DemoSession.end()
        super.tearDown()
    }

    private func startDemo() {
        XCTAssertTrue(DemoSession.start(isLab: true))
    }

    /// An API client the way CoachApp builds one in the demo: the fixture
    /// session, aimed at the production host. Nothing reaches that host.
    private func demoAPI() -> APIClient { APIClient(session: UIFixtures.session) }

    private func loadDevices() async throws -> ConnectedDevices {
        let devices = try await DevicesService(api: demoAPI()).load()
        return try XCTUnwrap(devices)
    }

    private func dashboardScore() async throws -> Double? {
        let payload: DashboardPayload = try await demoAPI().get("/api/ios/dashboard")
        return payload.recoveryHero.score
    }

    // MARK: Routing

    func testCoachBuildRefusesTheDemo() {
        XCTAssertFalse(BuildVariant.isLab)
        XCTAssertFalse(DemoSession.start(), "the Coach build never starts a demo")
        XCTAssertFalse(DemoSession.isActive)
        XCTAssertTrue(UIFixtures.session === URLSession.shared, "no demo, no fixtures: the shared session")
    }

    func testDemoAnswersEveryRequestInProcess() async throws {
        startDemo()
        XCTAssertFalse(UIFixtures.session === URLSession.shared)
        let devices = try await DevicesService(api: demoAPI()).load()
        XCTAssertNotNil(devices, "the devices route answers, so Multiple devices is on")
        let threads: [ChatThread] = try await demoAPI().get("/api/threads")
        XCTAssertFalse(threads.isEmpty)
    }

    func testDemoStartsAsABrandNewPerson() async throws {
        startDemo()
        let devices = try await loadDevices()
        XCTAssertNil(devices.mainDevice)
        XCTAssertTrue(devices.devices.allSatisfy { !$0.connected && !$0.isMain })
        XCTAssertTrue(DevicesPresentation.needsOnboarding(devices, skipped: DeviceOnboardingState.skipped))
        XCTAssertTrue(DevicesPresentation.needsSetupPrompt(devices))
    }

    func testLeavingTheDemoForgetsEverything() async throws {
        startDemo()
        _ = await DemoDeviceOnboardingActions().connectWhoop()
        DeviceOnboardingState.skipped = true
        DemoSession.end()
        XCTAssertFalse(DemoSession.isActive)
        XCTAssertEqual(DemoSession.devices, .new)
        startDemo()
        XCTAssertEqual(DemoSession.devices, .new, "a second demo starts fresh")
        XCTAssertTrue(UIFixtures.session !== URLSession.shared)
    }

    // MARK: Choosing a device

    func testChoosingWhoopConnectsItAsMain() async throws {
        startDemo()
        let outcome = await DemoDeviceOnboardingActions().connectWhoop()
        XCTAssertEqual(outcome, .finished)
        let devices = try await loadDevices()
        XCTAssertEqual(devices.mainDevice, ConnectedDevice.whoopID)
        XCTAssertEqual(devices.device(ConnectedDevice.whoopID)?.connected, true)
        XCTAssertEqual(devices.device(ConnectedDevice.appleHealthID)?.connected, false)
        XCTAssertFalse(DevicesPresentation.needsSetupPrompt(devices))
        let score = try await dashboardScore()
        XCTAssertEqual(score, 71)
    }

    func testChoosingAppleHealthShowsVitalsWithNoRecoveryScore() async throws {
        startDemo()
        let outcome = await DemoDeviceOnboardingActions().connectAppleHealth()
        XCTAssertEqual(outcome, .finished)
        let devices = try await loadDevices()
        XCTAssertEqual(devices.mainDevice, ConnectedDevice.appleHealthID)
        XCTAssertEqual(devices.device(ConnectedDevice.whoopID)?.connected, false)
        let payload: DashboardPayload = try await demoAPI().get("/api/ios/dashboard")
        XCTAssertNil(payload.recoveryHero.score)
        XCTAssertNotNil(payload.recoveryHero.hrvMs)
        XCTAssertNotNil(payload.recoveryHero.rhrBpm)
        XCTAssertTrue(payload.recoveryTrend.isEmpty)
    }

    /// Today's range in the demo: a month of sleep and strain for every device.
    func testTheDemoHasAMonthOfSleepAndStrainForTheRange() async throws {
        startDemo()
        let sleep = try await SleepService(api: demoAPI()).load(range: .d30)
        let strain = try await StrainService(api: demoAPI()).load(range: .d30)
        XCTAssertEqual(sleep.durationTrend.count, 30)
        XCTAssertEqual(strain.strainTrend.count, 30)
        XCTAssertEqual(sleep.durationTrend.last?.date, DemoFixtures.today)
        XCTAssertEqual(strain.strainTrend.last?.date, DemoFixtures.today)
        XCTAssertTrue(sleep.durationTrend.allSatisfy { (5...10).contains($0.rawHours ?? 0) })
        XCTAssertTrue(strain.strainTrend.allSatisfy { (3...19).contains($0.raw ?? 0) })
        let longer = try await SleepService(api: demoAPI()).load(range: .d90)
        XCTAssertEqual(longer.durationTrend.count, 90)
    }

    func testChoosingGarminShowsARecoveryScoreCalculatedByCoach() async throws {
        startDemo()
        DemoSession.update { $0.choose(ConnectedDevice.garminID) }
        let payload: DashboardPayload = try await demoAPI().get("/api/ios/dashboard")
        XCTAssertEqual(payload.recoveryHero.score, 71)
        XCTAssertEqual(payload.recoveryHero.scoreNote, "Calculated by Coach from Garmin.")
        XCTAssertFalse(payload.recoveryTrend.isEmpty)
    }

    func testLaterIsRememberedInMemoryOnly() async throws {
        let stored = UserDefaults.standard.bool(forKey: "com.georgenijo.coach.deviceOnboardingSkipped")
        startDemo()
        DemoDeviceOnboardingActions().later()
        XCTAssertTrue(DeviceOnboardingState.skipped)
        let devices = try await loadDevices()
        XCTAssertFalse(DevicesPresentation.needsOnboarding(devices, skipped: DeviceOnboardingState.skipped))
        XCTAssertTrue(DevicesPresentation.needsSetupPrompt(devices), "Today keeps its setup prompt")
        DemoSession.end()
        XCTAssertEqual(UserDefaults.standard.bool(forKey: "com.georgenijo.coach.deviceOnboardingSkipped"), stored)
    }

    // MARK: Settings → Devices

    func testSettingsCanConnectAppleHealthAndSwitchTheMainDevice() async throws {
        startDemo()
        _ = await DemoDeviceOnboardingActions().connectWhoop()
        let service = DevicesService(api: demoAPI())

        // Connecting Apple Health from Settings asks HealthKit for nothing.
        let reloaded = try await service.connectAppleHealth(attempts: 1, pause: .zero)
        let connected = try XCTUnwrap(reloaded)
        XCTAssertEqual(connected.device(ConnectedDevice.appleHealthID)?.connected, true)
        XCTAssertEqual(connected.mainDevice, ConnectedDevice.whoopID, "connecting does not move the main device")

        let switched = try await service.setMain(ConnectedDevice.appleHealthID)
        XCTAssertEqual(switched.mainDevice, ConnectedDevice.appleHealthID)
        let scoreOnApple = try await dashboardScore()
        XCTAssertNil(scoreOnApple)
        let back = try await service.setMain(ConnectedDevice.whoopID)
        XCTAssertEqual(back.mainDevice, ConnectedDevice.whoopID)
        let scoreOnWhoop = try await dashboardScore()
        XCTAssertEqual(scoreOnWhoop, 71)
    }

    func testSwitchingToADeviceThatIsNotConnectedIsRefusedLikeTheServer() async throws {
        startDemo()
        _ = await DemoDeviceOnboardingActions().connectWhoop()
        do {
            _ = try await DevicesService(api: demoAPI()).setMain(ConnectedDevice.appleHealthID)
            XCTFail("expected a 409")
        } catch APIError.serverError(let code) {
            XCTAssertEqual(code, 409)
        }
        do {
            _ = try await DevicesService(api: demoAPI()).setMain(ConnectedDevice.garminID)
            XCTFail("expected a 409: Garmin can be main now, but it is not connected")
        } catch APIError.serverError(let code) {
            XCTAssertEqual(code, 409)
        }
        do {
            _ = try await DevicesService(api: demoAPI()).setMain("oura")
            XCTFail("expected a 400")
        } catch APIError.serverError(let code) {
            XCTAssertEqual(code, 400)
        }
        XCTAssertEqual(DemoSession.devices.main, ConnectedDevice.whoopID)
    }

    // MARK: Garmin

    func testChoosingGarminWithAnyTextConnectsItAsMainWithoutANetwork() async throws {
        startDemo()
        let outcome = await DemoDeviceOnboardingActions().connectGarmin(key: "not a real key")
        XCTAssertEqual(outcome, .finished)
        let devices = try await loadDevices()
        XCTAssertEqual(devices.mainDevice, ConnectedDevice.garminID)
        XCTAssertEqual(devices.device(ConnectedDevice.garminID)?.connected, true)
        XCTAssertEqual(devices.device(ConnectedDevice.garminID)?.canBeMain, true)
        XCTAssertEqual(devices.device(ConnectedDevice.whoopID)?.connected, false)
        XCTAssertFalse(DevicesPresentation.needsSetupPrompt(devices))
    }

    func testDemoGarminKeyFromSettingsConnectsAndCanBeSwitchedTo() async throws {
        startDemo()
        _ = await DemoDeviceOnboardingActions().connectWhoop()
        let service = DevicesService(api: demoAPI())
        try await service.connectGarmin(key: "anything")
        let connected = try await loadDevices()
        XCTAssertEqual(connected.device(ConnectedDevice.garminID)?.connected, true)
        XCTAssertEqual(connected.mainDevice, ConnectedDevice.whoopID, "connecting does not move the main device")
        let switched = try await service.setMain(ConnectedDevice.garminID)
        XCTAssertEqual(switched.mainDevice, ConnectedDevice.garminID)
        XCTAssertEqual(DevicesPresentation.mainChoices(switched).map(\.id), [ConnectedDevice.whoopID, ConnectedDevice.garminID])
    }

    func testDemoStateGarminTransitions() {
        var devices = DemoDevices.new
        XCTAssertEqual(devices.setMain(ConnectedDevice.garminID), 409)
        devices.connect(ConnectedDevice.garminID)
        XCTAssertEqual(devices.main, ConnectedDevice.garminID)
        XCTAssertEqual(devices.setMain(ConnectedDevice.garminID), 200)
        XCTAssertEqual(devices.setMain("oura"), 400)
    }

    func testStateTransitions() {
        var devices = DemoDevices.new
        devices.connect(ConnectedDevice.appleHealthID)
        XCTAssertEqual(devices.main, ConnectedDevice.appleHealthID, "the first connected device becomes main")
        devices.connect(ConnectedDevice.whoopID)
        XCTAssertEqual(devices.main, ConnectedDevice.appleHealthID)
        devices.choose(ConnectedDevice.whoopID)
        XCTAssertEqual(devices.main, ConnectedDevice.whoopID)
    }

    func testDemoOnboardingModeUsesTheDemoActions() {
        let api = APIClient(session: UIFixtures.session)
        XCTAssertTrue(DeviceOnboardingMode.demo.actions(api: api) is DemoDeviceOnboardingActions)
    }
}
#endif
