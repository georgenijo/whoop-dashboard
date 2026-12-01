import SwiftUI

/// iOS twin of the web `/data-health` page: how complete the user's Whoop data
/// is over the last 30 or 90 days — per-metric day coverage, gaps and what they
/// affect, feature data requirements, duplicate/overlapping sleeps, and the
/// last sync per source. Read-only.
struct DataHealthView: View {
    @Environment(\.api) private var api
    @State private var window: Int
    @State private var phase: TrendsLoadable<DataHealthPayload> = .loading
    @State private var generation = 0
    @State private var refreshFailed = false

    init(initialWindow: Int = DataHealthLogic.defaultWindow) {
        _window = State(initialValue: [30, 90].contains(initialWindow) ? initialWindow : DataHealthLogic.defaultWindow)
    }

    var body: some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                DataHealthWindowBar(window: $window, windows: phase.value?.windows ?? [30, 90])
            }
            .navigationTitle("Data health")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .task(id: window) { await load() }
            .refreshable { await load() }
            .onReceive(NotificationCenter.default.publisher(for: .coachDataDidSync)) { _ in
                Task { await load() }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            TrendsDetailLoading(titles: ["Data health", "Coverage", "What missing data affects"])
        case .failed(let message):
            TrendsDetailError(title: "Data health", message: message) { Task { await load() } }
        case .loaded(let p) where p.window != window:
            // The picker moved; never show one window's numbers under another.
            TrendsDetailLoading(titles: ["Data health", "Coverage", "What missing data affects"])
        case .loaded(let p):
            ScrollView {
                // Inner display: the summary and per-day coverage on one side
                // of the fold, what it means and where data comes from on the other.
                FoldColumns {
                    DataHealthHeroCard(payload: p)
                    DataHealthCoverageCard(payload: p)
                } trailing: {
                    DataHealthAffectsCard(payload: p)
                    DataHealthWarningsCard(payload: p)
                    DataHealthSyncCard(payload: p)
                    Text(DataHealthLogic.footnote(tz: p.tz))
                        .font(Theme.FontStyle.sans(13))
                        .foregroundStyle(Theme.Palette.fg3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Theme.Spacing.md)
            }
            .scrollContentBackground(.hidden)
            .measuresFold()
            .safeAreaInset(edge: .bottom) {
                if refreshFailed {
                    Label("Refresh failed. Showing previously loaded data.", systemImage: "wifi.exclamationmark")
                        .font(Theme.FontStyle.sans(13))
                        .foregroundStyle(Theme.Palette.warning)
                        .padding(Theme.Spacing.sm)
                        .frame(maxWidth: .infinity)
                        .background(Theme.Palette.bg2)
                }
            }
        }
    }

    @MainActor
    private func load() async {
        generation += 1
        let mine = generation
        let requested = window
        if case .failed = phase { phase = .loading }
        do {
            let payload = try await DataHealthService(api: api).load(window: requested)
            guard mine == generation, !Task.isCancelled, requested == window else { return }
            // The server falls back to its default for a window it doesn't
            // offer; follow it so the picker matches the data shown.
            if payload.window != requested { window = payload.window }
            phase = .loaded(payload)
            refreshFailed = false
        } catch {
            guard mine == generation, !Task.isCancelled, !APIError.isCancellation(error),
                  requested == window else { return }
            // Feature switched off while open: drop the data rather than keep a
            // report the server no longer serves. Otherwise keep data only for a
            // same-window refresh failure, so a window is never mislabelled.
            if DataHealthLogic.isFeatureOff(error) {
                refreshFailed = false
                phase = .failed(DataHealthLogic.describe(error))
            } else if let current = phase.value, current.window == requested {
                refreshFailed = true
            } else {
                phase = .failed(DataHealthLogic.describe(error))
            }
        }
    }
}

// MARK: Window picker

