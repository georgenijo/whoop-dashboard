import XCTest
@testable import Coach

final class DevicesTests: XCTestCase {
    private let payload = #"""
    {"main_device":"whoop","devices":[
      {"id":"whoop","label":"Whoop","connected":true,"can_be_main":true,"is_main":true,"last_data_date":"2026-12-08"},
      {"id":"garmin","label":"Garmin","connected":false,"can_be_main":false,"is_main":false,"last_data_date":null},
      {"id":"apple_health","label":"Apple Health","connected":true,"can_be_main":true,"is_main":false,"last_data_date":"2026-12-07"},
      {"id":"oura","label":"Oura","connected":false,"can_be_main":true,"is_main":false,"last_data_date":null}
    ]}
    """#

    private func devices() throws -> ConnectedDevices {
        try JSONDecoder().decode(ConnectedDevices.self, from: Data(payload.utf8))
    }

    private var ctx: (Calendar, Locale) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return (calendar, Locale(identifier: "en_US"))
    }

    func testDecodesServerPayload() throws {
        let list = try devices()
        XCTAssertEqual(list.mainDevice, "whoop")
        XCTAssertEqual(list.devices.count, 4)
        XCTAssertEqual(list.device("apple_health")?.canBeMain, true)
        XCTAssertEqual(list.device("garmin")?.canBeMain, false)
        XCTAssertEqual(list.device("whoop")?.lastDataDate, "2026-12-08")
    }

    func testNullMainDeviceDecodes() throws {
        let json = #"{"main_device":null,"devices":[]}"#
        let none = try JSONDecoder().decode(ConnectedDevices.self, from: Data(json.utf8))
        XCTAssertNil(none.mainDevice)
    }

    func testSettingsListsWhoopAppleHealthAndGarminNeverOura() throws {
        XCTAssertEqual(DevicesPresentation.shown(try devices()).map(\.id), ["whoop", "apple_health", "garmin"])
    }

    func testMainChoicesAreConnectedAndMainCapableOnly() throws {
        XCTAssertEqual(DevicesPresentation.mainChoices(try devices()).map(\.id), ["whoop", "apple_health"])
    }

    func testSummaryNamesTheMainDeviceOrAsksForOne() throws {
        XCTAssertEqual(DevicesPresentation.summary(try devices()), "Main: Whoop")
        let none = ConnectedDevices(mainDevice: nil, devices: [])
        XCTAssertEqual(DevicesPresentation.summary(none), "Choose your main device")
    }

    func testDetailSentences() throws {
        let list = try devices()
        let (calendar, locale) = ctx
        XCTAssertEqual(DevicesPresentation.detail(list.device("whoop")!, calendar: calendar, locale: locale), "Last data Dec 8.")
        XCTAssertEqual(DevicesPresentation.detail(list.device("apple_health")!, calendar: calendar, locale: locale), "Last data Dec 7.")
        XCTAssertTrue(DevicesPresentation.detail(list.device("garmin")!).contains("personal API key"))
    }

    func testErrorsFromThePutAreExplained() {
        XCTAssertTrue(DevicesPresentation.message(for: APIError.serverError(409)).contains("Connect that device"))
        XCTAssertTrue(DevicesPresentation.message(for: APIError.serverError(400)).contains("can’t be your main"))
        XCTAssertTrue(DevicesPresentation.message(for: APIError.badResponse).contains("Couldn’t change"))
    }

    func testOnboardingOnlyForSomeoneWithoutAMainDeviceWhoHasNotSkipped() throws {
        let none = ConnectedDevices(mainDevice: nil, devices: [])
        XCTAssertTrue(DevicesPresentation.needsOnboarding(none, skipped: false))
        XCTAssertFalse(DevicesPresentation.needsOnboarding(none, skipped: true))
        XCTAssertFalse(DevicesPresentation.needsOnboarding(try devices(), skipped: false))
        // Feature off (the route 404s): nothing changes.
        XCTAssertFalse(DevicesPresentation.needsOnboarding(nil, skipped: false))
        XCTAssertFalse(DevicesPresentation.needsSetupPrompt(nil))
        XCTAssertTrue(DevicesPresentation.needsSetupPrompt(none))
    }

    func testSetMainEncodesTheServerKey() throws {
        struct Body: Encodable { let mainDevice: String
            enum CodingKeys: String, CodingKey { case mainDevice = "main_device" }
        }
        let data = try JSONEncoder().encode(Body(mainDevice: "apple_health"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])
        XCTAssertEqual(object, ["main_device": "apple_health"])
    }

    func testFeatureOffIsA404() {
        XCTAssertTrue(DevicesService.isFeatureOff(APIError.serverError(404)))
        XCTAssertFalse(DevicesService.isFeatureOff(APIError.serverError(500)))
        XCTAssertFalse(DevicesService.isFeatureOff(APIError.unauthorized))
    }

    // MARK: Vitals hero (no recovery score)

    private var todayCtx: TodayCopyContext {
        TodayCopyContext(locale: Locale(identifier: "en_US"), calendar: ctx.0)
    }

    func testNoScoreWithVitalsLeadsWithHRVWhenMultiDeviceIsOn() {
        let facts = TodayFacts(score: nil, hrv: 48.4, rhr: 55, vitalsHero: true)
        let hero = TodayCopy.hero(facts, context: todayCtx)
        XCTAssertEqual(hero.figure, "48")
        XCTAssertEqual(hero.unit, "ms")
        XCTAssertTrue(hero.hasReading)
        XCTAssertTrue(hero.isVitals)
        XCTAssertTrue(hero.rest?.contains("Resting heart rate 55 bpm") == true)
    }

    func testNoScoreAndOnlyRestingHeartRateLeadsWithIt() {
        let hero = TodayCopy.hero(TodayFacts(score: nil, rhr: 55, vitalsHero: true), context: todayCtx)
        XCTAssertEqual(hero.figure, "55")
        XCTAssertEqual(hero.unit, "bpm")
    }

    func testNoScoreNoVitalsKeepsTheEmptyHero() {
        let hero = TodayCopy.hero(TodayFacts(score: nil, vitalsHero: true), context: todayCtx)
        XCTAssertFalse(hero.hasReading)
        XCTAssertEqual(hero.figure, "—")
    }

    func testNoScoreWithVitalsKeepsTodaysHeroWhenMultiDeviceIsOff() {
        let hero = TodayCopy.hero(TodayFacts(score: nil, hrv: 48, rhr: 55), context: todayCtx)
        XCTAssertFalse(hero.hasReading)
        XCTAssertEqual(hero.unit, "%")
        XCTAssertEqual(hero.lead, "No reading yet.")
    }

    func testAScoreStillWins() {
        let hero = TodayCopy.hero(TodayFacts(score: 71, hrv: 48, rhr: 55, vitalsHero: true), context: todayCtx)
        XCTAssertEqual(hero.figure, "71")
        XCTAssertEqual(hero.unit, "%")
        XCTAssertFalse(hero.isVitals)
        XCTAssertNil(hero.note, "a Whoop score carries no note")
    }

    func testCoachCalculatedScoreSaysSo() {
        var facts = TodayFacts(score: 62, hrv: 48, rhr: 55, vitalsHero: true)
        facts.scoreNote = "Calculated by Coach from Apple Health."
        XCTAssertEqual(TodayCopy.hero(facts, context: todayCtx).note, "Calculated by Coach from Apple Health.")
        facts.isFallback = true
        XCTAssertEqual(TodayCopy.hero(facts, context: todayCtx).note, "Calculated by Coach from Apple Health.")
    }

    func testCalibratingVitalsHeroExplainsWhenTheScoreArrives() {
        let hero = TodayCopy.hero(TodayFacts(score: nil, hrv: 48, rhr: 55, vitalsHero: true), context: todayCtx)
        XCTAssertTrue(hero.rest?.contains("Coach’s recovery score appears after a few days of Apple Watch data.") == true)
        XCTAssertNil(hero.note)
    }

    func testDashboardDecodesTheScoreNote() throws {
        let json = #"{"score": 62, "hrv_ms": 48, "rhr_bpm": 55, "updated_at": null, "score_note": "Calculated by Coach from Apple Health."}"#
        let hero = try JSONDecoder().decode(DashboardPayload.RecoveryHero.self, from: Data(json.utf8))
        XCTAssertEqual(hero.scoreNote, "Calculated by Coach from Apple Health.")
        let old = try JSONDecoder().decode(DashboardPayload.RecoveryHero.self, from: Data(#"{"score": 62}"#.utf8))
        XCTAssertNil(old.scoreNote)
    }
}
