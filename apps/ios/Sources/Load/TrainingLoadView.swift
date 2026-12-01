import Charts
import SwiftUI

/// iOS twin of the web `/load` page: today's acute:chronic ratio, the 7- and
/// 28-day strain averages, a 12-week ratio chart over the load zones, and the
/// rest-day / hard-day projection for tomorrow.
struct TrainingLoadView: View {
    @Environment(\.api) private var api
    @State private var phase: TrendsLoadable<TrainingLoadPayload> = .loading
    @State private var loadGeneration = 0

    var body: some View {
        content
            .navigationTitle("Training load")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .task { await load() }
            .refreshable { await load() }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            TrendsDetailLoading(titles: ["Training load", "Acute:chronic ratio", "What would tomorrow do?"])
        case .failed(let message):
            TrendsDetailError(title: "Training load", message: message) { Task { await load() } }
        case .loaded(let payload):
            ScrollView {
                // Inner display: today's balance beside the trend and projection.
                FoldColumns {
                    TrainingLoadHeroCard(payload: payload)
                    TrainingLoadChartCard(payload: payload)
                } trailing: {
                    TrainingLoadProjectionCard(payload: payload)
                    Text("Ratio = mean daily strain over the last \(payload.acuteWindowDays) days ÷ mean over the last \(payload.chronicWindowDays) days, counting only days with strain data. A training-balance guide, not medical advice.")
                        .font(Theme.FontStyle.sans(13))
                        .foregroundStyle(Theme.Palette.fg3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Theme.Spacing.md)
            }
            .scrollContentBackground(.hidden)
            .measuresFold()
        }
    }

    @MainActor
    private func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        if case .failed = phase { phase = .loading }
        do {
            let payload = try await TrainingLoadService(api: api).load()
            guard generation == loadGeneration else { return }
            phase = .loaded(payload)
        } catch {
            guard generation == loadGeneration, !Task.isCancelled, !APIError.isCancellation(error) else { return }
            // Keep data on a failed refresh; only an empty screen shows the error.
            if phase.value == nil { phase = .failed(TrainingLoadLogic.describe(error)) }
        }
    }
}

private struct TrainingLoadHeroCard: View {
    let payload: TrainingLoadPayload

    var body: some View {
        let current = payload.current
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            TrendsCardLabel("Training load balance", trailing: "today so far")
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                Text(TrainingLoadLogic.ratio(current.ratio))
                    .font(Theme.FontStyle.mono(44, weight: .medium))
                    .foregroundStyle(TrainingLoadLogic.statusColor(current))
                    .contentTransition(.numericText())
                Text(TrainingLoadLogic.statusLabel(current))
                    .font(Theme.FontStyle.sans(15, weight: .semibold))
                    .foregroundStyle(TrainingLoadLogic.statusColor(current))
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Today's ratio")
            .accessibilityValue("\(TrainingLoadLogic.ratio(current.ratio)), \(TrainingLoadLogic.statusLabel(current))")
            TrendsStatGrid(tiles: [
                TrendsStat(id: "acute", label: "Acute · \(payload.acuteWindowDays)d avg",
                           value: TrainingLoadLogic.strain(current.acute),
                           caption: TrainingLoadLogic.daysWithData(current.acuteDays, of: payload.acuteWindowDays)),
                TrendsStat(id: "chronic", label: "Chronic · \(payload.chronicWindowDays)d avg",
                           value: TrainingLoadLogic.strain(current.chronic),
                           caption: TrainingLoadLogic.daysWithData(current.chronicDays, of: payload.chronicWindowDays)),
            ], columns: 2)
            Text(payload.suggestion)
                .font(Theme.FontStyle.sans(15))
                .foregroundStyle(Theme.Palette.fg1)
                .fixedSize(horizontal: false, vertical: true)
        }
        .glassCard(tint: .strain, padding: Theme.Spacing.md)
    }
}

