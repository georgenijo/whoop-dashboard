import Foundation

/// Fuel's words and figures, kept apart from the views so they can be tested.
enum FuelCopy {
    struct Hero: Equatable {
        var figure: String
        var unit: String?
        var lead: String
        var rest: String?
        var quiet: String?
    }

    struct Row: Equatable, Identifiable {
        var id: String
        var figure: MarginRow.Figure
        var label: String
        var note: String?
    }

    // MARK: Hero

    /// "2,180": calories eaten so far. The caption names the figure, then
    /// says what is left and where the target comes from ("620 left of
    /// 2,800: 2,150 base and 650 for your 6.0 mi run."). The figure carries no
    /// unit: "kcal" beside five digits runs off a page.
    static func hero(_ day: FuelDay, isToday: Bool = true, context: TodayCopyContext = .current) -> Hero {
        let figure = context.number(day.totals.kcal.rounded())
        let quiet = day.profile?.trainingFor.map { "Training for \(lowercasedStart($0))." }
        let eatenLead = isToday ? "Calories eaten today." : "Calories eaten."
        guard let target = day.target else {
            return Hero(figure: figure, lead: eatenLead, rest: "Set your targets to see what’s left.", quiet: quiet)
        }
        let left = (target.kcal - day.totals.kcal).rounded()
        if day.meals.isEmpty {
            return Hero(figure: figure, lead: isToday ? "Nothing logged yet." : "Nothing logged.",
                        rest: targetSentence(isToday ? "Today asks for" : "The day asked for", target, context: context),
                        quiet: quiet)
        }
        let rest: String
        if abs(left) < 25 {
            rest = targetSentence("Right on", target, context: context)
        } else if left > 0 {
            rest = targetSentence("\(context.number(left)) left of", target, context: context)
        } else {
            rest = targetSentence("\(context.number(-left)) over", target, context: context)
        }
        return Hero(figure: figure, lead: eatenLead, rest: rest, quiet: quiet)
    }

    /// `prefix` and the day's target, with where it comes from: "620 left of
    /// 2,800: 2,150 base and 650 for your 6.0 mi run.", or "… of 2,150, a day
    /// without training."
    static func targetSentence(_ prefix: String, _ target: FuelTarget, context: TodayCopyContext = .current) -> String {
        let total = context.number(target.kcal.rounded())
        guard target.workoutKcal > 0, !target.workouts.isEmpty else {
            return "\(prefix) \(total), a day without training."
        }
        let base = context.number(target.baseKcal.rounded())
        let extra = context.number(target.workoutKcal.rounded())
        return "\(prefix) \(total): \(base) base and \(extra) for \(workoutPhrase(target.workouts, context: context))."
    }

    /// "your 6.0 mi run", "your run and lift", "3 workouts".
    static func workoutPhrase(_ workouts: [FuelWorkoutEnergy], context: TodayCopyContext = .current) -> String {
        if workouts.count == 1, let only = workouts.first {
            let sport = sessionNoun(only.sport)
            if let meters = only.distanceM, meters > 0 {
                let value = context.usesMiles ? meters / 1609.344 : meters / 1000
                return "your \(context.number(value, fractionDigits: 1...1)) \(context.usesMiles ? "mi" : "km") \(sport)"
            }
            return "your \(sport)"
        }
        if workouts.count == 2 {
            let names = workouts.map { sessionNoun($0.sport) }
            return names[0] == names[1] ? "two \(names[0])s" : "your \(names[0]) and \(names[1])"
        }
        return "\(workouts.count) workouts"
    }

    /// A session as a noun in a sentence: "run", "ride", "walk", or the sport.
    static func sessionNoun(_ sport: String) -> String {
        let key = sport.lowercased().replacingOccurrences(of: "-", with: "_")
        if key.contains("running") || key == "run" { return "run" }
        if key.contains("cycling") || key.contains("biking") || key == "ride" { return "ride" }
        if key.contains("walking") || key == "walk" { return "walk" }
        if key.contains("hiking") { return "hike" }
        if key.contains("swimming") || key == "swim" { return "swim" }
        return TrendsFormat.sportInSentence(sport)
    }

