import SwiftUI

/// Everything recorded on one calendar day: recovery, sleep, day strain,
/// workouts and journal, with a one-line recap. Mirrors the web `/day/[date]`
/// page (DAY_DETAIL=1). Prev/next step a calendar day; the calendar menu
/// jumps to any day that has data.
struct DayDetailView: View {
    @Environment(\.api) private var api
    /// The day being shown or requested. nil = today in the user's timezone,
    /// resolved by the server on the first load.
    @State private var date: String?
    @State private var payload: DayDetailPayload?
    @State private var loading = false
    @State private var failure: String?
    @State private var loadGeneration = 0

    init(date: String? = nil, preloaded: DayDetailPayload? = nil) {
        _date = State(initialValue: date ?? preloaded?.date)
        _payload = State(initialValue: preloaded)
    }

    var body: some View {
        content
            .navigationTitle(anchor.map { DayDetailFormat.title($0) } ?? "Day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar { toolbar }
            // Always fetch on open and on every date change: a preloaded
            // payload is drawn at once but may be hours old.
            .task(id: date) { await load() }
            .refreshable { await load() }
            .safeAreaInset(edge: .bottom) {
                if let failure, payload != nil {
                    Button { go(to: date) } label: {
                        Label("\(failure) Tap to retry.", systemImage: "wifi.exclamationmark")
                            .font(Theme.FontStyle.sans(13))
                            .foregroundStyle(Theme.Palette.warning)
                            .padding(Theme.Spacing.sm)
                            .frame(maxWidth: .infinity)
                            .background(Theme.Palette.bg2)
                    }
                    .buttonStyle(.plain)
                }
            }
    }

    /// The day prev/next step from: the requested day, even when its load
    /// failed, so a failure never makes stepping skip or stall.
    private var anchor: String? { date ?? payload?.date }

    @ViewBuilder
    private var content: some View {
        if let day = payload {
            ScrollView {
                if day.hasAnyData {
                    FoldColumns {
                        DayHeader(day: day)
                        DayRecoveryCard(recovery: day.recovery)
                        DaySleepCard(sleep: day.sleep, naps: day.naps)
                    } trailing: {
                        DayStrainCard(strain: day.strain)
                        DayWorkoutsCard(workouts: day.workouts)
                        if !day.journal.isEmpty { DayJournalCard(entries: day.journal) }
                    }
                    .padding(Theme.Spacing.md)
                } else {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        DayHeader(day: day)
                        DayEmptyCard(day: day) { go(to: $0) }
                    }
                    .inLeadingFoldColumn()
                    .padding(Theme.Spacing.md)
                }
            }
            .scrollContentBackground(.hidden)
            .measuresFold()
            // Dim only while a different day is on its way in.
            .opacity(day.date != anchor && (loading || failure != nil) ? 0.5 : 1)
            .animation(.snappy(duration: 0.2), value: loading)
        } else if let failure {
            TrendsDetailError(title: "Day", message: failure) { go(to: date) }
        } else {
            TrendsDetailLoading(titles: ["Recovery", "Sleep", "Day strain", "Workouts"])
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if let current = anchor, let today = payload?.today {
                let prev = DayDetailFormat.addDays(current, -1)
                let next = DayDetailFormat.nextDay(after: current, today: today)
                Button {
                    go(to: prev)
                } label: {
                    Label("Previous day", systemImage: "chevron.left")
                }
                .accessibilityValue(prev.map { DayDetailFormat.short($0) } ?? "")
                .disabled(prev == nil)

                Button {
                    go(to: next)
                } label: {
                    Label("Next day", systemImage: "chevron.right")
                }
                .disabled(next == nil)
                .accessibilityValue(next.map { DayDetailFormat.short($0) } ?? "In the future")

                if let picker = payload?.pickerDates, !picker.isEmpty {
                    Menu {
                        Picker("Jump to a day with data", selection: Binding<String>(
                            get: { current },
                            set: { go(to: $0) }
                        )) {
                            ForEach(picker, id: \.self) { d in
                                Text(DayDetailFormat.short(d)).tag(d)
                            }
                        }
                    } label: {
                        Label("Jump to a day", systemImage: "calendar")
                    }
                }
            }
        }
    }

