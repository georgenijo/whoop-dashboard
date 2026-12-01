import SwiftUI

/// Year in Review — the iOS counterpart of the web `/year` page: one calendar
/// year's totals, highlights, standouts, month-by-month recovery, training,
/// sleep consistency and personal bests, with the same year picker.
struct YearReviewView: View {
    @Environment(\.api) private var api
    /// nil = the server's current year (user's timezone), like `/year` with no `?y=`.
    @State private var year: Int?
    @State private var phase: Phase
    @State private var loadGeneration = 0
    /// A failed refresh or year change while a review is on screen: the
    /// review and picker stay, the year snaps back, and this banner says why.
    @State private var loadError: String?

    enum Phase {
        case loading
        case loaded(YearReviewPayload)
        case failed(String)
        case disabled
    }

    /// `initial` is the hub's probe of the current year, so opening the page
    /// shows data immediately instead of repeating that request.
    init(initial: YearReviewPayload? = nil) {
        _year = State(initialValue: initial?.year)
        _phase = State(initialValue: initial.map { .loaded($0) } ?? .loading)
    }

    var body: some View {
        content
            .navigationTitle("Year in Review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if case .loaded(let r) = phase {
                    ToolbarItemGroup(placement: .topBarTrailing) { yearPicker(r) }
                }
            }
            .task(id: year) {
                // The hub's probe already covers the first appearance.
                if case .loaded(let r) = phase, r.year == year { return }
                await load()
            }
            .refreshable { await load() }
            .safeAreaInset(edge: .bottom) {
                if let loadError {
                    Label(loadError, systemImage: "wifi.exclamationmark")
                        .font(Theme.FontStyle.sans(13))
                        .foregroundStyle(Theme.Palette.warning)
                        .padding(Theme.Spacing.sm)
                        .frame(maxWidth: .infinity)
                        .background(Theme.Palette.bg2)
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            TrendsDetailLoading(titles: ["Year in review", "Month by month"])
        case .failed(let message):
            TrendsDetailError(title: "Year in review", message: message) { Task { await load() } }
        case .disabled:
            ContentUnavailableView {
                Label {
                    Text("Year in Review is off")
                        .font(Theme.FontStyle.sans(20, weight: .semibold))
                } icon: {
                    Image(systemName: "calendar")
                }
            } description: {
                Text("This feature isn't turned on for your account right now.")
                    .font(Theme.FontStyle.sans(15))
            }
        case .loaded(let r):
            ScrollView {
                YearReviewContent(review: r)
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.top, Theme.Spacing.xs)
                    .padding(.bottom, Theme.Spacing.xxl)
            }
            .scrollContentBackground(.hidden)
            .measuresFold()
        }
    }

    /// Previous / next arrows like the web's YearNav, plus a menu to jump
    /// straight to any year between the first reviewable year and now.
    @ViewBuilder
    private func yearPicker(_ r: YearReviewPayload) -> some View {
        Button {
            year = YearReviewFormat.previousYear(r)
        } label: {
            Image(systemName: "chevron.left")
        }
        .disabled(YearReviewFormat.previousYear(r) == nil)
        .accessibilityLabel(YearReviewFormat.previousYear(r).map { "Previous year, \(String($0))" } ?? "Previous year")

        Menu {
            Picker("Year", selection: Binding(get: { r.year }, set: { year = $0 })) {
                ForEach(YearReviewFormat.selectableYears(r), id: \.self) { y in
                    Text(String(y)).tag(y)
                }
            }
        } label: {
            Text(String(r.year))
                .font(Theme.FontStyle.mono(15, weight: .semibold))
        }
        .accessibilityLabel("Choose year, \(String(r.year)) selected")

        Button {
            year = YearReviewFormat.nextYear(r)
        } label: {
            Image(systemName: "chevron.right")
        }
        .disabled(YearReviewFormat.nextYear(r) == nil)
        .accessibilityLabel(YearReviewFormat.nextYear(r).map { "Next year, \(String($0))" } ?? "Next year")
    }

    @MainActor
    private func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        let requested = year
        // Keep whatever review is on screen while the next one loads, so the
        // picker never disappears mid-request.
        let shown: YearReviewPayload? = if case .loaded(let r) = phase { r } else { nil }
        if shown == nil { phase = .loading }
        do {
            let payload = try await YearReviewService(api: api).load(year: requested)
            guard generation == loadGeneration else { return }
            loadError = nil
            withAnimation(.snappy) { phase = .loaded(payload) }
        } catch {
            guard generation == loadGeneration, !Task.isCancelled, !APIError.isCancellation(error) else { return }
            if YearReviewService.isDisabled(error) {
                loadError = nil
                phase = .disabled
            } else if let shown {
                // Snap the picker back to the year actually on screen; the
                // `.task(id:)` skip sees it already loaded and does nothing.
                // Only snap back if the user hasn't already picked another year.
                if year == requested { year = shown.year }
                loadError = YearReviewFormat.failureBanner(requested: requested, shown: shown.year)
            } else {
                phase = .failed(TrendsLoadError.describe(error))
            }
        }
    }
}