    private static func lowercasedStart(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return trimmed }
        // Only a leading article or "my" comes down ("A half marathon" → "a half
        // marathon"); anything else may be a name ("Boston half", "Ironman"), so
        // it stays as typed.
        let firstWord = trimmed.prefix { !$0.isWhitespace }.lowercased()
        guard first.isUppercase, ["a", "an", "the", "my", "another"].contains(firstWord) else { return trimmed }
        return first.lowercased() + trimmed.dropFirst()
    }

    // MARK: Macro rows

    /// Protein, carbs and fat: grams eaten, and how far from the target.
    static func macroRows(_ day: FuelDay, context: TodayCopyContext = .current) -> [Row] {
        let t = day.target
        return [
            macroRow(id: "protein", label: "Protein", eaten: day.totals.proteinG, target: t?.proteinG, floor: true, context: context),
            macroRow(id: "carbs", label: "Carbs", eaten: day.totals.carbsG, target: t?.carbsG, floor: false, context: context),
            macroRow(id: "fat", label: "Fat", eaten: day.totals.fatG, target: t?.fatG, floor: false, context: context),
        ]
    }

    /// `floor`: the target is a minimum (protein), so going past it is not "over".
    static func macroRow(id: String, label: String, eaten: Double, target: Double?, floor: Bool,
                         context: TodayCopyContext = .current) -> Row {
        let figure = MarginRow.Figure.value(context.number(eaten.rounded()), unit: "g")
        guard let target, target > 0 else { return Row(id: id, figure: figure, label: label, note: nil) }
        let goal = context.number(target.rounded())
        let gap = (target - eaten).rounded()
        let note: String
        if gap >= 1 {
            note = "\(context.number(gap)) g to go of \(goal)"
        } else if gap > -1 || floor {
            note = "Reached \(goal) g"
        } else {
            note = "\(context.number(-gap)) g over \(goal)"
        }
        return Row(id: id, figure: figure, label: label, note: note)
    }

    // MARK: Meals

    /// "Dinner, 7:42 PM · Dave’s Hot Chicken": a meal's heading.
    static func mealHeading(_ meal: FuelMealGroup, context: TodayCopyContext = .current) -> String {
        var parts = [meal.meal.title]
        if let time = time(meal.firstEatenAt, context: context) { parts[0] += ", \(time)" }
        if let place = meal.place, !place.isEmpty { parts.append(place) }
        return parts.joined(separator: " · ")
    }

    /// One logged food: its calories, its name, and how much and on whose numbers.
    static func entryRow(_ entry: FuelEntry, context: TodayCopyContext = .current) -> Row {
        Row(id: "entry-\(entry.id)", figure: .value(context.number(entry.kcal.rounded())), label: entry.name,
            note: [amount(entry.quantity, unit: entry.unit, context: context), sourceWords(entry.source)]
                .compactMap { $0 }.joined(separator: " · "))
    }

    /// "2 sliders", "½ regular", "1.5 cups".
    static func amount(_ quantity: Double, unit: String?, context: TodayCopyContext = .current) -> String? {
        let count: String
        switch quantity {
        case 0.5: count = "½"
        case 0.25: count = "¼"
        default: count = context.number(quantity, fractionDigits: 0...2)
        }
        guard let unit, !unit.isEmpty else { return quantity == 1 ? nil : "× \(count)" }
        // A unit with its own size ("6 oz fillet") reads alone for one, and
        // with a times sign otherwise, never as "1 6 oz fillet".
        if unit.first?.isNumber == true { return quantity == 1 ? unit : "\(count) × \(unit)" }
        return "\(count) \(quantity > 1 ? plural(unit) : unit)"
    }

    /// A plural for the simple units an estimate uses ("slider" → "sliders");
    /// units with a size in them ("1.5 oz cup") are left alone.
    static func plural(_ unit: String) -> String {
        guard unit.rangeOfCharacter(from: .decimalDigits) == nil, unit.count > 1, !unit.hasSuffix("s") else { return unit }
        if unit.hasSuffix("y"), let before = unit.dropLast().last, !"aeiou".contains(before) { return unit.dropLast() + "ies" }
        if unit.hasSuffix("ch") || unit.hasSuffix("sh") || unit.hasSuffix("x") { return unit + "es" }
        return unit + "s"
    }

    static func sourceWords(_ source: String) -> String? {
        switch source {
        case "published": return "Published numbers"
        case "label": return "From the label"
        case "photo_estimate": return "Estimated"
        default: return nil
        }
    }

    static func time(_ iso: String?, context: TodayCopyContext = .current) -> String? {
        guard let iso, let date = parseInstant(iso) else { return nil }
        let f = DateFormatter()
        f.locale = context.locale
        f.calendar = context.calendar
        f.timeZone = context.calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("jmm")
        return f.string(from: date)
    }

    static func parseInstant(_ iso: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
    }

    // MARK: Today

    /// The row on Today: calories eaten and what's left, or the one next step.
    static func todayRow(_ day: FuelDay, isToday: Bool = true, context: TodayCopyContext = .current) -> Row {
        if !isToday, day.meals.isEmpty {
            return Row(id: "fuel", figure: .value("—"), label: "Calories eaten", note: "Nothing logged")
        }
        guard let target = day.target else {
            let eaten = day.totals.kcal > 0 ? context.number(day.totals.kcal.rounded()) : "—"
            return Row(id: "fuel", figure: .value(eaten), label: "Fuel", note: "Set your targets")
        }
        guard !day.meals.isEmpty else {
            return Row(id: "fuel", figure: .value("—"), label: "Calories eaten",
                       note: "Nothing logged yet · \(context.number(target.kcal.rounded())) to eat")
        }
        let left = (target.kcal - day.totals.kcal).rounded()
        let goal = context.number(target.kcal.rounded())
        let note = left >= 25 ? "\(context.number(left)) left of \(goal)"
            : left > -25 ? "On target, \(goal)" : "\(context.number(-left)) over \(goal)"
        return Row(id: "fuel", figure: .value(context.number(day.totals.kcal.rounded())), label: "Calories eaten", note: note)
    }

    /// Today's grid cell: calories eaten, and what is left in a few words.
    /// `isToday` false is a day that has passed: with nothing logged it says so
    /// instead of what the day still asks for.
    static func caloriesCell(_ day: FuelDay, isToday: Bool = true, context: TodayCopyContext = .current) -> TodayCopy.Cell {
        if !isToday, day.meals.isEmpty {
            return TodayCopy.Cell(id: "fuel", figure: .value("—"), label: "Calories", note: "Nothing logged")
        }
        guard let target = day.target else {
            let eaten = day.totals.kcal > 0 ? context.number(day.totals.kcal.rounded()) : "—"
            return TodayCopy.Cell(id: "fuel", figure: .value(eaten), label: "Calories", note: "Set your targets")
        }
        guard !day.meals.isEmpty else {
            return TodayCopy.Cell(id: "fuel", figure: .value("—"), label: "Calories",
                                  note: "\(context.number(target.kcal.rounded())) to eat")
        }
        let left = (target.kcal - day.totals.kcal).rounded()
        let note = left >= 25 ? "\(context.number(left)) left" : left > -25 ? "On target" : "\(context.number(-left)) over"
        return TodayCopy.Cell(id: "fuel", figure: .value(context.number(day.totals.kcal.rounded())), label: "Calories", note: note)
    }

    // MARK: Ground

    struct Ground: Equatable {
        var samples: [LandformShape.Sample]
        var days: Int
        var average: Double?
        var averageLabel: String?
        var startLabel: String
    }

    /// The last two finished weeks of calories eaten, oldest first, ending
    /// yesterday: a day still being eaten would read as a dip. Nil with fewer
    /// than three days logged.
    static func ground(_ day: FuelDay, context: TodayCopyContext = .current) -> Ground? {
        guard let today = CalendarDay(key: day.date) else { return nil }
        let days = 14
        let samples: [LandformShape.Sample] = day.history.compactMap { point in
            guard let d = CalendarDay(key: point.date), point.kcal > 0 else { return nil }
            let back = Int((today.date.timeIntervalSince(d.date) / 86_400).rounded())
            let index = days - back
            return (0 ..< days).contains(index) ? .init(day: index, value: point.kcal) : nil
        }
        guard samples.count >= 3 else { return nil }
        let average = samples.map(\.value).reduce(0, +) / Double(samples.count)
        return Ground(samples: samples, days: days, average: average,
                      averageLabel: "Average \(context.number(average.rounded())) kcal",
                      startLabel: today.adding(days: -days).monthDay(context.locale))
    }

    // MARK: Logging

    /// "Logged 2 items to dinner.": said after a log, and the Undo link's subject.
    static func loggedLine(items: Int, meal: FuelMeal) -> String {
        "Logged \(items == 1 ? "1 item" : "\(items) items") to \(meal.title.lowercased())."
    }

    /// The review's caption: "1,650 kcal in 2 items. Check the amounts, then log."
    static func reviewCaption(_ estimate: FuelEstimate, context: TodayCopyContext = .current) -> String {
        let kept = estimate.items.filter { $0.quantity > 0 }
        let kcal = context.number(estimate.total.kcal.rounded())
        let items = kept.count == 1 ? "1 item" : "\(kept.count) items"
        return "\(kcal) kcal in \(items). Check the amounts, then log."
    }

    /// A food in the review: what one unit is and how sure the estimate is.
    static func reviewNote(_ item: FuelEstimateItem, context: TodayCopyContext = .current) -> String {
        if item.quantity == 0 { return "Removed" }
        var parts: [String] = []
        if let amount = amount(item.quantity, unit: item.unit, context: context) { parts.append(amount) }
        if let title = item.sourceTitle, !title.isEmpty, item.source == "published" || item.source == "label" {
            parts.append(title)
        } else if let words = sourceWords(item.source) {
            parts.append(words)
        }
        var line = parts.joined(separator: " · ")
        if let note = item.note, !note.isEmpty { line += line.isEmpty ? note : "\n\(note)" }
        return line
    }

    /// What an inference failure tells the person to do.
    static func failureLine(_ failure: FuelEstimateFailure) -> String { failure.message }
}
