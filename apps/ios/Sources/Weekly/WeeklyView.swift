import SwiftUI

/// Weekly Review: this week against last week, the iOS twin of the web
/// `/weekly` page (gated server-side by `WEEKLY_REVIEW=1`).
struct WeeklyView: View {
    @Environment(\.api) private var api
    @State private var phase: Phase = .loading
    @State private var loadGeneration = 0

    enum Phase {
        case loading
        case off
        case failed(String)
        case loaded(WeeklyPayload)
    }

    var body: some View {
        content
            .navigationTitle("Weekly review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if let payload = loadedPayload {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: WeeklyFormat.shareText(payload)) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
            .task { await load() }
            .refreshable { await load() }
            .onReceive(NotificationCenter.default.publisher(for: .coachDataDidSync)) { _ in
                Task { await load() }
            }
    }

    private var loadedPayload: WeeklyPayload? {
        if case .loaded(let payload) = phase { return payload }
        return nil
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            TrendsDetailLoading(titles: ["Highlights", "Daily averages"])
        case .off:
            message(title: "Weekly review is off", body: "This feature isn't enabled on the server.")
        case .failed(let message):
            TrendsDetailError(title: "Weekly review", message: message) { Task { await load() } }
        case .loaded(let payload):
            ScrollView {
                if payload.empty {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        WeeklyRangeCaption(payload: payload)
                        WeeklyCard(title: "Not enough data") {
                            WeeklyNote("No scored recovery, sleep, strain or workouts in the last 7 days. Sync your Whoop data and check back.")
                        }
                    }
                    .inLeadingFoldColumn()
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.vertical, Theme.Spacing.sm)
                } else {
                    FoldColumns {
                        WeeklyRangeCaption(payload: payload)
                        if !payload.comparable {
                            WeeklyNotice(text: WeeklyFormat.notComparable(payload))
                        }
                        if !payload.highlights.isEmpty {
                            WeeklyHighlightsCard(highlights: payload.highlights)
                        }
                        WeeklyAveragesCard(payload: payload)
                    } trailing: {
                        WeeklyRecoveryDaysCard(payload: payload)
                        WeeklySleepCard(payload: payload)
                        WeeklyTrainingCard(workouts: payload.workouts)
                    }
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.vertical, Theme.Spacing.sm)
                }
            }
            .scrollContentBackground(.hidden)
            .measuresFold()
        }
    }

    private func message(title: String, body: String) -> some View {
        ScrollView {
            WeeklyCard(title: title) { WeeklyNote(body) }
                .inLeadingFoldColumn()
                .padding(Theme.Spacing.md)
        }
        .measuresFold()
    }

    @MainActor
    private func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        do {
            let payload = try await WeeklyService(api: api).load()
            guard generation == loadGeneration else { return }
            phase = payload.map(Phase.loaded) ?? .off
        } catch {
            guard generation == loadGeneration, !Task.isCancelled, !APIError.isCancellation(error) else { return }
            // Keep a loaded review on a failed refresh; only a first load shows the error.
            if case .loaded = phase { return }
            phase = .failed(TrendsLoadError.describe(error))
        }
    }
}

// MARK: Entry point

/// Trends hub card that opens the Weekly Review. Loads the review itself and
/// renders nothing until the server answers 200, so a 404 (flag off) or a
/// failed probe leaves no trace in the hub.
struct WeeklyReviewEntry: View {
    @Environment(\.api) private var api
    @State private var state: EntryState = .hidden
    @State private var probeGeneration = 0

    enum EntryState: Equatable {
        case hidden
        case visible(preview: String)
    }

    enum ProbeResult: Equatable {
        case available(preview: String)
        case off
        case failed
    }

    /// Only a 200 reveals the card and only a 404 hides it; a failed probe
    /// keeps whatever the last confirmed answer was.
    nonisolated static func next(_ state: EntryState, after result: ProbeResult) -> EntryState {
        switch result {
        case .available(let preview): return .visible(preview: preview)
        case .off: return .hidden
        case .failed: return state
        }
    }

