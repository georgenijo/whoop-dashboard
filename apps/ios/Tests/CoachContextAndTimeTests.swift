import XCTest
@testable import Coach

/// The model sheet's context figure reads the same numbers as the web's meter
/// (`apps/web/src/lib/coach/context-window.ts`), and a question's time reads
/// as the web writes it (`apps/web/src/lib/coach/message-time.ts`).
final class CoachContextAndTimeTests: XCTestCase {

    // MARK: Context window

    func testTheCatalogsWindowWinsAndOtherwiseTheModelFamilyDecides() {
        func window(_ pref: String, _ catalog: Int? = nil) -> Int {
            CoachContextWindow.window(modelPref: pref, catalogMaxInputTokens: catalog)
        }
        XCTAssertEqual(window("anthropic:claude-sonnet-5-5", 400_000), 400_000)
        XCTAssertEqual(window("anthropic:claude-sonnet-5-5", 0), 200_000, "a zero from the catalog is no figure")
        XCTAssertEqual(window("anthropic:claude-sonnet-5-5"), 200_000)
        XCTAssertEqual(window("cursor:sonnet-4.5"), 200_000)
        XCTAssertEqual(window("anthropic:claude-opus-4-6[1m]"), 1_000_000)
        XCTAssertEqual(window("cursor:claude-4-sonnet-1m"), 1_000_000)
        XCTAssertEqual(window("cursor:gemini-3-pro"), 1_048_576)
        XCTAssertEqual(window("cursor:gpt-5.5"), 272_000)
        XCTAssertEqual(window("cursor:gpt-4.1"), 1_047_576)
        XCTAssertEqual(window("cursor:composer-2"), 200_000, "an unknown model gets the smallest common window")
    }

    func testTheSelectionReadsItsModelsWindowFromTheCatalog() throws {
        let catalog = try JSONDecoder().decode(AnthropicModelCatalogPayload.self, from: Data("""
        {"status":"ready","models":[
          {"id":"claude-sonnet-5-5","display_name":"Claude Sonnet 5.5","thinking":"adaptive","efforts":["high"],"max_input_tokens":1000000},
          {"id":"claude-haiku-5-5","display_name":"Claude Haiku 5.5","thinking":"adaptive","efforts":["high"]}
        ]}
        """.utf8))
        func selection(_ pref: String) -> CoachModelSelection {
            CoachModelSelection(modelPref: pref, effort: .high, cursorStatus: .notConfigured, cursorModels: [],
                                anthropicStatus: catalog.status, anthropicModels: catalog.models)
        }
        XCTAssertEqual(selection("anthropic:claude-sonnet-5-5").contextWindow, 1_000_000)
        XCTAssertEqual(selection("anthropic:claude-haiku-5-5").contextWindow, 200_000, "no figure: the family table")
        XCTAssertEqual(selection("cursor:gpt-5.5").contextWindow, 272_000)
    }

    func testTheLevelTurnsAtThreeQuartersAndNineTenths() {
        XCTAssertEqual(CoachContextWindow.level(tokens: 149_999, window: 200_000), .ok)
        XCTAssertEqual(CoachContextWindow.level(tokens: 150_000, window: 200_000), .warn)
        XCTAssertEqual(CoachContextWindow.level(tokens: 179_999, window: 200_000), .warn)
        XCTAssertEqual(CoachContextWindow.level(tokens: 180_000, window: 200_000), .danger)
        XCTAssertEqual(CoachContextWindow.level(tokens: 1, window: 0), .danger)
    }

    func testCountsAreWrittenAsTheWebWritesThem() {
        let cases: [(Int, String)] = [
            (-5, "0"), (0, "0"), (850, "850"), (999, "999"), (1000, "1k"), (4200, "4.2k"), (4249, "4.2k"),
            (9960, "10k"), (42_000, "42k"), (42_499, "42k"), (200_000, "200k"), (999_499, "999k"),
            (999_500, "1M"), (1_000_000, "1M"), (1_048_576, "1M"), (1_200_000, "1.2M"),
        ]
        for (tokens, expected) in cases {
            XCTAssertEqual(CoachContextWindow.format(tokens), expected, "\(tokens)")
        }
    }

    func testTheCaptionNamesTheModelAndSaysWhenItIsFillingUp() {
        func reading(_ tokens: Int, approximate: Bool = false) -> CoachContextWindow.Reading {
            CoachContextWindow.reading(ChatThreadContext(tokens: tokens, approximate: approximate),
                                       window: 200_000, model: "Claude Sonnet 5.5")
        }
        XCTAssertEqual(reading(42_180).caption, "This conversation uses 42k of Claude Sonnet 5.5’s 200k tokens.")
        XCTAssertEqual(reading(42_180).level, .ok)
        XCTAssertEqual(reading(42_180).fraction, 0.2109, accuracy: 0.0001)
        XCTAssertEqual(reading(152_000).caption,
                       "Filling up: this conversation uses 152k of Claude Sonnet 5.5’s 200k tokens.")
        XCTAssertEqual(reading(183_000, approximate: true).caption,
                       "Nearly full: this conversation uses about 183k of Claude Sonnet 5.5’s 200k tokens.")
        XCTAssertEqual(reading(250_000).fraction, 1, "a figure past the window fills the bar, no further")
    }