/// The web page's "30 days / 90 days" toggle, styled like `RangePicker`.
private struct DataHealthWindowBar: View {
    @Binding var window: Int
    let windows: [Int]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(windows, id: \.self) { w in
                let selected = w == window
                Button {
                    window = w
                } label: {
                    Text("\(w) DAYS")
                        .font(Theme.FontStyle.mono(13, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Theme.Palette.accent : Theme.Palette.fg3)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .overlay(alignment: .bottom) {
                            if selected {
                                Rectangle()
                                    .fill(Theme.Palette.accent)
                                    .frame(height: 2)
                                    .padding(.horizontal, 8)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(w) days")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: window)
        .inLeadingFoldColumn()
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.xs)
        .background(Theme.Palette.bg0.opacity(0.92))
        .measuresFold()
    }
}

// MARK: Cards

private struct DataHealthHeroCard: View {
    let payload: DataHealthPayload

    var body: some View {
        let p = payload
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            TrendsCardLabel("Data health", trailing: "\(p.window) days")
            Text(DataHealthLogic.windowSubtitle(p))
                .font(Theme.FontStyle.sans(13))
                .foregroundStyle(Theme.Palette.fg2)
                .fixedSize(horizontal: false, vertical: true)
            TrendsStatGrid(tiles: [
                TrendsStat(id: "core", label: "Core coverage", value: DataHealthLogic.percent(p.overallPct),
                           caption: "Recovery, sleep, strain"),
                TrendsStat(id: "missing", label: "Missing metric-days", value: "\(DataHealthLogic.totalMissing(p))",
                           caption: "Across \(DataHealthLogic.dailyMetrics(p).count) daily metrics"),
                TrendsStat(id: "newest", label: "Newest data",
                           value: p.latestDataDate.map(DataHealthLogic.shortDate) ?? "—",
                           caption: DataHealthLogic.newestCaption(latest: p.latestDataDate, today: p.today)),
                TrendsStat(id: "warnings", label: "Data warnings", value: "\(p.warningTotal)",
                           caption: "Duplicate or overlapping sleeps"),
            ], columns: 2)
        }
        .glassCard(tint: .recovery, padding: Theme.Spacing.md)
    }
}

private struct DataHealthCoverageCard: View {
    let payload: DataHealthPayload

    var body: some View {
        let p = payload
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            TrendsCardLabel("Coverage", trailing: "\(p.window) days")
            Text("One cell per day, oldest on the left. Today stays dashed until its data arrives.")
                .font(Theme.FontStyle.sans(13))
                .foregroundStyle(Theme.Palette.fg2)
                .fixedSize(horizontal: false, vertical: true)
            if !DataHealthLogic.hasAnyData(p) {
                DataHealthEmpty(title: "No Whoop data in this window",
                                sub: "Connect Whoop or run a sync from Settings; coverage fills in as days arrive.")
            } else {
                ForEach(DataHealthLogic.groups, id: \.self) { group in
                    let rows = p.metrics.filter { $0.group == group }
                    if !rows.isEmpty {
                        Text(group.uppercased())
                            .font(Theme.FontStyle.sans(11, weight: .semibold))
                            .tracking(0.5)
                            .foregroundStyle(Theme.Palette.fg3)
                            .padding(.top, Theme.Spacing.xs)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(rows) { m in
                            DataHealthMetricRow(metric: m)
                        }
                    }
                }
                axis
                legend
            }
        }
        .glassCard(padding: Theme.Spacing.md)
    }

    private var axis: some View {
        let dates = payload.dates
        return HStack {
            Text(dates.first.map(DataHealthLogic.shortDate) ?? "")
            Spacer()
            Text(dates.isEmpty ? "" : DataHealthLogic.shortDate(dates[dates.count / 2]))
            Spacer()
            Text("Today")
        }
        .font(Theme.FontStyle.mono(11))
        .foregroundStyle(Theme.Palette.fg3)
        .accessibilityHidden(true)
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
        legendItem(DataHealthCell.presentColor, "Recorded")
        legendItem(DataHealthCell.missingColor, "Missing")
        legendItem(DataHealthCell.activityColor, "Workout day")
        legendItem(DataHealthCell.idleColor, "Rest day / not recorded")
    }

    private func legendItem(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(label)
                .font(Theme.FontStyle.sans(12))
                .foregroundStyle(Theme.Palette.fg2)
        }
    }
}

private struct DataHealthMetricRow: View {
    let metric: DataHealthPayload.Metric

    var body: some View {
        let m = metric
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.label)
                        .font(Theme.FontStyle.sans(15, weight: .medium))
                        .foregroundStyle(Theme.Palette.fg0)
                    Text(DataHealthLogic.metricSubtitle(m))
                        .font(Theme.FontStyle.sans(12))
                        .foregroundStyle(Theme.Palette.fg2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(DataHealthLogic.metricValue(m))
                        .font(Theme.FontStyle.mono(15, weight: .semibold))
                        .foregroundStyle(statusColor(m))
                    Text(DataHealthLogic.metricCaption(m))
                        .font(Theme.FontStyle.mono(11))
                        .foregroundStyle(Theme.Palette.fg3)
                }
            }
            .accessibilityElement(children: .combine)
            DataHealthStrip(metric: m)
        }
        .padding(.vertical, 6)
    }

    private func statusColor(_ m: DataHealthPayload.Metric) -> Color {
        switch m.status {
        case "complete", "good": return Theme.Palette.success
        case "patchy": return Theme.Palette.warning
        case "poor", "none": return Theme.Palette.danger
        default: return Theme.Palette.fg3
        }
    }
}