    var body: some View {
        Group {
            if case .visible(let preview) = state {
                NavigationLink(value: TrendsRoute.weekly) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Weekly review")
                                .font(Theme.FontStyle.sans(15, weight: .semibold))
                                .foregroundStyle(Theme.Palette.fg0)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(Theme.FontStyle.sans(13, weight: .semibold))
                                .foregroundStyle(Theme.Palette.fg3)
                        }
                        Text(preview)
                            .font(Theme.FontStyle.sans(13))
                            .foregroundStyle(Theme.Palette.fg2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(padding: Theme.Spacing.md)
                }
                .buttonStyle(TrendsCardPressStyle())
                .accessibilityHint("Opens details")
            }
        }
        .task { await probe() }
        .onReceive(NotificationCenter.default.publisher(for: .coachDataDidSync)) { _ in
            Task { await probe() }
        }
        // Re-probe when a feature flag is toggled in Settings, so a flag
        // turned off hides this entry without leaving the hub.
        .onReceive(NotificationCenter.default.publisher(for: .coachFeatureFlagsDidChange)) { _ in
            Task { await probe() }
        }
    }

    @MainActor
    private func probe() async {
        probeGeneration += 1
        let generation = probeGeneration
        let result: ProbeResult
        do {
            if let payload = try await WeeklyService(api: api).load() {
                result = .available(preview: Self.preview(payload))
            } else {
                result = .off
            }
        } catch {
            result = .failed
        }
        // Overlapping probes (appear + sync): only the newest one may commit.
        guard generation == probeGeneration else { return }
        state = Self.next(state, after: result)
    }

    /// First highlight, else the date window.
    nonisolated static func preview(_ p: WeeklyPayload) -> String {
        p.highlights.first ?? WeeklyFormat.range(p.current)
    }
}

// MARK: Cards

private struct WeeklyCard<Content: View>: View {
    let title: String
    var trailing: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            TrendsCardLabel(title, trailing: trailing)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(padding: Theme.Spacing.md)
    }
}

private struct WeeklyNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Theme.FontStyle.sans(13))
            .foregroundStyle(Theme.Palette.fg2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct WeeklyRangeCaption: View {
    let payload: WeeklyPayload

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(WeeklyFormat.range(payload.current))
                .font(Theme.FontStyle.mono(13, weight: .medium))
                .foregroundStyle(Theme.Palette.fg1)
            if payload.comparable {
                Text("vs \(WeeklyFormat.range(payload.previous))")
                    .font(Theme.FontStyle.mono(11))
                    .foregroundStyle(Theme.Palette.fg3)
            }
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct WeeklyNotice: View {
    let text: String

    var body: some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "info.circle")
        }
        .font(Theme.FontStyle.sans(13))
        .foregroundStyle(Theme.Palette.warning)
        .padding(Theme.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Palette.bg2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct WeeklyHighlightsCard: View {
    let highlights: [String]

    var body: some View {
        WeeklyCard(title: "Highlights") {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                ForEach(highlights, id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(Theme.Palette.fg3)
                        Text(line)
                            .foregroundStyle(Theme.Palette.fg0)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(Theme.FontStyle.sans(15))
                }
            }
        }
    }
}

private struct WeeklyAveragesCard: View {
    let payload: WeeklyPayload

    var body: some View {
        WeeklyCard(title: "Daily averages") {
            Text("Changes under the noise threshold read as “no real change”.")
                .font(Theme.FontStyle.sans(12))
                .foregroundStyle(Theme.Palette.fg3)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(Array(payload.metrics.enumerated()), id: \.element.id) { index, metric in
                    if index > 0 {
                        Rectangle().fill(Theme.Palette.borderSubtle).frame(height: 1)
                    }
                    WeeklyMetricRow(metric: metric, comparable: payload.comparable)
                        .padding(.vertical, Theme.Spacing.xs)
                }
            }
        }
    }
}

