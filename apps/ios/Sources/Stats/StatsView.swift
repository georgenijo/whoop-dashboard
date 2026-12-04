import SwiftUI

struct StatsView: View {
    @Environment(\.api) private var api
    @Environment(\.scenePhase) private var scenePhase
    @Binding var range: DateRange
    @State private var phase: Phase = .loading
    @State private var loadedRange: DateRange?
    @State private var lastFetched: Date?
    @State private var isLoading = false
    @State private var loadGeneration = 0

    private static let staleInterval: TimeInterval = 300

    enum Phase {
        case loading
        case loaded(StatsPayload)
        case error(String)
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Progress")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.hidden, for: .navigationBar)
        }
        .task(id: range) { await load() }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active, !isLoading else { return }
            if let last = lastFetched, Date().timeIntervalSince(last) < Self.staleInterval { return }
            Task { await load() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            StatsContent(payload: .placeholder, range: range, isRefreshing: false)
                .redacted(reason: .placeholder)
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Loading stats")
        case .loaded(let payload):
            if payload.allTime.workouts == 0 {
                // Scrollable so pull-to-refresh can pick up a first sync.
                ScrollView {
                    emptyState
                        .containerRelativeFrame(.vertical)
                        .inLeadingFoldColumn()
                        .padding(.horizontal, Theme.Spacing.md)
                }
                .measuresFold()
                .refreshable { await load() }
            } else {
                StatsContent(payload: payload, range: range, loadedRange: loadedRange,
                             isRefreshing: isLoading && loadedRange != range)
                    .refreshable { await load() }
            }
        case .error(let message):
            ScrollView {
                InlineErrorCard(title: "Couldn't load stats", message: message, retry: retry)
                    .inLeadingFoldColumn()
                    .padding(Theme.Spacing.md)
            }
            .measuresFold()
            .refreshable { await load() }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label {
                Text("No stats yet")
                    .font(Theme.FontStyle.sans(20, weight: .semibold))
                    .foregroundStyle(Theme.Palette.fg0)
            } icon: {
                Image(systemName: "chart.bar.fill")
                    .foregroundStyle(Theme.Palette.recovery)
            }
        } description: {
            Text("Log some workouts and your all-time totals, records and year-over-year comparisons will show up here.")
                .font(Theme.FontStyle.sans(15))
                .foregroundStyle(Theme.Palette.fg2)
        }
    }

    /// Retry from the error card: show the loading skeleton (progress) and
    /// ignore taps while a request is already in flight, so a double tap can't
    /// start a second generation that discards the first one's success.
    @MainActor
    private func retry() {
        guard !isLoading else { return }
        // Reserve synchronously so a second queued tap sees the in-flight
        // request before the Task below gets to run.
        isLoading = true
        phase = .loading
        Task { await load() }
    }

    @MainActor
    private func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        let requested = range
        isLoading = true
        defer { if generation == loadGeneration { isLoading = false } }

        let hasData: Bool
        if case .loaded = phase { hasData = true } else { hasData = false }

        do {
            let payload = try await StatsService(api: api).load(range: requested)
            guard generation == loadGeneration else { return }
            withAnimation(.snappy) {
                phase = .loaded(payload)
                loadedRange = requested
            }
            lastFetched = Date()
        } catch {
            guard generation == loadGeneration, !Task.isCancelled else { return }
            if hasData {
                if let loadedRange, loadedRange != requested { range = loadedRange }
            } else {
                phase = .error(Self.message(for: error))
            }
        }
    }

    private static func message(for error: Error) -> String {
        switch error {
        case APIError.unauthorized: return "Your session expired. Sign in again."
        case APIError.network: return "Check your connection and try again."
        case APIError.serverError(let code): return "The server had a problem (\(code))."
        case APIError.decode, APIError.badResponse: return "The server sent something unexpected."
        default: return "Something went wrong."
        }
    }
}

private struct StatsContent: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    let payload: StatsPayload
    let range: DateRange
    var loadedRange: DateRange?
    let isRefreshing: Bool

    private var windowDays: Int { (loadedRange ?? range).days }

    private var hasWindowData: Bool { !payload.bySport.isEmpty || !payload.trend.isEmpty }

    var body: some View {
        ScrollView {
            // Inner display: all-time on one side of the fold, the selected
            // window on the other.
            FoldColumns {
                LedgerGroup {
                    AllTimeHero(allTime: payload.allTime, historyFloor: payload.historyFloor, embedded: true)
                    if !payload.yoy.metrics.isEmpty {
                        LedgerRule()
                        YearOverYearCard(yoy: payload.yoy, historyFloor: payload.historyFloor, embedded: true)
                    }
                }
            } trailing: {
                Group {
                    if hasWindowData {
                        LedgerGroup {
                            if !payload.bySport.isEmpty {
                                SportBreakdownCard(items: payload.bySport, days: windowDays,
                                                   window: payload.window(fallbackDays: windowDays), embedded: true)
                            }
                            if !payload.bySport.isEmpty, !payload.trend.isEmpty { LedgerRule() }
                            if !payload.trend.isEmpty {
                                MonthlyVolumeCard(trend: payload.trend, window: payload.window(fallbackDays: windowDays), embedded: true)
                            }
                        }
                    } else {
                        QuietWindowCard(days: windowDays)
                    }
                }
                .opacity(isRefreshing ? 0.45 : 1)
                .animation(.snappy, value: isRefreshing)
                if !payload.garminVo2max.isEmpty {
                    Vo2MaxTrendCard(rows: payload.garminVo2max, rangeLabel: payload.rangeLabel)
                }
                if !payload.records.isEmpty {
                    RecordsCard(records: payload.records)
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.bottom, Theme.Spacing.xxl)
        }
        .measuresFold()
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
    }
}

private struct QuietWindowCard: View {
    let days: Int

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "moon.zzz")
                .font(.system(size: 18))
                .foregroundStyle(Theme.Palette.fg3)
            Text("No workouts in the last \(days) days.")
                .font(Theme.FontStyle.sans(15))
                .foregroundStyle(Theme.Palette.fg2)
            Spacer(minLength: 0)
        }
        .glassCard()
    }
}

struct InlineErrorCard: View {
    let title: String
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.Palette.warning)
                Text(title)
                    .font(Theme.FontStyle.sans(17, weight: .semibold))
                    .foregroundStyle(Theme.Palette.fg0)
            }
            Text(message)
                .font(Theme.FontStyle.sans(15))
                .foregroundStyle(Theme.Palette.fg2)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: retry) {
                Text("Retry")
                    .font(Theme.FontStyle.sans(15, weight: .semibold))
                    .foregroundStyle(Theme.Palette.fg0)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Rectangle().fill(Theme.Palette.bg3))
                    .overlay(Rectangle().strokeBorder(Theme.Palette.borderStrong, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}

#Preview("Stats — sample") {
    StatsContent(payload: .placeholder, range: .d90, isRefreshing: false)
        .background(Color.black)
        .preferredColorScheme(.dark)
}
