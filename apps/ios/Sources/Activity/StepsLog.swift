import Foundation

/// The Activity log's Steps lens: everyday walking from the daily step count
/// rather than recorded walk sessions.
///
/// - hero: this week's daily average ("8,412", "Steps a day, this week"), with the week's total
///   steps and walking distance on the quiet line;
/// - rows: one per day, newest first: "12,480 steps" over "5.8 mi"; a
///   10,000-step day is bold;
/// - ground: the 12-week series of daily averages;
/// - history: earlier weeks, each heading opening Steps history.
enum StepsLogBuilder {
    /// A day at or over this many steps gets a bold label.
    static let goodDay = 10_000

    static func build(weeks: [ActivityPayload.Week], stepsByWeek: [ActivityPayload.WeekSteps], today: CalendarDay,
                      context: ActivityLogBuilder.Context) -> ActivityLogModel {
        let currentStart = today.weekStart.key
        // This week, or last week until today has a count.
        let heroIndex: Int = {
            guard let first = weeks.first, first.steps.isEmpty, weeks.count > 1, !weeks[1].steps.isEmpty else { return 0 }
            return 1
        }()
        let hero = weeks.indices.contains(heroIndex) ? weeks[heroIndex] : nil
        let anySteps = weeks.contains { !$0.steps.isEmpty } || stepsByWeek.contains { ($0.avgSteps ?? 0) > 0 }

        var rows = rowsFor(hero?.steps ?? [], context: context)
        var heroModel = heroText(hero, today: today, context: context)
        if rows.isEmpty, !anySteps {
            // Nothing to count at all: the one line that says what to do.
            rows = [.init(id: "steps-empty", label: "No step data yet. Connect Apple Health in Settings.",
                          note: nil, kind: .quiet, hard: false, openId: nil)]
        } else if rows.isEmpty || heroIndex == 1 {
            // Said under the figure, not as a row between a heading and its days.
            heroModel.rest = "No steps yet this week."
        }

        let history: [ActivityLogModel.Week] = weeks.enumerated()
            .filter { $0.offset > heroIndex && !$0.element.steps.isEmpty }
            .map { _, week in
                .init(id: "steps-\(week.start)", heading: heading(week, context: context),
                      rows: rowsFor(week.steps, context: context))
            }

        return ActivityLogModel(
            hero: heroModel,
            heroRows: rows,
            history: history,
            landform: landform(series: stepsByWeek, heroIsCurrent: hero?.start == currentStart,
                               currentStart: currentStart, context: context),
            heroIsPastWeek: heroIndex == 1)
    }

    // MARK: Pieces

    /// "8,412", the locale's grouping.
    static func count(_ n: Int, locale: Locale) -> String {
        LocalizedNumberFormatterCache.string(from: Double(n), minDigits: 0, maxDigits: 0, grouping: true, locale: locale)
    }

    /// Total steps and walking distance for a run of days; distance is nil
    /// when no day carries one.
    static func totals(_ days: [ActivityPayload.DaySteps]) -> (steps: Int, average: Int, meters: Double?) {
        let steps = days.reduce(0) { $0 + $1.steps }
        let distances = days.compactMap(\.distanceM)
        let average = days.isEmpty ? 0 : Int((Double(steps) / Double(days.count)).rounded())
        return (steps, average, distances.isEmpty ? nil : distances.reduce(0, +))
    }

    static func heroText(_ week: ActivityPayload.Week?, today: CalendarDay,
                         context: ActivityLogBuilder.Context) -> ActivityLogModel.Hero {
        guard let week, !week.steps.isEmpty else {
            return .init(figure: "0", unit: nil, lead: "Steps a day, this week", quiet: nil)
        }
        let lead = ActivityLogBuilder.heroLead(weekStart: week.start, today: today, locale: context.locale)
        let t = totals(week.steps)
        var quiet = ["\(count(t.steps, locale: context.locale)) steps"]
        if let meters = t.meters, meters > 0 {
            quiet.append(context.units.distanceWithUnit(meters: meters, fractionDigits: 1))
        }
        // No unit beside the figure: "8,412 steps" is too wide for a phone's
        // hero, so the caption names it.
        return .init(figure: count(t.average, locale: context.locale), unit: nil,
                     lead: "Steps a day, \(lead.lowercased())", quiet: quiet.joined(separator: " · "))
    }

    /// "November 23 to 29" and "Average 8,412 a day · 27.4 mi"; tapping opens Steps history.
    static func heading(_ week: ActivityPayload.Week, context: ActivityLogBuilder.Context) -> ActivityLogModel.Heading {
        let locale = context.locale
        let title = (CalendarDay(key: week.start).flatMap { s in
            CalendarDay(key: week.end).map { CalendarDay.weekRange(start: s, end: $0, locale: locale) }
        }) ?? week.start
        let t = totals(week.steps)
        var parts = ["Average \(count(t.average, locale: locale)) a day"]
        if let meters = t.meters, meters > 0 {
            parts.append(context.units.distanceWithUnit(meters: meters, fractionDigits: 1))
        }
        return .init(title: title, summary: parts.joined(separator: " · "), opens: .steps)
    }

    /// One row per day, newest first.
    static func rowsFor(_ days: [ActivityPayload.DaySteps], context: ActivityLogBuilder.Context) -> [ActivityLogModel.Row] {
        days.sorted { $0.date > $1.date }.map { d in
            let day = CalendarDay(key: d.date)
            let note = d.distanceM.flatMap { $0 > 0 ? context.units.distanceWithUnit(meters: $0, fractionDigits: 1) : nil }
            return .init(id: "steps-\(d.date)", day: d.date, dayNumber: day?.dayNumber(context.locale),
                         weekday: day?.weekdayShort(context.locale),
                         label: "\(count(d.steps, locale: context.locale)) steps", note: note, strain: nil,
                         kind: .other, hard: d.steps >= goodDay, openId: nil, dailyMetric: .steps)
        }
    }

    static func landform(series: [ActivityPayload.WeekSteps], heroIsCurrent: Bool, currentStart: String,
                         context: ActivityLogBuilder.Context) -> ActivityLogModel.Landform? {
        var series = series
        if !heroIsCurrent, series.last?.start == currentStart { series.removeLast() }
        let values = series.compactMap(\.avgSteps).filter { $0 > 0 }
        guard series.count >= LandformShape.minimumSamples, values.count >= 2,
              let first = series.first?.start, let start = CalendarDay(key: first) else { return nil }
        let samples = series.enumerated().compactMap { i, w in
            w.avgSteps.flatMap { $0 > 0 ? LandformShape.Sample(day: i, value: $0) : nil }
        }
        let average = values.reduce(0, +) / Double(values.count)
        let readings = LandformReadings(days: series.count, readings: series.enumerated().compactMap { i, w in
            guard let avg = w.avgSteps, avg > 0 else { return nil }
            let weekStart = start.adding(days: 7 * i)
            return .init(unit: i, figure: count(Int(avg.rounded()), locale: context.locale), unitText: "a day",
                         title: CalendarDay.weekRange(start: weekStart, end: weekStart.adding(days: 6),
                                                      locale: context.locale, abbreviated: true))
        })
        return .init(samples: samples, days: series.count, average: average,
                     averageLabel: "Average \(count(Int(average.rounded()), locale: context.locale)) a day",
                     startLabel: start.monthDay(context.locale), endLabel: heroIsCurrent ? "This week" : "Last week",
                     readings: readings, partialLast: heroIsCurrent && series.last?.start == currentStart)
    }
}