    /// Request `target`. Re-requesting the current date (Retry, or stepping
    /// back onto a day whose load failed) reloads instead of being a no-op.
    private func go(to target: String?) {
        guard let target else {
            Task { await load() }
            return
        }
        if target == date {
            Task { await load() }
        } else {
            date = target
        }
    }

    @MainActor
    private func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        let requested = date
        loading = true
        // A new request supersedes the last failure; it reappears only if
        // this one fails too, so a stale Retry can't double-fire.
        failure = nil
        do {
            let day = try await DayDetailService(api: api).load(date: requested)
            guard generation == loadGeneration else { return }
            payload = day
            failure = nil
            loading = false
            // Pin "today" to a concrete date so stepping has a base.
            if date == nil { date = day.date }
        } catch {
            guard generation == loadGeneration, !Task.isCancelled, !APIError.isCancellation(error) else { return }
            // Keep whatever day is on screen; the inset reports the failure.
            failure = TrendsLoadError.describe(error)
            loading = false
        }
    }
}

// MARK: - Sections

private struct DayHeader: View {
    let day: DayDetailPayload

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                Text(DayDetailFormat.long(day.date))
                    .font(Theme.FontStyle.display(22))
                    .foregroundStyle(Theme.Palette.fg0)
                    .fixedSize(horizontal: false, vertical: true)
                if day.isToday {
                    Text("Today")
                        .font(Theme.FontStyle.mono(12, weight: .semibold))
                        .foregroundStyle(Theme.Palette.accent)
                }
            }
            Text(day.recap)
                .font(Theme.FontStyle.sans(15))
                .foregroundStyle(Theme.Palette.fg1)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Theme.Spacing.xs)
        .accessibilityElement(children: .combine)
    }
}

private struct DaySection<Content: View>: View {
    let title: String
    var tint: GlassTint = .neutral
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            TrendsCardLabel(title)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(tint: tint, padding: Theme.Spacing.md)
    }
}

private struct DayEmptyNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.FontStyle.sans(15))
            .foregroundStyle(Theme.Palette.fg2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct DayBigValue: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.FontStyle.mono(34, weight: .semibold))
            .foregroundStyle(Theme.Palette.fg0)
            .contentTransition(.numericText())
    }
}

private struct DayRecoveryCard: View {
    let recovery: DayDetailPayload.Recovery?

    var body: some View {
        DaySection(title: "Recovery", tint: .recovery) {
            if let r = recovery {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                    DayBigValue(text: r.score.map { "\(Int($0.rounded()))%" } ?? DayDetailFormat.dash)
                    if let band = r.band {
                        Text(band.label)
                            .font(Theme.FontStyle.mono(13, weight: .semibold))
                            .foregroundStyle(DayDetailFormat.color(band))
                    }
                }
                TrendsStatGrid(tiles: [
                    TrendsStat(id: "hrv", label: "HRV", value: DayDetailFormat.fixed(r.hrv), unit: "ms", accent: Theme.Palette.hrv),
                    TrendsStat(id: "rhr", label: "Resting HR", value: DayDetailFormat.fixed(r.rhr), unit: "bpm", accent: Theme.Palette.rhr),
                    TrendsStat(id: "resp", label: "Resp. rate", value: DayDetailFormat.fixed(r.respiratoryRate, digits: 1), unit: "rpm", accent: Theme.Palette.respiration),
                    TrendsStat(id: "skin", label: "Skin temp", value: DayDetailFormat.fixed(r.skinTemp, digits: 1), unit: "°C", accent: Theme.Palette.skinTemp),
                    TrendsStat(id: "spo2", label: "SpO₂", value: DayDetailFormat.fixed(r.spo2), unit: "%", accent: Theme.Palette.spo2),
                ])
            } else {
                DayEmptyNote(text: "No recovery recorded.")
            }
        }
    }
}

private struct DaySleepCard: View {
    let sleep: DayDetailPayload.Sleep?
    let naps: DayDetailPayload.Naps

