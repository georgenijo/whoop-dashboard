import SwiftUI

/// Which workouts Today may show as "today's", and which day "earlier days"
/// opens. Pure so the midnight rule is testable without a view.
enum TodayWorkoutsLogic {
    /// yyyy-MM-dd for `date` on the calendar of `timeZone`.
    static func dateKey(_ date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The payload's workouts, but only while they belong to the device's
    /// current local day. After midnight (the app stayed open) yesterday's
    /// workouts must not pass for today's, so a payload dated any other day
    /// returns nil, as does one from a server that predates the field.
    static func currentWorkouts(
        _ today: DashboardPayload.Today?, now: Date, timeZone: TimeZone = .current
    ) -> [StrainPayload.TodayWorkout]? {
        guard let today, today.date == dateKey(now, timeZone: timeZone) else { return nil }
        return today.workouts
    }

    /// The local calendar day before `now`; where "earlier days" starts.
    static func yesterdayKey(now: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        return dateKey(yesterday, timeZone: timeZone)
    }
}

/// Today's workouts, then one tap to the days before. `workouts` is nil when
/// there is nothing trustworthy to say about today (old server, or a payload
/// from before midnight); `earlierDay` is nil while Day detail is off.
struct TodayWorkoutsSection: View {
    let workouts: [StrainPayload.TodayWorkout]?
    let earlierDay: String?

    var body: some View {
        if workouts != nil || earlierDay != nil {
            VStack(alignment: .leading, spacing: 0) {
                if let workouts {
                    LedgerHeader(title: "Today's workouts")
                    LedgerRule()
                    if workouts.isEmpty {
                        Text("No workouts yet today")
                            .font(Theme.FontStyle.sans(15))
                            .foregroundStyle(Theme.Palette.fg2)
                            .padding(.horizontal, Theme.Spacing.md)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    } else {
                        TodayWorkoutsListView(workouts: workouts)
                            .padding(.horizontal, Theme.Spacing.md)
                    }
                }
                if let earlierDay {
                    if workouts != nil { LedgerRule() }
                    NavigationLink {
                        DayDetailView(date: earlierDay)
                    } label: {
                        HStack(spacing: Theme.Spacing.sm) {
                            Text("Yesterday & earlier days")
                                .font(Theme.FontStyle.sans(15))
                                .foregroundStyle(Theme.Palette.fg1)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            TrendsChevron()
                        }
                        .padding(.horizontal, Theme.Spacing.md)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(TrendsCardPressStyle())
                    .accessibilityLabel("Yesterday and earlier days")
                    .accessibilityHint("Opens the day view for yesterday. Use its calendar to pick any earlier day")
                    .accessibilityIdentifier("today-earlier-days")
                }
            }
            .glassCard(padding: 0)
            .accessibilityIdentifier("today-workouts")
        }
    }
}