private struct TrainingLoadChartCard: View {
    let payload: TrainingLoadPayload

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            TrendsCardLabel("Acute:chronic ratio", trailing: "12 weeks")
            if TrainingLoadLogic.hasLine(payload.series) {
                TrainingLoadRatioChart(payload: payload)
                    .frame(height: 200)
                legend
                Text("Ratios above \(String(format: "%.1f", TrainingLoadLogic.chartMaxRatio)) are drawn at the top.")
                    .font(Theme.FontStyle.sans(11))
                    .foregroundStyle(Theme.Palette.fg3)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(payload.current.status == "building" ? "Building baseline" : "No ratio to chart yet")
                        .font(Theme.FontStyle.sans(15, weight: .medium))
                        .foregroundStyle(Theme.Palette.fg0)
                    Text(TrainingLoadLogic.emptyChartSubtitle(chronicDays: payload.chronicWindowDays,
                                                              remaining: payload.baselineDaysRemaining))
                        .font(Theme.FontStyle.sans(13))
                        .foregroundStyle(Theme.Palette.fg2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, Theme.Spacing.md)
            }
        }
        .glassCard(padding: Theme.Spacing.md)
    }

    private var legend: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Spacing.sm) { legendItems }
            VStack(alignment: .leading, spacing: 4) { legendItems }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var legendItems: some View {
        ForEach(payload.zones) { band in
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(TrainingLoadLogic.zoneColor(band.zone))
                    .frame(width: 8, height: 8)
                Text(TrainingLoadLogic.zoneRange(band))
                    .font(Theme.FontStyle.mono(11))
                    .foregroundStyle(Theme.Palette.fg2)
                    .fixedSize()
            }
        }
    }
}

private struct TrainingLoadRatioChart: View {
    let payload: TrainingLoadPayload

    var body: some View {
        let points = TrainingLoadLogic.linePoints(payload.series)
        let first = payload.series.first.flatMap { ChartDate.parse($0.date) }
        let last = payload.series.last.flatMap { ChartDate.parse($0.date) }
        Chart {
            if let first, let last {
                ForEach(payload.zones) { band in
                    if let span = TrainingLoadLogic.plottedBand(band) {
                        RectangleMark(xStart: .value("Start", first), xEnd: .value("End", last),
                                      yStart: .value("Low", span.lowerBound), yEnd: .value("High", span.upperBound))
                            .foregroundStyle(TrainingLoadLogic.zoneColor(band.zone)
                                .opacity(band.zone == "sweet-spot" ? 0.16 : 0.08))
                    }
                }
            }
            if let last {
                RuleMark(x: .value("Today", last))
                    .foregroundStyle(Theme.Palette.fg3.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
            RuleMark(y: .value("Balanced", 1.0))
                .foregroundStyle(Theme.Palette.fg3.opacity(0.6))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            ForEach(points) { p in
                if let date = ChartDate.parse(p.date) {
                    LineMark(x: .value("Day", date), y: .value("Ratio", p.ratio),
                             series: .value("Run", p.segment))
                        .foregroundStyle(Theme.Palette.recovery)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.linear)
                }
            }
        }
        .chartYScale(domain: 0 ... TrainingLoadLogic.chartMaxRatio)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, 0.8, 1.3, 2.0]) { value in
                AxisGridLine().foregroundStyle(Theme.Palette.borderSubtle)
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(String(format: "%.1f", v)).font(Theme.FontStyle.mono(11))
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: TrainingLoadLogic.axisDates(payload.series).compactMap(ChartDate.parse)) { value in
                AxisValueLabel {
                    if let d = value.as(Date.self) {
                        Text(TrainingLoadLogic.axisLabel(ChartDate.key(d), today: payload.today))
                            .font(Theme.FontStyle.mono(11))
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Acute to chronic training load ratio over 12 weeks")
        .accessibilityValue("Today \(TrainingLoadLogic.ratio(payload.current.ratio)), \(TrainingLoadLogic.statusLabel(payload.current))")
    }
}

private struct TrainingLoadProjectionCard: View {
    let payload: TrainingLoadPayload

    var body: some View {
        let projection = payload.projection
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            TrendsCardLabel("What would tomorrow do?", trailing: TrainingLoadLogic.shortDate(projection.date))
            Text("Projected ratio if tomorrow's day strain is…")
                .font(Theme.FontStyle.sans(13))
                .foregroundStyle(Theme.Palette.fg2)
            TrendsStatGrid(tiles: [
                tile(id: "rest", label: "Rest day · strain \(Int(projection.restStrain))", point: projection.rest),
                tile(id: "hard", label: "Hard day · strain \(Int(projection.hardStrain))", point: projection.hard),
            ], columns: 2)
        }
        .glassCard(padding: Theme.Spacing.md)
    }

    private func tile(id: String, label: String, point: TrainingLoadPayload.Point) -> TrendsStat {
        TrendsStat(id: id, label: label, value: TrainingLoadLogic.ratio(point.ratio),
                   caption: TrainingLoadLogic.statusLabel(point),
                   captionColor: TrainingLoadLogic.statusColor(point))
    }
}

/// Trends hub entry. Renders nothing until the first load answers and stays
/// hidden when the server reports the feature off (404), so a flag-off server
/// never flashes a card. Other failures show a retryable card. The load is
/// attached to an always-present container: a modifier on an empty `Group`
/// would never run, and on a two-child `Group` it would run twice.
struct TrainingLoadHubEntry: View {
    @Environment(\.api) private var api
    @State private var state: EntryState = .pending
    @State private var generation = 0
    /// A reload failed after a good one: keep the reading, but say it's stale.
    @State private var refreshFailed = false

