import SwiftUI

/// iOS Health Report — mirrors the web `/report` page (HEALTH_REPORT=1):
/// a 7/30/90-day period picker, data coverage, the daily-metrics table,
/// workouts, notable days, and a Share action standing in for "Print / Save
/// as PDF".
struct HealthReportView: View {
    @Environment(\.api) private var api
    @State private var range: DateRange
    @State private var state = TrendsCardState<HealthReportPayload>()
    @State private var loadGeneration = 0

    static let rangeOptions: [DateRange] = [.d7, .d30, .d90]

    init(initialDays: Int = HealthReportService.defaultDays) {
        let match = Self.rangeOptions.first { $0.days == initialDays } ?? .d30
        _range = State(initialValue: match)
    }

    var body: some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                Lens(options: Self.rangeOptions, selection: $range, title: \.label)
                    .inLeadingFoldColumn()
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.vertical, Theme.Spacing.xs)
                    .background(Theme.Palette.bg0.opacity(0.92))
                    .measuresFold()
            }
            .navigationTitle("Health report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if let payload = currentPayload {
                    ToolbarItem(placement: .topBarTrailing) {
                        ShareLink(
                            item: HealthReportFormat.shareText(payload),
                            subject: Text(HealthReportFormat.title(days: payload.days))
                        ) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
            .task(id: range) { await load() }
            .refreshable { await load() }
    }

    /// The loaded report, but only when it is for the period on screen: a
    /// period switch keeps the previous payload until the new one lands, and
    /// neither the screen nor Share may present that older period.
    private var currentPayload: HealthReportPayload? {
        HealthReportPayload.matching(state.value, loadedRange: state.loadedRange, selected: range)
    }

    @ViewBuilder
    private var content: some View {
        switch state.phase {
        case .failed(let message):
            TrendsDetailError(title: "Health report", message: message) { Task { await load() } }
        case .loading, .loaded:
            if let payload = currentPayload {
                report(payload)
            } else {
                TrendsDetailLoading(titles: ["Daily metrics", "Workouts", "Notable days"])
            }
        }
    }

    private func report(_ payload: HealthReportPayload) -> some View {
            ScrollView {
                VStack(spacing: Theme.Spacing.sm) {
                    HealthReportSummaryHeader(payload: payload)
                        .inLeadingFoldColumn()
                    if payload.empty {
                        Text(HealthReportFormat.emptyMessage)
                            .font(Theme.FontStyle.sans(15))
                            .foregroundStyle(Theme.Palette.fg2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glassCard(padding: Theme.Spacing.md)
                            .inLeadingFoldColumn()
                    } else {
                        FoldColumns {
                            HealthReportMetricsCard(payload: payload)
                        } trailing: {
                            VStack(spacing: Theme.Spacing.sm) {
                                HealthReportWorkoutsCard(workouts: payload.workouts)
                                HealthReportNotableCard(notable: payload.notable)
                            }
                        }
                    }
                    Text(HealthReportFormat.footnote)
                        .font(Theme.FontStyle.sans(13))
                        .foregroundStyle(Theme.Palette.fg3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                        .inLeadingFoldColumn()
                }
                .padding(Theme.Spacing.md)
            }
            .scrollContentBackground(.hidden)
            .measuresFold()
            .safeAreaInset(edge: .bottom) {
                if let refreshError = state.refreshError {
                    Label("Refresh failed. Showing the report loaded earlier. \(refreshError)",
                          systemImage: "wifi.exclamationmark")
                        .font(Theme.FontStyle.sans(13))
                        .foregroundStyle(Theme.Palette.warning)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .inLeadingFoldColumn()
                        .padding(.horizontal, Theme.Spacing.md)
                        .padding(.vertical, Theme.Spacing.sm)
                        .background(Theme.Palette.bg2)
                        .measuresFold()
                }
            }
    }

    @MainActor
    private func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        let range = range
        state.beginLoad()
        do {
            let payload = try await HealthReportService(api: api).load(days: range.days)
            guard generation == loadGeneration else { return }
            state.succeed(payload, range: range)
        } catch {
            guard generation == loadGeneration, !Task.isCancelled, !APIError.isCancellation(error) else { return }
            state.fail(TrendsLoadError.describe(error), range: range)
        }
    }
}

private struct HealthReportSummaryHeader: View {
    let payload: HealthReportPayload

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(HealthReportFormat.title(days: payload.days))
                .font(Theme.FontStyle.sans(17, weight: .semibold))
                .foregroundStyle(Theme.Palette.fg0)
                .accessibilityAddTraits(.isHeader)
            Text(HealthReportFormat.range(start: payload.start, end: payload.end))
                .font(Theme.FontStyle.mono(13))
                .foregroundStyle(Theme.Palette.fg2)
            Text("Data coverage")
                .font(Theme.FontStyle.sans(13, weight: .medium))
                .foregroundStyle(Theme.Palette.fg1)
                .padding(.top, Theme.Spacing.xxs)
            ForEach(HealthReportFormat.coverage(payload.coverage), id: \.self) { line in
                Text(line)
                    .font(Theme.FontStyle.mono(13))
                    .foregroundStyle(Theme.Palette.fg2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(padding: Theme.Spacing.md)
    }
}

private struct HealthReportMetricsCard: View {
    let payload: HealthReportPayload

    var body: some View {
        LedgerGroup {
            LedgerHeader(title: "Daily metrics", trailing: "avg · min · max")
            ForEach(payload.visibleMetrics) { metric in
                LedgerRule()
                HealthReportMetricRow(metric: metric)
            }
            if let dev = payload.skinTempMaxDeviation {
                LedgerRule()
                Text(HealthReportFormat.skinDeviation(dev))
                    .font(Theme.FontStyle.sans(13))
                    .foregroundStyle(Theme.Palette.fg2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Theme.Spacing.md)
            }
        }
    }
}

private struct HealthReportMetricRow: View {
    let metric: HealthReportPayload.Metric

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            HStack(alignment: .firstTextBaseline) {
                Text(metric.label)
                    .font(Theme.FontStyle.sans(15))
                    .foregroundStyle(Theme.Palette.fg1)
                Spacer(minLength: Theme.Spacing.xs)
                if let s = metric.stat {
                    Text(HealthReportFormat.withUnit(s.avg, metric: metric))
                        .font(Theme.FontStyle.mono(17, weight: .medium))
                        .foregroundStyle(Theme.Palette.fg0)
                } else {
                    Text("No data")
                        .font(Theme.FontStyle.sans(13))
                        .foregroundStyle(Theme.Palette.fg3)
                }
            }
            if let s = metric.stat {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.Spacing.sm) { details(s) }
                    VStack(alignment: .leading, spacing: 2) { details(s) }
                }
                .font(Theme.FontStyle.mono(13))
                .foregroundStyle(Theme.Palette.fg3)
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func details(_ s: HealthReportPayload.Stat) -> some View {
        Text("min \(HealthReportFormat.withUnit(s.min, metric: metric)) · \(HealthReportFormat.date(s.minDate))")
        Text("max \(HealthReportFormat.withUnit(s.max, metric: metric)) · \(HealthReportFormat.date(s.maxDate))")
        Text("\(s.n) \(s.n == 1 ? "day" : "days")")
    }
}

private struct HealthReportWorkoutsCard: View {
    let workouts: HealthReportPayload.Workouts

    var body: some View {
        LedgerGroup {
            LedgerHeader(title: "Workouts")
            LedgerRule()
            HealthReportPair(label: "Workouts", value: "\(workouts.count)")
            LedgerRule()
            HealthReportPair(label: "Total time", value: HealthReportFormat.duration(seconds: workouts.totalSec))
        }
    }
}

private struct HealthReportNotableCard: View {
    let notable: HealthReportPayload.Notable

    var body: some View {
        LedgerGroup {
            LedgerHeader(title: "Notable days")
            LedgerRule()
            HealthReportPair(label: "Best recovery",
                             value: HealthReportFormat.notable(notable.bestRecovery, render: HealthReportFormat.recoveryValue))
            LedgerRule()
            HealthReportPair(label: "Worst recovery",
                             value: HealthReportFormat.notable(notable.worstRecovery, render: HealthReportFormat.recoveryValue))
            LedgerRule()
            HealthReportPair(label: "Longest sleep",
                             value: HealthReportFormat.notable(notable.longestSleep, render: HealthReportFormat.sleepValue))
        }
    }
}

private struct HealthReportPair: View {
    let label: String
    let value: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                labelText
                Spacer(minLength: Theme.Spacing.xs)
                valueText
            }
            VStack(alignment: .leading, spacing: 2) {
                labelText
                valueText
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var labelText: some View {
        Text(label)
            .font(Theme.FontStyle.sans(15))
            .foregroundStyle(Theme.Palette.fg1)
    }

    private var valueText: some View {
        Text(value)
            .font(Theme.FontStyle.mono(15, weight: .medium))
            .foregroundStyle(Theme.Palette.fg0)
    }
}

/// Activity-tab Trends entry. Probes the route once per appearance and shows
/// nothing unless it answers 200 — a 404 means HEALTH_REPORT is off.
struct HealthReportTrendsEntry: View {
    @Environment(\.api) private var api
    @State private var available = false
    @State private var probeGeneration = 0
    /// Bumped by a sync so `.task(id:)` restarts the probe; the task (and its
    /// retries) is cancelled with the view, unlike a detached `Task`.
    @State private var probeTrigger = 0

    var body: some View {
        // A zero-height anchor keeps the probe running while the entry is hidden.
        VStack(spacing: 0) {
            Color.clear.frame(height: 0).accessibilityHidden(true)
            if available {
                LedgerRule()
                NavigationLink(value: TrendsRoute.healthReport) {
                    HStack(spacing: Theme.Spacing.sm) {
                        Image(systemName: "doc.text")
                            .foregroundStyle(Theme.Palette.accent)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Health report")
                                .font(Theme.FontStyle.sans(15, weight: .medium))
                                .foregroundStyle(Theme.Palette.fg0)
                            Text("7, 30 or 90-day summary to share")
                                .font(Theme.FontStyle.sans(13))
                                .foregroundStyle(Theme.Palette.fg3)
                        }
                        Spacer(minLength: 0)
                        TrendsChevron()
                    }
                    .padding(Theme.Spacing.md)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TrendsCardPressStyle())
                .accessibilityHint("Opens the health report")
            }
        }
        .task(id: probeTrigger) { await probe() }
        .onReceive(NotificationCenter.default.publisher(for: .coachDataDidSync)) { _ in
            probeTrigger += 1
        }
        // Re-probe when a feature flag is toggled in Settings, so a flag
        // turned off hides this entry without leaving the hub.
        .onReceive(NotificationCenter.default.publisher(for: .coachFeatureFlagsDidChange)) { _ in
            probeTrigger += 1
        }
    }

    /// Only a definite answer (200 / 404) changes visibility, and only from
    /// the newest probe. An unknown answer (offline, 5xx) keeps what we last
    /// knew and retries on a short backoff while the hub is on screen, so a
    /// hub opened offline still recovers the entry once the network returns.
    @MainActor
    private func probe() async {
        probeGeneration += 1
        let generation = probeGeneration
        let service = HealthReportService(api: api)
        let delays = HealthReportService.probeRetryDelays
        // One probe up front, then one after each delay (the last delay is
        // followed by a final probe, not by giving up).
        for attempt in 0 ... delays.count {
            if let answer = await service.availability() {
                if generation == probeGeneration, !Task.isCancelled { available = answer }
                return
            }
            guard attempt < delays.count, generation == probeGeneration, !Task.isCancelled else { return }
            try? await Task.sleep(for: .seconds(delays[attempt]))
            guard generation == probeGeneration, !Task.isCancelled else { return }
        }
    }
}

#Preview { NavigationStack { HealthReportView() } }