    var body: some View {
        DaySection(title: "Sleep", tint: .sleep) {
            if let s = sleep {
                DayBigValue(text: DayDetailFormat.hm(ms: s.asleepMs))
                if let window = DayDetailFormat.sleepWindow(s) {
                    Text(window)
                        .font(Theme.FontStyle.mono(13))
                        .foregroundStyle(Theme.Palette.fg2)
                }
                TrendsStatGrid(tiles: [
                    TrendsStat(id: "perf", label: "Performance", value: DayDetailFormat.fixed(s.performance), unit: "%"),
                    TrendsStat(id: "eff", label: "Efficiency", value: DayDetailFormat.fixed(s.efficiency), unit: "%"),
                    TrendsStat(id: "cons", label: "Consistency", value: DayDetailFormat.fixed(s.consistency), unit: "%"),
                    TrendsStat(id: "dist", label: "Disturbances", value: DayDetailFormat.fixed(s.disturbances)),
                    TrendsStat(id: "need", label: "Sleep need", value: DayDetailFormat.hm(ms: s.needMs)),
                ])
                if !s.stages.isEmpty { DayStageBar(stages: s.stages) }
                if naps.count > 0 {
                    DayEmptyNote(text: "Plus \(DayDetailFormat.naps(naps)) · \(DayDetailFormat.hm(ms: naps.totalMs))")
                }
            } else if naps.count > 0 {
                DayEmptyNote(text: "No main sleep recorded · \(DayDetailFormat.naps(naps)) (\(DayDetailFormat.hm(ms: naps.totalMs)))")
            } else {
                DayEmptyNote(text: "No sleep recorded.")
            }
        }
    }
}

private struct DayStageBar: View {
    let stages: [DayDetailPayload.Stage]

    static func color(_ key: DayDetailPayload.Stage.Key) -> Color {
        switch key {
        case .deep: return Theme.Palette.sleepDeep
        case .rem: return Theme.Palette.sleepRem
        case .light: return Theme.Palette.sleepLight
        case .awake: return Theme.Palette.fg3
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            GeometryReader { geometry in
                let gaps = CGFloat(max(0, stages.count - 1)) * 2
                HStack(spacing: 2) {
                    ForEach(stages) { stage in
                        Rectangle()
                            .fill(Self.color(stage.key))
                            .frame(width: max(0, geometry.size.width - gaps) * stage.pct / 100)
                    }
                }
            }
            .frame(height: 12)
            .accessibilityHidden(true)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Spacing.sm) { legend }
                VStack(alignment: .leading, spacing: 4) { legend }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Sleep stages")
    }

    @ViewBuilder
    private var legend: some View {
        ForEach(stages) { stage in
            HStack(spacing: 6) {
                Rectangle().fill(Self.color(stage.key)).frame(width: 8, height: 8)
                Text("\(stage.label) \(DayDetailFormat.hm(ms: stage.ms))")
                    .font(Theme.FontStyle.mono(12))
                    .foregroundStyle(Theme.Palette.fg2)
                    .fixedSize()
            }
        }
    }
}

private struct DayStrainCard: View {
    let strain: DayDetailPayload.Strain?

    var body: some View {
        DaySection(title: "Day strain", tint: .strain) {
            if let s = strain {
                DayBigValue(text: DayDetailFormat.fixed(s.strain, digits: 1))
                TrendsStatGrid(tiles: [
                    TrendsStat(id: "kcal", label: "Calories", value: DayDetailFormat.kcal(s.kcal)),
                    TrendsStat(id: "avg", label: "Avg HR", value: DayDetailFormat.fixed(s.avgHr), unit: "bpm", accent: Theme.Palette.rhr),
                    TrendsStat(id: "max", label: "Max HR", value: DayDetailFormat.fixed(s.maxHr), unit: "bpm", accent: Theme.Palette.rhr),
                ])
            } else {
                DayEmptyNote(text: "No strain recorded.")
            }
        }
    }
}

private struct DayWorkoutsCard: View {
    let workouts: [DayDetailPayload.Workout]