private struct DataHealthStrip: View {
    let metric: DataHealthPayload.Metric

    var body: some View {
        let spacing: CGFloat = metric.days.count > 45 ? 1 : 2
        HStack(spacing: spacing) {
            ForEach(metric.days, id: \.date) { day in
                DataHealthCell(state: day.state, activity: metric.isActivity)
            }
        }
        .frame(height: 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DataHealthLogic.stripAccessibilityLabel(metric))
    }
}

private struct DataHealthCell: View {
    let state: String
    let activity: Bool

    static let presentColor = Theme.Palette.recovery
    static let activityColor = Theme.Palette.sleepDeep
    static let missingColor = Theme.Palette.danger
    static let idleColor = Theme.Palette.bg4

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 1.5)
        switch state {
        case "present":
            shape.fill(activity ? Self.activityColor : Self.presentColor).frame(maxWidth: .infinity)
        case "missing":
            shape.fill(Self.missingColor).frame(maxWidth: .infinity)
        case "pending":
            shape.strokeBorder(Theme.Palette.borderStrong, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                .frame(maxWidth: .infinity)
        default:
            shape.fill(Self.idleColor).frame(maxWidth: .infinity)
        }
    }
}

private struct DataHealthAffectsCard: View {
    let payload: DataHealthPayload

    var body: some View {
        let p = payload
        let gappy = DataHealthLogic.gappy(p)
        let hasData = DataHealthLogic.hasAnyData(p)
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            TrendsCardLabel("What missing data affects")
            Text("Features that need a minimum amount of history, and what gaps do to the rest")
                .font(Theme.FontStyle.sans(13))
                .foregroundStyle(Theme.Palette.fg2)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(p.requirements) { r in
                DataHealthItem(title: r.feature, meta: DataHealthLogic.requirementMeta(r),
                               metaColor: r.met ? Theme.Palette.success : Theme.Palette.warning,
                               detail: r.explanation)
            }
            if !gappy.isEmpty {
                ForEach(gappy) { m in
                    DataHealthItem(title: m.label, meta: DataHealthLogic.missingDays(m.missing), detail: m.affects)
                }
            } else if hasData {
                DataHealthNote("No missing days in this window — every trend has full data.")
            }
            if !hasData && p.requirements.isEmpty {
                DataHealthNote("Once data arrives, this lists what each gap affects.")
            }
        }
        .glassCard(tint: .strain, padding: Theme.Spacing.md)
    }
}

private struct DataHealthWarningsCard: View {
    let payload: DataHealthPayload

    var body: some View {
        let p = payload
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            TrendsCardLabel("Duplicates & overlaps", trailing: p.warningTotal > 0 ? "\(p.warningTotal)" : nil)
            Text("Same rules the charts use: one main sleep per day (the longest), naps kept separate")
                .font(Theme.FontStyle.sans(13))
                .foregroundStyle(Theme.Palette.fg2)
                .fixedSize(horizontal: false, vertical: true)
            if p.warnings.isEmpty {
                DataHealthNote("No duplicate or overlapping sleeps in this window.")
            } else {
                ForEach(Array(p.warnings.enumerated()), id: \.offset) { _, w in
                    DataHealthItem(title: w.title, meta: DataHealthLogic.shortDate(w.date), detail: w.detail)
                }
                if let more = DataHealthLogic.moreWarningsNote(p) {
                    DataHealthNote(more)
                }
            }
        }
        .glassCard(padding: Theme.Spacing.md)
    }
}

private struct DataHealthSyncCard: View {
    let payload: DataHealthPayload

    var body: some View {
        let p = payload
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            TrendsCardLabel("Last sync by source")
            Text("From your recent sync history")
                .font(Theme.FontStyle.sans(13))
                .foregroundStyle(Theme.Palette.fg2)
            if p.sync.isEmpty {
                DataHealthNote(DataHealthLogic.emptySyncText(latest: p.latestDataDate))
            } else {
                ForEach(p.sync) { s in
                    let badge = DataHealthLogic.syncBadge(s)
                    DataHealthItem(title: s.label, meta: badge.text, metaColor: color(badge.tone),
                                   detail: DataHealthLogic.syncDetail(s, tz: p.tz))
                }
            }
        }
        .glassCard(padding: Theme.Spacing.md)
    }

    private func color(_ tone: DataHealthLogic.SyncTone) -> Color {
        switch tone {
        case .ok: return Theme.Palette.success
        case .bad: return Theme.Palette.danger
        case .muted: return Theme.Palette.fg3
        }
    }
}

