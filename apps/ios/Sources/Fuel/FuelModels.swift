import Foundation

/// Fuel: what was eaten against what the day asks for. Coach Lab only for now
/// (`BuildVariant.isLab`); the server routes are `/api/fuel*`.
///
/// Every estimate runs on the person's own Coach model and key. Nothing is
/// logged until they say so: the sheet shows the estimate and logs on "Log",
/// and Coach asks before it calls `log_food`.

enum FuelMeal: String, Codable, CaseIterable, Identifiable, Hashable {
    case breakfast, lunch, dinner, snack

    var id: String { rawValue }

    var title: String {
        switch self {
        case .breakfast: return "Breakfast"
        case .lunch: return "Lunch"
        case .dinner: return "Dinner"
        case .snack: return "Snack"
        }
    }

    /// The meal a moment most likely is, by the person's own clock: the same
    /// bands the server uses when the sheet sends none.
    static func at(_ date: Date, calendar: Calendar = .current) -> FuelMeal {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = (parts.hour ?? 12) * 60 + (parts.minute ?? 0)
        switch minutes {
        case 240 ..< 630: return .breakfast
        case 630 ..< 900: return .lunch
        case 900 ..< 1020: return .snack
        case 1020 ..< 1320: return .dinner
        default: return .snack
        }
    }
}

enum FuelGoal: String, Codable, CaseIterable, Identifiable, Hashable {
    case train, lose, gain, track

    var id: String { rawValue }
}

struct FuelMacros: Codable, Equatable, Hashable {
    var kcal: Double
    var proteinG: Double
    var carbsG: Double
    var fatG: Double

    static let zero = FuelMacros(kcal: 0, proteinG: 0, carbsG: 0, fatG: 0)

    enum CodingKeys: String, CodingKey {
        case kcal
        case proteinG = "protein_g"
        case carbsG = "carbs_g"
        case fatG = "fat_g"
    }

    func times(_ quantity: Double) -> FuelMacros {
        FuelMacros(kcal: kcal * quantity, proteinG: proteinG * quantity, carbsG: carbsG * quantity, fatG: fatG * quantity)
    }

    static func + (a: FuelMacros, b: FuelMacros) -> FuelMacros {
        FuelMacros(kcal: a.kcal + b.kcal, proteinG: a.proteinG + b.proteinG, carbsG: a.carbsG + b.carbsG, fatG: a.fatG + b.fatG)
    }
}

struct FuelProfile: Codable, Equatable {
    var goal: FuelGoal
    var weightKg: Double?
    var trainingFor: String?
    var baseKcal: Int
    var baseSource: String?
    var proteinG: Int
    var fatG: Int

    enum CodingKeys: String, CodingKey {
        case goal
        case weightKg = "weight_kg"
        case trainingFor = "training_for"
        case baseKcal = "base_kcal"
        case baseSource = "base_source"
        case proteinG = "protein_g"
        case fatG = "fat_g"
    }
}

/// The first-run numbers the server suggests for a goal.
struct FuelSuggestion: Codable, Equatable {
    var goal: FuelGoal
    var restDayKcal: Int
    var baseKcal: Int
    var baseSource: String
    var weightKg: Double?
    var proteinG: Int
    var fatG: Int

    enum CodingKeys: String, CodingKey {
        case goal
        case restDayKcal = "rest_day_kcal"
        case baseKcal = "base_kcal"
        case baseSource = "base_source"
        case weightKg = "weight_kg"
        case proteinG = "protein_g"
        case fatG = "fat_g"
    }
}

struct FuelWorkoutEnergy: Codable, Equatable {
    var id: String
    var sport: String
    var kcal: Double
    var distanceM: Double?

    enum CodingKeys: String, CodingKey {
        case id, sport, kcal
        case distanceM = "distance_m"
    }
}

struct FuelTarget: Codable, Equatable {
    var kcal: Double
    var baseKcal: Double
    var workoutKcal: Double
    var workouts: [FuelWorkoutEnergy]
    var proteinG: Double
    var carbsG: Double
    var fatG: Double

    enum CodingKeys: String, CodingKey {
        case kcal, workouts
        case baseKcal = "base_kcal"
        case workoutKcal = "workout_kcal"
        case proteinG = "protein_g"
        case carbsG = "carbs_g"
        case fatG = "fat_g"
    }
}

struct FuelEntry: Codable, Equatable, Identifiable {
    var id: Int
    var date: String
    var eatenAt: String?
    var meal: FuelMeal
    var name: String
    var quantity: Double
    var unit: String?
    var kcal: Double
    var proteinG: Double
    var carbsG: Double
    var fatG: Double
    var source: String
    var sourceTitle: String?
    var confidence: String?
    var place: String?
    var estimateId: String?

