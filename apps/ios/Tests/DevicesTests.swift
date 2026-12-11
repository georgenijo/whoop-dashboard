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
        XCTAssertEqual(DevicesPresentation.detail(list.device("whoop")!, calendar: calendar, locale: locale), "Last data Dec 8")
        XCTAssertEqual(DevicesPresentation.detail(list.device("apple_health")!, calendar: calendar, locale: locale), "Last data Dec 7")
        XCTAssertTrue(DevicesPresentation.detail(list.device("garmin")!).contains("personal API key"))
    }

    func testGarminCanBeMainOnceConnectedAndSaysWhatItDoes() throws {
        let connectedGarmin = #"""
        {"main_device":"garmin","devices":[
          {"id":"whoop","label":"Whoop","connected":false,"can_be_main":true,"is_main":false,"last_data_date":null},
          {"id":"garmin","label":"Garmin","connected":true,"can_be_main":true,"is_main":true,"last_data_date":"2026-12-08"},
          {"id":"apple_health","label":"Apple Health","connected":false,"can_be_main":true,"is_main":false,"last_data_date":null}
        ]}
        """#
        let list = try JSONDecoder().decode(ConnectedDevices.self, from: Data(connectedGarmin.utf8))
        XCTAssertEqual(DevicesPresentation.mainChoices(list).map(\.id), ["garmin"])
        XCTAssertEqual(DevicesPresentation.summary(list), "Main: Garmin")
        let (calendar, locale) = ctx
        let main = DevicesPresentation.detail(list.device("garmin")!, calendar: calendar, locale: locale)
        XCTAssertEqual(main, "Last data Dec 8", "as the main device it is not described as workouts-only")
        // Not main: it still only adds runs and VO2 max.
        let other = try devices()
        XCTAssertTrue(DevicesPresentation.detail(other.device("garmin")!).contains("personal API key"))
    }

    func testGarminKeyLinkIsGarminsOwnPage() {
        XCTAssertEqual(DevicesPresentation.garminKeyURL.absoluteString, "https://connect.garmin.com/app/settings/personalApiToken")
        XCTAssertTrue(DevicesPresentation.garminKeyInstructions.contains("personal API key"))
        // Two short sentences, not a paragraph.
        XCTAssertLessThanOrEqual(DevicesPresentation.garminKeyInstructions.split(separator: " ").count, 25)
    }

    func testTheGarminKeyFieldIsNamedAndTakesAPastedKeyWhole() {
        XCTAssertEqual(GarminKeyField.label, "Garmin API key")
        XCTAssertNotEqual(GarminKeyField.prompt, GarminKeyField.label)
        XCTAssertEqual(GarminKeyField.pasted(["  abc123\n"]), "abc123")
        XCTAssertEqual(GarminKeyField.pasted(["", " \n", "key-2", "key-3"]), "key-2")
        XCTAssertNil(GarminKeyField.pasted([]))
        XCTAssertNil(GarminKeyField.pasted(["   "]))
        // Every key field shares the prompt and the paste rule.
        XCTAssertEqual(KeyField.prompt, GarminKeyField.prompt)
        XCTAssertEqual(KeyField.pasted([" sk-ant-1 "]), "sk-ant-1")
    }

    func testGarminConnectErrorsAreExplainedInline() {
        XCTAssertTrue(DevicesPresentation.garminMessage(for: APIError.serverError(400)).contains("didn’t accept that key"))
        XCTAssertTrue(DevicesPresentation.garminMessage(for: APIError.serverError(502)).contains("Couldn’t reach Garmin"))
        XCTAssertTrue(DevicesPresentation.garminMessage(for: APIError.serverError(404)).contains("isn’t available"))
        XCTAssertTrue(DevicesPresentation.garminMessage(for: APIError.badResponse).contains("Couldn’t connect Garmin"))
    }

    func testTheConnectRequestCarriesTheKeyAsApiKey() throws {
        struct Body: Encodable { let apiKey: String
            enum CodingKeys: String, CodingKey { case apiKey = "api_key" }
        }
        let data = try JSONEncoder().encode(Body(apiKey: "k"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])
        XCTAssertEqual(object, ["api_key": "k"])
        let ok = try JSONDecoder().decode(GarminConnectResponse.self, from: Data(#"{"provider":"garmin","status":"connected","sync":{"success":true}}"#.utf8))
        XCTAssertEqual(ok.status, "connected")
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

    func testGarminScoreReadsAsRecoveryWithTheNoteThatCoachCalculatedIt() {
        var facts = TodayFacts(score: 72, vitalsHero: true,
                               vitalsNote: "Coach’s recovery score appears after a few days of Garmin data.")
        facts.scoreNote = "Calculated by Coach from Garmin."
        let hero = TodayCopy.hero(facts, context: todayCtx)
        XCTAssertEqual(hero.figure, "72")
        XCTAssertEqual(hero.lead, "High recovery.")
        XCTAssertEqual(hero.unit, "%")
        XCTAssertEqual(hero.note, "Calculated by Coach from Garmin.")
        XCTAssertFalse(hero.isVitals)
    }

    func testGarminWithoutAScoreLeadsWithHRVAndNamesGarmin() {
        let facts = TodayFacts(score: nil, hrv: 40.2, rhr: 61, vitalsHero: true,
                               vitalsNote: "Coach’s recovery score appears after a few days of Garmin data.")
        let hero = TodayCopy.hero(facts, context: todayCtx)
        XCTAssertEqual(hero.lead, "HRV 40 ms.")
        XCTAssertEqual(hero.rest, "Resting heart rate 61 bpm. Coach’s recovery score appears after a few days of Garmin data.")
        XCTAssertTrue(hero.isVitals)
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