    var body: some View {
        DaySection(title: workouts.isEmpty ? "Workouts" : "Workouts · \(workouts.count)") {
            if workouts.isEmpty {
                DayEmptyNote(text: "No workouts.")
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(workouts.enumerated()), id: \.element.id) { index, w in
                        if index > 0 { Divider().overlay(Theme.Palette.borderSubtle) }
                        NavigationLink {
                            WorkoutDetailView(id: w.id)
                        } label: {
                            row(w)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func row(_ w: DayDetailPayload.Workout) -> some View {
        HStack(alignment: .center, spacing: Theme.Spacing.sm) {
            Image(systemName: TrendsFormat.sportSymbol(w.sport))
                .font(Theme.FontStyle.sans(17))
                .foregroundStyle(Theme.Palette.strain)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(w.sport)
                        .font(Theme.FontStyle.sans(15, weight: .medium))
                        .foregroundStyle(Theme.Palette.fg0)
                    if let start = w.startTime {
                        Text(start)
                            .font(Theme.FontStyle.mono(12))
                            .foregroundStyle(Theme.Palette.fg3)
                    }
                }
                Text(DayDetailFormat.workoutLine(w))
                    .font(Theme.FontStyle.mono(12))
                    .foregroundStyle(Theme.Palette.fg2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(Theme.FontStyle.sans(12, weight: .semibold))
                .foregroundStyle(Theme.Palette.fg3)
                .accessibilityHidden(true)
        }
        .padding(.vertical, Theme.Spacing.xs)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens workout")
    }
}

private struct DayJournalCard: View {
    let entries: [DayDetailPayload.JournalEntry]

    var body: some View {
        DaySection(title: "Journal") {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                ForEach(Array(entries.enumerated()), id: \.offset) { _, j in
                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                        if j.title != nil || j.mood != nil {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                if let title = j.title {
                                    Text(title)
                                        .font(Theme.FontStyle.sans(15, weight: .semibold))
                                        .foregroundStyle(Theme.Palette.fg0)
                                }
                                if let mood = j.mood {
                                    Text("mood: \(mood)")
                                        .font(Theme.FontStyle.mono(12))
                                        .foregroundStyle(Theme.Palette.fg2)
                                }
                            }
                        }
                        if let content = j.content {
                            Text(content)
                                .font(Theme.FontStyle.sans(15))
                                .foregroundStyle(Theme.Palette.fg1)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !j.tags.isEmpty {
                            Text(j.tags.joined(separator: " · "))
                                .font(Theme.FontStyle.mono(12))
                                .foregroundStyle(Theme.Palette.accent)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }
}

private struct DayEmptyCard: View {
    let day: DayDetailPayload
    let jump: (String) -> Void

    var body: some View {
        DaySection(title: "No data for this day") {
            DayEmptyNote(text: day.isToday
                ? "Today's data appears here once your Whoop syncs."
                : "Nothing was recorded or synced for this date.")
            if let prev = day.prevWithData {
                jumpButton("Nearest earlier: \(DayDetailFormat.short(prev))", systemImage: "arrow.left") { jump(prev) }
            }
            if let next = day.nextWithData {
                jumpButton("Nearest later: \(DayDetailFormat.short(next))", systemImage: "arrow.right") { jump(next) }
            }
        }
    }

    private func jumpButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(Theme.FontStyle.sans(15, weight: .medium))
                .foregroundStyle(Theme.Palette.fg0)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, Theme.Spacing.sm)
                .background(Rectangle().fill(Theme.Palette.bg3))
                .overlay(Rectangle().strokeBorder(Theme.Palette.borderStrong, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Entry point

/// Trends hub row that opens today's Day detail. Shown only after
/// `DayDetailService.probe()` returns a payload, so it stays hidden while the
/// server has `DAY_DETAIL` off (404).
struct DayDetailEntryCard: View {
    let today: DayDetailPayload

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Spacing.sm) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                TrendsCardLabel("Day detail", trailing: DayDetailFormat.title(today.date))
                Text(today.recap)
                    .font(Theme.FontStyle.sans(15))
                    .foregroundStyle(Theme.Palette.fg1)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Image(systemName: "chevron.right")
                .font(Theme.FontStyle.sans(12, weight: .semibold))
                .foregroundStyle(Theme.Palette.fg3)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(padding: Theme.Spacing.md)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