    enum CodingKeys: String, CodingKey {
        case id, date, meal, name, quantity, unit, kcal, source, confidence, place
        case eatenAt = "eaten_at"
        case proteinG = "protein_g"
        case carbsG = "carbs_g"
        case fatG = "fat_g"
        case sourceTitle = "source_title"
        case estimateId = "estimate_id"
    }
}

struct FuelMealGroup: Codable, Equatable, Identifiable {
    var meal: FuelMeal
    var kcal: Double
    var proteinG: Double
    var carbsG: Double
    var fatG: Double
    var firstEatenAt: String?
    var place: String?
    var entries: [FuelEntry]

    var id: String { meal.rawValue }

    enum CodingKeys: String, CodingKey {
        case meal, kcal, place, entries
        case proteinG = "protein_g"
        case carbsG = "carbs_g"
        case fatG = "fat_g"
        case firstEatenAt = "first_eaten_at"
    }
}

struct FuelHistoryDay: Codable, Equatable {
    var date: String
    var kcal: Double
}

/// One day of Fuel, as `GET /api/fuel` answers.
struct FuelDay: Codable, Equatable {
    var date: String
    var profile: FuelProfile?
    var suggestion: FuelSuggestion?
    var target: FuelTarget?
    var totals: FuelMacros
    var meals: [FuelMealGroup]
    var history: [FuelHistoryDay]
}

/// One food as the estimate read it: per-unit figures and how many were eaten.
struct FuelEstimateItem: Codable, Equatable, Identifiable {
    var id: Int { index }
    /// Position in the estimate; set after decoding.
    var index = 0
    var name: String
    var quantity: Double
    var unit: String?
    var step: Double
    var perUnit: FuelMacros
    var source: String
    var sourceTitle: String?
    var sourceUrl: String?
    var confidence: String?
    var note: String?

    var total: FuelMacros { perUnit.times(quantity) }

    enum CodingKeys: String, CodingKey {
        case name, quantity, unit, step, source, confidence, note
        case perUnit = "per_unit"
        case sourceTitle = "source_title"
        case sourceUrl = "source_url"
    }
}

struct FuelEstimate: Codable, Equatable {
    var estimateId: String
    var place: String?
    var meal: FuelMeal
    var date: String
    var eatenAt: String
    var items: [FuelEstimateItem]

    enum CodingKeys: String, CodingKey {
        case place, meal, date, items
        case estimateId = "estimate_id"
        case eatenAt = "eaten_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        estimateId = try c.decode(String.self, forKey: .estimateId)
        place = try c.decodeIfPresent(String.self, forKey: .place)
        meal = try c.decode(FuelMeal.self, forKey: .meal)
        date = try c.decode(String.self, forKey: .date)
        eatenAt = try c.decode(String.self, forKey: .eatenAt)
        items = try c.decode([FuelEstimateItem].self, forKey: .items).enumerated().map { offset, item in
            var item = item
            item.index = offset
            return item
        }
    }

    /// What the items add up to with the quantities as they stand.
    var total: FuelMacros { items.reduce(.zero) { $0 + $1.total } }
}

/// Why an estimate could not be made, as the server says it.
struct FuelEstimateFailure: Codable, Equatable, Error {
    var reason: String
    var provider: String?
    var message: String
}

/// What came back from logging: the day as it now stands.
struct FuelLogged: Decodable {
    var ids: [Int]
    var deduped: Bool?
    var day: FuelDay
}

struct FuelUndone: Decodable {
    var removed: Int
    var day: FuelDay
}

struct FuelProfileAnswer: Decodable {
    var profile: FuelProfile?
    var suggestion: FuelSuggestion?
}

struct FuelProfileSaved: Decodable {
    var profile: FuelProfile
    var target: FuelTarget?
}

/// The routes behind Fuel.
struct FuelService {
    let api: APIClient

    func day(date: String? = nil, summary: Bool = false) async throws -> FuelDay {
        var query: [URLQueryItem] = []
        if let date { query.append(URLQueryItem(name: "date", value: date)) }
        if summary { query.append(URLQueryItem(name: "summary", value: "1")) }
        return try await api.get("/api/fuel", query: query.isEmpty ? nil : query)
    }

    func suggestion(goal: FuelGoal) async throws -> FuelProfileAnswer {
        try await api.get("/api/fuel/profile", query: [URLQueryItem(name: "goal", value: goal.rawValue)])
    }

    struct ProfileBody: Encodable {
        var goal: FuelGoal
        var baseKcal: Int
        var proteinG: Int
        var fatG: Int
        var weightKg: Double?
        var trainingFor: String?
        var baseSource: String?

        enum CodingKeys: String, CodingKey {
            case goal
            case baseKcal = "base_kcal"
            case proteinG = "protein_g"
            case fatG = "fat_g"
            case weightKg = "weight_kg"
            case trainingFor = "training_for"
            case baseSource = "base_source"
        }
    }

    func saveProfile(_ body: ProfileBody) async throws -> FuelProfileSaved {
        try await api.put("/api/fuel/profile", body: body)
    }

