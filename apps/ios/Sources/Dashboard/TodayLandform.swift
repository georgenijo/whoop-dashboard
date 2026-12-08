import Foundation

/// Turns the dashboard's recovery readings into the samples of Today's
/// 30-day landform. Pure.
enum TodayLandform {
    /// Days in the window, ending today.
    static let days = 30

    /// One sample per reading, placed by calendar day: 0 is 29 days ago, 29 is
    /// today. Readings outside the window (the backend sends the last 30
    /// *readings*, which can reach further back when there are gaps), readings
    /// without a score and future dates are dropped.
    static func samples(trend: [TrendPoint], now: Date = Date(), calendar: Calendar = .current) -> [LandformShape.Sample] {
        let today = calendar.startOfDay(for: now)
        return trend.compactMap { point in
            guard let raw = point.raw, let date = ChartDate.parse(point.date),
                  let ago = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day,
                  (0..<days).contains(ago) else { return nil }
            return LandformShape.Sample(day: days - 1 - ago, value: raw)
        }
    }

    /// What a finger on the ground reads: the day's recovery, as scored.
    static func readings(trend: [TrendPoint], now: Date = Date(), calendar: Calendar = .current,
                         locale: Locale = .current) -> LandformReadings {
        LandformReadings.daily(samples(trend: trend, now: now, calendar: calendar), days: days,
                               lastDay: calendar.startOfDay(for: now), unit: "%", calendar: calendar, locale: locale)
    }

    /// The fill for the landform: the state color of the reading on show,
    /// or neutral ground when there isn't one.
    static func fill(score: Double?) -> Landform.Fill {
        score.map(Landform.Fill.init(recoveryScore:)) ?? .ground
    }
}