// MARK: Building blocks

private struct DataHealthItem: View {
    let title: String
    let meta: String
    var metaColor: Color = Theme.Palette.fg3
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                    titleText
                    Spacer(minLength: 8)
                    metaText
                }
                VStack(alignment: .leading, spacing: 2) {
                    titleText
                    metaText
                }
            }
            Text(detail)
                .font(Theme.FontStyle.sans(13))
                .foregroundStyle(Theme.Palette.fg1)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 6)
        .overlay(alignment: .top) { LedgerRule() }
        .accessibilityElement(children: .combine)
    }

    private var titleText: some View {
        Text(title)
            .font(Theme.FontStyle.sans(15, weight: .medium))
            .foregroundStyle(Theme.Palette.fg0)
    }

    private var metaText: some View {
        Text(meta)
            .font(Theme.FontStyle.mono(11))
            .foregroundStyle(metaColor)
    }
}

private struct DataHealthNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Theme.FontStyle.sans(13))
            .foregroundStyle(Theme.Palette.fg2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct DataHealthEmpty: View {
    let title: String
    let sub: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(Theme.FontStyle.sans(15, weight: .medium))
                .foregroundStyle(Theme.Palette.fg0)
            Text(sub)
                .font(Theme.FontStyle.sans(13))
                .foregroundStyle(Theme.Palette.fg2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, Theme.Spacing.sm)
    }
}

// MARK: Trends hub entry

/// Data health card for the Trends hub. Probes the endpoint and renders
/// nothing while loading or when the server reports the feature off (404), so
/// the entry shows exactly when `DATA_HEALTH=1` is on.
struct DataHealthHubEntry: View {
    @Environment(\.api) private var api
    @State private var state: EntryState = .pending
    @State private var generation = 0
    @State private var refreshFailed = false

    enum EntryState {
        case pending, hidden, failed(String), loaded(DataHealthPayload)
    }

    var body: some View {
        VStack(spacing: 0) {
            switch state {
            case .pending, .hidden:
                Color.clear.frame(height: 0)
            case .failed(let message):
                LedgerRule()
                TrendsErrorCard(title: "Data health", message: message, embedded: true) {
                    Task { await load() }
                }
            case .loaded(let p):
                LedgerRule()
                NavigationLink(value: TrendsRoute.dataHealth) {
                    card(p)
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

    private func card(_ p: DataHealthPayload) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Text("Data health")
                    .font(Theme.FontStyle.sans(15, weight: .medium))
                    .foregroundStyle(Theme.Palette.fg0)
                Spacer()
                TrendsChevron()
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(DataHealthLogic.percent(p.overallPct))
                    .font(Theme.FontStyle.mono(30, weight: .medium))
                    .foregroundStyle(Theme.Palette.fg0)
                    .contentTransition(.numericText())
                Text("core coverage · \(p.window) days")
                    .font(Theme.FontStyle.mono(13))
                    .foregroundStyle(Theme.Palette.recovery)
            }
            Text(DataHealthLogic.hubCaption(p))
                .font(Theme.FontStyle.mono(11))
                .foregroundStyle(Theme.Palette.fg2)
            if refreshFailed {
                Label("Refresh failed", systemImage: "wifi.exclamationmark")
                    .font(Theme.FontStyle.mono(11))
                    .foregroundStyle(Theme.Palette.warning)
            }
        }
        .padding(Theme.Spacing.md)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @MainActor
    private func load() async {
        generation += 1
        let mine = generation
        do {
            let payload = try await DataHealthService(api: api).load(window: DataHealthLogic.defaultWindow)
            guard mine == generation else { return }
            state = .loaded(payload)
            refreshFailed = false
        } catch {
            guard mine == generation, !Task.isCancelled, !APIError.isCancellation(error) else { return }
            if DataHealthLogic.isFeatureOff(error) {
                state = .hidden
                refreshFailed = false
            } else if case .loaded = state {
                refreshFailed = true // keep the last good reading; the next sync retries
            } else {
                state = .failed(TrendsLoadError.describe(error))
            }
        }
    }
}