// MARK: - Content

struct YearReviewContent: View {
    let review: YearReviewPayload

    var body: some View {
        let r = review
        FoldColumns {
            YearHeaderCard(review: r)
            if r.hasData {
                YearTotalsCard(review: r)
                if !r.highlights.isEmpty { YearHighlightsCard(highlights: r.highlights) }
                YearStatGrid(title: "Standouts", stats: YearReviewStats.standouts(r))
            } else {
                YearEmptyCard(year: r.year)
            }
        } trailing: {
            if r.hasData {
                YearMonthsCard(review: r)
                YearTrainingCard(review: r)
                YearConsistencyCard(review: r)
                YearStatGrid(title: "Personal bests · \(String(r.year))", stats: YearReviewStats.personalBests(r))
            }
        }
    }
}

/// Label / value / caption rows for the Standouts and Personal bests grids,
/// worded exactly like the web page's `Stat` cards.
enum YearReviewStats {
    struct Stat: Equatable, Identifiable {
        let label: String
        let value: String
        let sub: String
        var id: String { label }
    }

    static func standouts(_ r: YearReviewPayload) -> [Stat] {
        typealias F = YearReviewFormat
        return [
            Stat(label: "Best month",
                 value: r.bestMonth?.label ?? F.dash,
                 sub: r.bestMonth.map { "\(F.value($0.recovery, unit: "%")) avg recovery" }
                     ?? "Needs \(r.minMonthDays)+ scored days in a month"),
            Stat(label: "Toughest month",
                 value: r.worstMonth?.label ?? F.dash,
                 sub: r.worstMonth.map { "\(F.value($0.recovery, unit: "%")) avg recovery" } ?? "Needs two ranked months"),
            Stat(label: "Longest green streak",
                 value: r.greenStreak.map { "\($0.days)d" } ?? F.dash,
                 sub: r.greenStreak.map {
                     "\(F.shortDate($0.start)) – \(F.shortDate($0.end)) · \(r.greenDays) green days total"
                 } ?? "No green days yet"),
            Stat(label: "Highest strain day",
                 value: F.value(r.highestStrainDay?.value, dp: 1),
                 sub: F.shortDate(r.highestStrainDay) ?? "No data"),
            Stat(label: "Avg day strain",
                 value: F.value(r.averages.strain, dp: 1),
                 sub: "\(String(r.year)) daily average"),
            Stat(label: "Workouts",
                 value: F.int(Double(r.workouts.count)),
                 sub: "\(F.int(r.workouts.minutes / 60)) h total"),
        ]
    }

    static func personalBests(_ r: YearReviewPayload) -> [Stat] {
        typealias F = YearReviewFormat
        let pb = r.personalBests
        return [
            Stat(label: "Highest HRV", value: F.value(pb.highestHrv?.value, unit: " ms"),
                 sub: F.shortDate(pb.highestHrv) ?? "No data"),
            Stat(label: "Lowest RHR", value: F.value(pb.lowestRhr?.value, unit: " bpm"),
                 sub: F.shortDate(pb.lowestRhr) ?? "No data"),
            Stat(label: "Longest sleep", value: F.hours(pb.longestSleepHours?.value),
                 sub: F.shortDate(pb.longestSleepHours) ?? "No data"),
        ]
    }
}

private struct SectionTitle: View {
    let text: String
    var accent: Color = Theme.Palette.fg2
    var trailing: String? = nil

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                title
                Spacer(minLength: Theme.Spacing.xs)
                caption
            }
            VStack(alignment: .leading, spacing: 2) {
                title
                caption
            }
        }
    }

    private var title: some View {
        HStack(spacing: 8) {
            Circle().fill(accent).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(text)
                .font(Theme.FontStyle.sans(15, weight: .semibold))
                .foregroundStyle(Theme.Palette.fg0)
        }
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var caption: some View {
        if let trailing {
            Text(trailing)
                .font(Theme.FontStyle.mono(12))
                .foregroundStyle(Theme.Palette.fg3)
        }
    }
}