private struct WeeklyMetricRow: View {
    let metric: WeeklyPayload.Metric
    let comparable: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(metric.label)
                    .font(Theme.FontStyle.sans(15))
                    .foregroundStyle(Theme.Palette.fg1)
                Spacer(minLength: 8)
                Text(WeeklyFormat.value(metric, metric.current))
                    .font(Theme.FontStyle.mono(15, weight: .medium))
                    .foregroundStyle(Theme.Palette.fg0)
                if metric.currentN > 0 {
                    Text("· \(metric.currentN)d")
                        .font(Theme.FontStyle.mono(11))
                        .foregroundStyle(Theme.Palette.fg3)
                }
            }
            if comparable {
                HStack(alignment: .firstTextBaseline) {
                    Text("Last week \(WeeklyFormat.value(metric, metric.previous))")
                        .foregroundStyle(Theme.Palette.fg3)
                    Spacer(minLength: 8)
                    Text(WeeklyFormat.delta(metric))
                        .foregroundStyle(Self.color(metric.tone))
                }
                .font(Theme.FontStyle.mono(12))
            }
        }
        .accessibilityElement(children: .combine)
    }

    static func color(_ tone: WeeklyPayload.Metric.Tone?) -> Color {
        switch tone {
        case .good: return Theme.Palette.success
        case .bad: return Theme.Palette.danger
        case .neutral, .none: return Theme.Palette.fg2
        }
    }
}

/// Label/value rows, the iPhone form of the web page's `<dl>` cards.
private struct WeeklyFacts: View {
    struct Row: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    let rows: [Row]

    init(rows: [(String, String)]) {
        self.rows = rows.map { Row(label: $0.0, value: $0.1) }
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.xs) {
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline) {
                    Text(row.label)
                        .font(Theme.FontStyle.sans(15))
                        .foregroundStyle(Theme.Palette.fg2)
                    Spacer(minLength: 8)
                    Text(row.value)
                        .font(Theme.FontStyle.mono(15, weight: .medium))
                        .foregroundStyle(Theme.Palette.fg0)
                        .multilineTextAlignment(.trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct WeeklyRecoveryDaysCard: View {
    let payload: WeeklyPayload

    var body: some View {
        WeeklyCard(title: "Recovery days") {
            if payload.bestRecovery != nil {
                WeeklyFacts(rows: [
                    ("Best", WeeklyFormat.recoveryDay(payload.bestRecovery)),
                    ("Worst", WeeklyFormat.recoveryDay(payload.worstRecovery)),
                ])
            } else {
                WeeklyNote("No scored recovery this week.")
            }
        }
    }
}

private struct WeeklySleepCard: View {
    let payload: WeeklyPayload

    var body: some View {
        WeeklyCard(title: "Sleep consistency") {
            WeeklyFacts(rows: [
                ("Nights under 7 h", payload.sleepNights > 0 ? "\(payload.shortNights) of \(payload.sleepNights)" : "—"),
                ("Bedtime spread", payload.consistency.map { WeeklyFormat.spread($0.bedtimeStdMin) } ?? "—"),
                ("Wake spread", payload.consistency.map { WeeklyFormat.spread($0.wakeStdMin) } ?? "—"),
            ])
            if payload.consistency == nil {
                WeeklyNote("Bed/wake spread needs at least 5 nights with times.")
            }
        }
    }
}

private struct WeeklyTrainingCard: View {
    let workouts: WeeklyPayload.Workouts

    var body: some View {
        WeeklyCard(title: "Training") {
            WeeklyFacts(rows: [
                ("Workouts", "\(workouts.count)"),
                ("Total time", workouts.count > 0 ? WeeklyFormat.minutes(workouts.totalMin) : "—"),
                ("Zone 2", workouts.zone2Min.map(WeeklyFormat.minutes) ?? "—"),
            ])
        }
    }
}

#Preview { NavigationStack { WeeklyView() } }