    struct LogItem: Encodable {
        var name: String
        var quantity: Double
        var unit: String?
        var step: Double
        var perUnit: FuelMacros
        var source: String
        var sourceTitle: String?
        var sourceUrl: String?
        var confidence: String?
        var note: String?

        enum CodingKeys: String, CodingKey {
            case name, quantity, unit, step, source, confidence, note
            case perUnit = "per_unit"
            case sourceTitle = "source_title"
            case sourceUrl = "source_url"
        }

        init(_ item: FuelEstimateItem) {
            name = item.name
            quantity = item.quantity
            unit = item.unit
            step = item.step
            perUnit = item.perUnit
            source = item.source
            sourceTitle = item.sourceTitle
            sourceUrl = item.sourceUrl
            confidence = item.confidence
            note = item.note
        }
    }

    struct LogBody: Encodable {
        var date: String
        var meal: FuelMeal
        var eatenAt: String?
        var place: String?
        var estimateId: String?
        var items: [LogItem]

        enum CodingKeys: String, CodingKey {
            case date, meal, place, items
            case eatenAt = "eaten_at"
            case estimateId = "estimate_id"
        }
    }

    /// Logs the estimate with the quantities the person settled on. Logging
    /// one estimate twice answers with what the first time logged.
    func log(_ estimate: FuelEstimate, meal: FuelMeal) async throws -> FuelLogged {
        try await api.post("/api/fuel/entries", body: LogBody(
            date: estimate.date, meal: meal, eatenAt: estimate.eatenAt, place: estimate.place,
            estimateId: estimate.estimateId, items: estimate.items.map(LogItem.init)))
    }

    func undo(estimateId: String) async throws -> FuelUndone {
        try await api.delete("/api/fuel/entries", query: [URLQueryItem(name: "estimate_id", value: estimateId)])
    }

    func delete(entry id: Int) async throws {
        let _: APIEmptyResponse = try await api.delete("/api/fuel/entries/\(id)")
    }

    /// What the estimate stream says as it goes.
    enum EstimateEvent: Equatable {
        case reading(String)
        case estimate(FuelEstimate)
        case failed(FuelEstimateFailure)
    }

    struct EstimateRequest {
        var photos: [Data]
        var note: String
        var meal: FuelMeal
        var date: String?
        var eatenAt: Date
        /// "Anything off?": the correction and the estimate it corrects.
        var correction: String?
        var previous: FuelEstimate?
    }

    /// Reads a meal from photos and a note on the person's own Coach model.
    /// Calls `onEvent` for each line of progress and once with the result.
    func estimate(_ request: EstimateRequest, onEvent: @MainActor (EstimateEvent) -> Void) async throws {
        var fields: [String: String] = [
            "meal": request.meal.rawValue,
            "eaten_at": ISO8601DateFormatter().string(from: request.eatenAt),
        ]
        let note = request.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { fields["note"] = note }
        if let date = request.date { fields["date"] = date }
        if let correction = request.correction?.trimmingCharacters(in: .whitespacesAndNewlines), !correction.isEmpty,
           let previous = request.previous {
            fields["correction"] = correction
            let body = PreviousBody(place: previous.place, items: previous.items.map(LogItem.init))
            if let data = try? JSONEncoder().encode(body), let json = String(data: data, encoding: .utf8) {
                fields["previous"] = json
            }
        }
        let files = request.photos.enumerated().map { offset, data in
            MultipartFile(fieldName: "photo", filename: "meal-\(offset + 1).jpg", mimeType: "image/jpeg", data: data)
        }
        let (_, lines) = try await api.openMultipartSSE("/api/fuel/estimate", fields: fields, files: files,
                                                        authorization: APIClient.sessionAuthorization())
        var parser = SSEEventParser()
        let decoder = JSONDecoder()
        for try await line in lines {
            guard let frame = parser.consume(line) else { continue }
            let data = Data(frame.data.utf8)
            switch frame.name {
            case "reading":
                if let reading = try? decoder.decode(ReadingLine.self, from: data) { await onEvent(.reading(reading.line)) }
            case "estimate":
                await onEvent(.estimate(try decoder.decode(FuelEstimate.self, from: data)))
                return
            case "error":
                await onEvent(.failed(try decoder.decode(FuelEstimateFailure.self, from: data)))
                return
            default:
                continue
            }
        }
        await onEvent(.failed(FuelEstimateFailure(reason: "unavailable", provider: nil,
                                                  message: "The estimate stopped before it finished. Try again.")))
    }

    private struct ReadingLine: Decodable { var line: String }
    private struct PreviousBody: Encodable {
        var place: String?
        var items: [LogItem]
    }
}

extension Notification.Name {
    /// Food was logged, undone or deleted: Today's row reloads.
    static let coachFuelDidChange = Notification.Name("com.georgenijo.coach.fuelDidChange")
}