    enum EntryState {
        case pending, hidden, failed(String), loaded(TrainingLoadPayload)
    }

    var body: some View {
        VStack(spacing: 0) {
            switch state {
            case .pending, .hidden:
                Color.clear.frame(height: 0)
            case .failed(let message):
                LedgerRule()
                TrendsErrorCard(title: "Training load", message: message, embedded: true) {
                    Task { await load() }
                }
            case .loaded(let p):
                LedgerRule()
                NavigationLink(value: TrendsRoute.trainingLoad) {
                    TrendsHubCard(title: "Training load", subtitle: "acute:chronic ratio", unit: "",
                                  accent: Theme.Palette.recovery,
                                  points: TrainingLoadLogic.trendPoints(p.series),
                                  precision: 2, yDomain: 0 ... TrainingLoadLogic.chartMaxRatio,
                                  context: [TrainingLoadLogic.statusLabel(p.current),
                                            refreshFailed ? "Refresh failed, showing the last reading" : nil]) {
                        Text(TrainingLoadLogic.statusLabel(p.current))
                            .font(Theme.FontStyle.mono(11, weight: .semibold))
                            .foregroundStyle(TrainingLoadLogic.statusColor(p.current))
                        Text("Acute \(TrainingLoadLogic.strain(p.current.acute)) · Chronic \(TrainingLoadLogic.strain(p.current.chronic))")
                            .font(Theme.FontStyle.mono(11))
                            .foregroundStyle(Theme.Palette.fg2)
                        if refreshFailed {
                            Label("Refresh failed", systemImage: "wifi.exclamationmark")
                                .font(Theme.FontStyle.mono(11))
                                .foregroundStyle(Theme.Palette.warning)
                        }
                    }
                }
                .buttonStyle(TrendsCardPressStyle())
                .accessibilityHint("Opens details")
            }
        }
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .coachDataDidSync)) { _ in
            Task { await load() }
        }
        // Re-probe when a feature flag is toggled in Settings, so a flag
        // turned off hides this entry without leaving the hub.
        .onReceive(NotificationCenter.default.publisher(for: .coachFeatureFlagsDidChange)) { _ in
            Task { await load() }
        }
    }

    @MainActor
    private func load() async {
        generation += 1
        let mine = generation
        do {
            let payload = try await TrainingLoadService(api: api).load()
            guard mine == generation else { return }
            state = .loaded(payload)
            refreshFailed = false
        } catch {
            guard mine == generation, !Task.isCancelled, !APIError.isCancellation(error) else { return }
            if TrainingLoadLogic.isFeatureOff(error) {
                state = .hidden
                refreshFailed = false
            } else if case .loaded = state {
                refreshFailed = true // keep the last good reading, flagged as stale; the next sync retries
            } else {
                state = .failed(TrendsLoadError.describe(error))
            }
        }
    }
}