private struct YearHeaderCard: View {
    let review: YearReviewPayload

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("YEAR IN REVIEW")
                .font(Theme.FontStyle.mono(11, weight: .medium))
                .tracking(1)
                .foregroundStyle(Theme.Palette.fg3)
            Text(String(review.year))
                .font(Theme.FontStyle.display(40))
                .foregroundStyle(Theme.Palette.fg0)
            Text(YearReviewFormat.periodCaption(review))
                .font(Theme.FontStyle.sans(13))
                .foregroundStyle(Theme.Palette.fg2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct YearEmptyCard: View {
    let year: Int

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text("Nothing recorded in \(String(year))")
                .font(Theme.FontStyle.sans(17, weight: .semibold))
                .foregroundStyle(Theme.Palette.fg0)
            Text("Once Whoop has scored some days this year, your review fills in here. Try another year with the arrows above.")
                .font(Theme.FontStyle.sans(15))
                .foregroundStyle(Theme.Palette.fg2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

private struct YearTotalsCard: View {
    let review: YearReviewPayload

    var body: some View {
        let r = review
        let f = YearReviewFormat.self
        let cells: [(String, String)] = [
            ("Days scored", "\(f.int(Double(r.daysScored))) / \(r.daysElapsed)"),
            ("Avg recovery", f.value(r.averages.recovery, unit: "%")),
            ("Avg HRV · RHR", "\(f.value(r.averages.hrv, unit: r.averages.hrv == nil ? "" : " ms")) · \(f.value(r.averages.rhr, unit: r.averages.rhr == nil ? "" : " bpm"))"),
            ("Avg sleep", f.hours(r.averages.sleepHours)),
        ]
        LazyVGrid(columns: [GridItem(.flexible(), alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)],
                  alignment: .leading, spacing: Theme.Spacing.md) {
            ForEach(cells, id: \.0) { label, value in
                VStack(alignment: .leading, spacing: 4) {
                    Text(label)
                        .font(Theme.FontStyle.sans(13))
                        .foregroundStyle(Theme.Palette.fg2)
                    Text(value)
                        .font(Theme.FontStyle.mono(17, weight: .semibold))
                        .foregroundStyle(Theme.Palette.fg0)
                        .minimumScaleFactor(0.8)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .glassCard()
    }
}

private struct YearHighlightsCard: View {
    let highlights: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            SectionTitle(text: "Highlights", accent: Theme.Palette.recovery)
            ForEach(highlights, id: \.self) { h in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•").foregroundStyle(Theme.Palette.fg3).accessibilityHidden(true)
                    Text(h)
                        .foregroundStyle(Theme.Palette.fg1)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(Theme.FontStyle.sans(15))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

private struct YearStatGrid: View {
    let title: String
    let stats: [YearReviewStats.Stat]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: title)
                .padding(.bottom, Theme.Spacing.xs)
            ForEach(Array(stats.enumerated()), id: \.element.id) { index, stat in
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(stat.label)
                            .font(Theme.FontStyle.sans(15))
                            .foregroundStyle(Theme.Palette.fg1)
                        Text(stat.sub)
                            .font(Theme.FontStyle.sans(13))
                            .foregroundStyle(Theme.Palette.fg3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: Theme.Spacing.xs)
                    Text(stat.value)
                        .font(Theme.FontStyle.mono(17, weight: .semibold))
                        .foregroundStyle(Theme.Palette.fg0)
                        .multilineTextAlignment(.trailing)
                }
                .padding(.vertical, 10)
                .accessibilityElement(children: .combine)
                if index < stats.count - 1 { LedgerRule() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

private struct YearMonthsCard: View {
    let review: YearReviewPayload

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            SectionTitle(text: "Month by month", accent: Theme.Palette.hrv)
            Text("avg recovery · HRV · RHR · sleep · scored days")
                .font(Theme.FontStyle.sans(13))
                .foregroundStyle(Theme.Palette.fg3)
            ForEach(review.months) { m in
                MonthRow(month: m)
            }
            if review.months.contains(where: \.partial) {
                Text("* month in progress")
                    .font(Theme.FontStyle.sans(12))
                    .foregroundStyle(Theme.Palette.fg3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private struct MonthRow: View {
        let month: YearReviewPayload.Month

        var body: some View {
            let f = YearReviewFormat.self
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: Theme.Spacing.xs) {
                    Text(String(month.label.prefix(3)) + (month.partial ? "*" : ""))
                        .font(Theme.FontStyle.mono(13, weight: .medium))
                        .foregroundStyle(Theme.Palette.fg1)
                        .frame(width: 44, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Theme.Palette.bg4)
                            if let score = month.recovery {
                                Rectangle()
                                    .fill(RecoveryZone(score: score).color)
                                    .frame(width: geo.size.width * YearReviewFormat.barFraction(score))
                            }
                        }
                    }
                    .frame(height: 8)
                    Text(f.value(month.recovery, unit: "%"))
                        .font(Theme.FontStyle.mono(13, weight: .semibold))
                        .foregroundStyle(Theme.Palette.fg0)
                        .frame(minWidth: 40, alignment: .trailing)
                }
                Text("\(f.value(month.hrv, unit: " ms")) · \(f.value(month.rhr, unit: " bpm")) · \(f.hours(month.sleepHours)) · \(month.scoredDays)d")
                    .font(Theme.FontStyle.mono(12))
                    .foregroundStyle(Theme.Palette.fg3)
                    .padding(.leading, 44 + Theme.Spacing.xs)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(month.label + (month.partial ? ", in progress" : ""))
            .accessibilityValue("Recovery \(f.value(month.recovery, unit: " percent")), HRV \(f.value(month.hrv, unit: " milliseconds")), resting heart rate \(f.value(month.rhr, unit: " beats per minute")), sleep \(f.hours(month.sleepHours)), \(month.scoredDays) scored days")
        }
    }
}

private struct YearTrainingCard: View {
    let review: YearReviewPayload
    private static let zoneColors = [Theme.Palette.hrZone1, Theme.Palette.hrZone2, Theme.Palette.hrZone3,
                                     Theme.Palette.hrZone4, Theme.Palette.hrZone5]

    var body: some View {
        let w = review.workouts
        let f = YearReviewFormat.self
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            SectionTitle(text: "Training", accent: Theme.Palette.strain,
                         trailing: "\(f.int(Double(w.count))) sessions · \(f.int(w.minutes / 60)) h")
            if w.count == 0 {
                Text("No workouts logged in \(String(review.year)).")
                    .font(Theme.FontStyle.sans(15))
                    .foregroundStyle(Theme.Palette.fg2)
            } else {
                Text("Top sports")
                    .font(Theme.FontStyle.sans(13, weight: .medium))
                    .foregroundStyle(Theme.Palette.fg2)
                let sportMax = Double(max(1, w.topSports.map(\.count).max() ?? 1))
                ForEach(w.topSports, id: \.sport) { s in
                    BarRow(name: s.sport, fraction: Double(s.count) / sportMax,
                           value: String(s.count), color: Theme.Palette.strain)
                }
                Text("HR zone minutes")
                    .font(Theme.FontStyle.sans(13, weight: .medium))
                    .foregroundStyle(Theme.Palette.fg2)
                    .padding(.top, Theme.Spacing.xs)
                let zoneMax = max(1, w.zoneMinutes.max() ?? 1)
                ForEach(Array(w.zoneMinutes.enumerated()), id: \.offset) { i, z in
                    BarRow(name: "Zone \(i + 1)", fraction: z / zoneMax, value: f.int(z),
                           color: Self.zoneColors[min(i, Self.zoneColors.count - 1)])
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }

    private struct BarRow: View {
        let name: String
        let fraction: Double
        let value: String
        let color: Color

        var body: some View {
            HStack(spacing: Theme.Spacing.xs) {
                Text(name)
                    .font(Theme.FontStyle.sans(13))
                    .foregroundStyle(Theme.Palette.fg1)
                    .lineLimit(1)
                    .frame(width: 96, alignment: .leading)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Theme.Palette.bg4)
                        Rectangle().fill(color).frame(width: geo.size.width * max(0, min(1, fraction)))
                    }
                }
                .frame(height: 8)
                Text(value)
                    .font(Theme.FontStyle.mono(13, weight: .semibold))
                    .foregroundStyle(Theme.Palette.fg0)
                    .frame(minWidth: 44, alignment: .trailing)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
            .accessibilityValue(value)
        }
    }
}

private struct YearConsistencyCard: View {
    let review: YearReviewPayload

    var body: some View {
        let months = review.months
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            SectionTitle(text: "Sleep consistency", accent: Theme.Palette.respiration,
                         trailing: YearReviewFormat.consistencyTrend(review.consistencyTrend))
            if !months.contains(where: { $0.consistency != nil }) {
                Text("No sleep consistency scores in \(String(review.year)).")
                    .font(Theme.FontStyle.sans(15))
                    .foregroundStyle(Theme.Palette.fg2)
            } else {
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(months) { m in
                        VStack(spacing: 4) {
                            Text(m.consistency.map { String(Int($0.rounded())) } ?? " ")
                                .font(Theme.FontStyle.mono(12))
                                .foregroundStyle(Theme.Palette.fg2)
                                .minimumScaleFactor(0.7)
                                .lineLimit(1)
                            GeometryReader { geo in
                                VStack(spacing: 0) {
                                    Spacer(minLength: 0)
                                    if let c = m.consistency {
                                        Rectangle()
                                            .fill(Theme.Palette.respiration)
                                            .frame(height: geo.size.height * YearReviewFormat.barFraction(c))
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .background(Theme.Palette.bg3)
                            }
                            .frame(height: 96)
                            Text(String(m.label.prefix(1)))
                                .font(Theme.FontStyle.mono(12))
                                .foregroundStyle(Theme.Palette.fg3)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(m.label)
                        .accessibilityValue(YearReviewFormat.value(m.consistency, unit: " percent"))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}