    func testTheExactFigureIsReadOut() {
        func spoken(_ tokens: Int, approximate: Bool = false) -> String {
            CoachContextWindow.reading(ChatThreadContext(tokens: tokens, approximate: approximate),
                                       window: 200_000, model: "Claude Sonnet 5.5").spoken
        }
        XCTAssertEqual(spoken(42_180), "42,180 of 200,000 tokens, 21%")
        XCTAssertEqual(spoken(152_400), "Context is filling up. 152,400 of 200,000 tokens, 76%")
        XCTAssertEqual(spoken(183_000, approximate: true), "Context is nearly full. About 183,000 of 200,000 tokens, 92%")
    }

    func testAThreadCarriesItsFigureAndABadOneNeverCostsTheTranscript() throws {
        func detail(_ context: String?) throws -> ChatThreadDetail {
            let field = context.map { #","context":\#($0)"# } ?? ""
            return try JSONDecoder().decode(ChatThreadDetail.self, from: Data(
                #"{"thread":{"id":7,"title":"Long run"},"messages":[]\#(field)}"#.utf8))
        }
        XCTAssertEqual(try detail(#"{"tokens":42180,"approximate":false}"#).context,
                       ChatThreadContext(tokens: 42_180, approximate: false))
        XCTAssertEqual(try detail(#"{"tokens":42180,"approximate":true}"#).context?.approximate, true)
        XCTAssertEqual(try detail(#"{"tokens":42180}"#).context?.approximate, false)
        XCTAssertNil(try detail("null").context)
        XCTAssertNil(try detail(nil).context, "an older server sends no figure")
        let malformed = try detail(#"{"tokens":"many"}"#)
        XCTAssertNil(malformed.context)
        XCTAssertEqual(malformed.thread.title, "Long run")
    }

    func testARenamedCachedThreadKeepsItsFigure() {
        let cache = ChatTranscriptCache()
        cache.store(ChatThreadDetail(thread: .init(id: 3, title: "Old"), messages: [],
                                     context: ChatThreadContext(tokens: 9_000)), for: 3)
        cache.rename(3, to: "New")
        XCTAssertEqual(cache.transcript(for: 3)?.thread.title, "New")
        XCTAssertEqual(cache.transcript(for: 3)?.context, ChatThreadContext(tokens: 9_000))
    }

    // MARK: Question time

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    private func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    /// The system sets a narrow no-break space before AM/PM; compared as a space.
    private func short(_ asked: Date, now: Date) -> String {
        ChatMessageTime.label(asked, now: now, calendar: calendar, locale: Locale(identifier: "en_US"))
            .short.replacingOccurrences(of: "\u{202F}", with: " ")
    }

    func testAQuestionsTimeReadsAsTheWebWritesIt() {
        let now = date(2026, 12, 10, 15, 0)
        XCTAssertEqual(short(date(2026, 12, 10, 16, 12), now: now), "Today 4:12 PM")
        XCTAssertEqual(short(date(2026, 12, 9, 9, 3), now: now), "Yesterday 9:03 AM")
        XCTAssertEqual(short(date(2026, 12, 3, 16, 12), now: now), "Dec 3, 4:12 PM")
        XCTAssertEqual(short(date(2025, 12, 3, 16, 12), now: now), "Dec 3, 2025, 4:12 PM")
    }

    func testDaysTurnAtTheReadersMidnight() {
        let lateNight = date(2026, 12, 10, 23, 59)
        XCTAssertEqual(short(date(2026, 12, 10, 0, 30), now: lateNight), "Today 12:30 AM")
        XCTAssertEqual(short(date(2026, 12, 9, 23, 59), now: lateNight), "Yesterday 11:59 PM")
        XCTAssertEqual(short(date(2026, 12, 8, 23, 59), now: date(2026, 12, 10, 0, 1)), "Dec 8, 11:59 PM")
        XCTAssertEqual(short(date(2026, 12, 31, 20, 0), now: date(2027, 1, 1, 9, 0)), "Yesterday 8:00 PM",
                       "yesterday across a new year is still yesterday")
    }

    func testTheLongFormNamesTheWeekdayAndYear() {
        let full = ChatMessageTime.label(date(2025, 12, 3, 16, 12), now: date(2026, 12, 10, 15, 0),
                                         calendar: calendar, locale: Locale(identifier: "en_US")).full
        XCTAssertTrue(full.contains("Wednesday"), full)
        XCTAssertTrue(full.contains("December 3, 2025"), full)
        XCTAssertTrue(full.replacingOccurrences(of: "\u{202F}", with: " ").contains("4:12 PM"), full)
    }

    func testOnlyASavedQuestionHasATime() {
        let asked = date(2026, 12, 10, 16, 12)
        let question = ChatMessage(id: 1, role: .user, content: "How did I sleep?", createdAt: asked)
        let answer = ChatMessage(id: 2, role: .assistant, content: "Well.", createdAt: asked)
        XCTAssertEqual(ChatRowStyle.askedAt(.persisted(question)), asked)
        XCTAssertNil(ChatRowStyle.askedAt(.persisted(answer)))
        XCTAssertNil(ChatRowStyle.askedAt(.sent(id: UUID(), content: "How did I sleep?", attachments: [])))
        XCTAssertNil(ChatRowStyle.askedAt(.optimistic(id: UUID(), content: "How did I sleep?", attachments: [])))
    }
}
