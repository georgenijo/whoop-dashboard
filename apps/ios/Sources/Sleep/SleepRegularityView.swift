import SwiftUI

/// Sleep regularity: the web `/sleep/regularity` page on iPhone. Sleep
/// Regularity Index, rating, social jetlag, nights recorded, a tip, the
/// per-night in-bed chart, and bedtime / wake-time consistency, over a
/// 14- or 30-day window.
struct SleepRegularityView: View {
    @Environment(\.api) private var api
    @State private var window: DateRange
    @State private var phase: Phase = .loading
    @State private var loadGeneration = 0

    enum Phase {
        case loading
        case loaded(SleepRegularityPayload)
        case unavailable
        case failed(String)
    }

    init(initialWindow: Int = SleepRegularityFormat.defaultWindow) {
        _window = State(initialValue: initialWindow == 14 ? .d14 : .d30)
    }

    var body: some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) { windowBar }
            .navigationTitle("Sleep regularity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .task(id: window) { await load() }
            .refreshable { await load() }
    }

    private var windowBar: some View {
        FoldColumns {
            Text(caption)
                .font(Theme.FontStyle.sans(15))
                .foregroundStyle(Theme.Palette.fg2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        } trailing: {
            RangePicker(selection: $window, options: [.d14, .d30])
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.xs)
        .background(Theme.Palette.bg0.opacity(0.92))
        .measuresFold()
    }

    private var caption: String {
        if case .loaded(let payload) = phase, payload.windowDays == window.days {
            return SleepRegularityFormat.windowCaption(payload)
        }
        return "Last \(window.days) days · naps excluded"
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        // A window switch in flight: don't show the other window's numbers
        // under the newly selected picker value.
        case .loaded(let stale) where stale.windowDays != window.days:
            TrendsDetailLoading(titles: ["Sleep regularity", "Bedtime → wake, per night", "Bedtime consistency"])
        case .loading:
            TrendsDetailLoading(titles: ["Sleep regularity", "Bedtime → wake, per night", "Bedtime consistency"])
        case .failed(let message):
            TrendsDetailError(title: "Sleep regularity", message: message) { Task { await load() } }
        case .unavailable:
            VStack {
                Text("Sleep regularity isn’t available right now.")
                    .font(Theme.FontStyle.sans(15))
                    .foregroundStyle(Theme.Palette.fg1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard()
                    .inLeadingFoldColumn()
                Spacer()
            }
            .padding(Theme.Spacing.md)
            .measuresFold()
        case .loaded(let payload):
            ScrollView {
                if payload.status == .insufficient {
                    LedgerGroup {
                        LedgerHeader(title: "Not enough data yet")
                        Text(SleepRegularityFormat.insufficientMessage(payload))
                            .font(Theme.FontStyle.sans(15))
                            .foregroundStyle(Theme.Palette.fg1)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding([.horizontal, .bottom], Theme.Spacing.md)
                    }
                    .inLeadingFoldColumn()
                    .padding(Theme.Spacing.md)
                } else {
                    FoldColumns {
                        LedgerGroup { RegularitySummary(payload: payload) }
                        LedgerGroup { RegularityMethodNote() }
                    } trailing: {
                        LedgerGroup {
                            LedgerHeader(title: "Bedtime → wake, per night", subtitle: "steadier bars = higher regularity")
                            NightRangeChart(payload: payload)
                                .padding(.horizontal, Theme.Spacing.md)
                            RegularityLegend()
                                .padding(Theme.Spacing.md)
                        }
                        LedgerGroup {
                            if let bedtime = payload.bedtime {
                                TimingTable(title: "Bedtime consistency", stats: bedtime, accent: Theme.Palette.sleepDeep)
                            }
                            if let wake = payload.wake {
                                LedgerRule()
                                TimingTable(title: "Wake-time consistency", stats: wake, accent: Theme.Palette.recovery)
                            }
                        }
                    }
                    .padding(Theme.Spacing.md)
                }
            }
            .scrollContentBackground(.hidden)
            .measuresFold()
        }
    }

    @MainActor
    private func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        let days = window.days
        if case .failed = phase { phase = .loading }
        do {
            let payload = try await SleepRegularityService(api: api).load(window: days)
            guard generation == loadGeneration else { return }
            if let payload {
                phase = .loaded(payload)
            } else {
                phase = .unavailable
            }
        } catch {
            guard generation == loadGeneration, !APIError.isCancellation(error) else { return }
            // A same-window refresh failure keeps what is on screen.
            if case .loaded(let current) = phase, current.windowDays == days { return }
            phase = .failed(TrendsLoadError.describe(error))
        }
    }
}

extension SleepRegularityPayload.Rating.Tone {
    var color: Color {
        switch self {
        case .good: return Theme.Palette.success
        case .ok: return Theme.Palette.info
        case .warn: return Theme.Palette.warning
        case .bad: return Theme.Palette.danger
        }
    }
}

enum SleepRegularityPalette {
    static let weekday = Theme.Palette.sleepDeep
    static let weekend = Theme.Palette.strain
    static let median = Theme.Palette.fg3
}

/// SRI, rating, social jetlag, nights recorded, and the tip.
private struct RegularitySummary: View {
    let payload: SleepRegularityPayload

    var body: some View {
        let tone = payload.rating?.tone.color ?? Theme.Palette.fg0
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Sleep Regularity Index")
                    .font(Theme.FontStyle.sans(15, weight: .medium))
                    .foregroundStyle(Theme.Palette.fg0)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(SleepRegularityFormat.sri(payload.sri))
                        .font(Theme.FontStyle.display(56, weight: .medium))
                        .foregroundStyle(payload.sri == nil ? Theme.Palette.fg0 : tone)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if let rating = payload.rating {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rating.label)
                                .font(Theme.FontStyle.sans(17, weight: .medium))
                                .foregroundStyle(tone)
                            Text(SleepRegularityFormat.ratingCaption(rating.basis))
                                .font(Theme.FontStyle.sans(13))
                                .foregroundStyle(Theme.Palette.fg3)
                        }
                    }
                }
                Text(SleepRegularityFormat.sriCaption(payload))
                    .font(Theme.FontStyle.sans(13))
                    .foregroundStyle(Theme.Palette.fg2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            HStack(alignment: .top, spacing: Theme.Spacing.md) {
                fact(
                    "Social jetlag",
                    payload.socialJetlag.map { SleepRegularityFormat.minutes($0.minutes) } ?? "—",
                    note: SleepRegularityFormat.jetlagCaption(payload.socialJetlag)
                )
                fact(
                    "Nights recorded",
                    "\(payload.nights.count)/\(payload.windowDays)",
                    note: "Missing nights are skipped, not scored"
                )
            }

            if let tip = payload.tip {
                (Text("Tip: ").font(Theme.FontStyle.sans(15, weight: .semibold)).foregroundStyle(Theme.Palette.fg0)
                    + Text(tip).font(Theme.FontStyle.sans(15)).foregroundStyle(Theme.Palette.fg1))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Theme.Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fact(_ label: String, _ value: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(Theme.FontStyle.sans(13))
                .foregroundStyle(Theme.Palette.fg2)
            Text(value)
                .font(Theme.FontStyle.mono(22, weight: .medium))
                .foregroundStyle(Theme.Palette.fg0)
            Text(note)
                .font(Theme.FontStyle.sans(13))
                .foregroundStyle(Theme.Palette.fg3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// One bar per night from bedtime to wake, on a 6pm → 2pm clock axis, with
/// dashed median bedtime and wake lines.
private struct NightRangeChart: View {
    let payload: SleepRegularityPayload
    private let height: CGFloat = 220
    private let axisWidth: CGFloat = 40
    private let dateRowHeight: CGFloat = 18

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let plotW = max(geo.size.width - axisWidth, 1)
                let plotH = geo.size.height
                let slot = plotW / CGFloat(max(payload.windowDays, 1))
                let barW = max(3, min(14, slot * 0.6))
                ZStack(alignment: .topLeading) {
                    ForEach(SleepRegularityFormat.axisTicks, id: \.self) { tick in
                        let y = plotH * SleepRegularityFormat.yFraction(tick)
                        Rectangle()
                            .fill(Theme.Palette.borderSubtle)
                            .frame(width: plotW, height: 1)
                            .offset(x: axisWidth, y: y)
                        Text(SleepRegularityFormat.tickLabel(tick))
                            .font(Theme.FontStyle.mono(11))
                            .foregroundStyle(Theme.Palette.fg3)
                            .frame(width: axisWidth - 6, alignment: .trailing)
                            .offset(y: y - 8)
                    }
                    ForEach([payload.bedtime?.median, payload.wake?.median].compactMap { $0 }, id: \.self) { clock in
                        let y = plotH * SleepRegularityFormat.yFraction(SleepRegularityFormat.axisOffset(clock: clock))
                        Path { p in
                            p.move(to: CGPoint(x: axisWidth, y: y))
                            p.addLine(to: CGPoint(x: axisWidth + plotW, y: y))
                        }
                        .stroke(SleepRegularityPalette.median, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    }
                    ForEach(payload.nights) { night in
                        if let i = SleepRegularityFormat.dayIndex(start: payload.start, date: night.date) {
                            let bed = SleepRegularityFormat.bedOffset(night)
                            let y1 = plotH * SleepRegularityFormat.yFraction(bed)
                            let y2 = plotH * SleepRegularityFormat.yFraction(bed + night.hours)
                            RoundedRectangle(cornerRadius: min(4, barW / 2))
                                .fill(night.weekend ? SleepRegularityPalette.weekend : SleepRegularityPalette.weekday)
                                .opacity(0.85)
                                .frame(width: barW, height: max(1, y2 - y1))
                                .offset(x: axisWidth + slot * (CGFloat(i) + 0.5) - barW / 2, y: y1)
                        }
                    }
                }
            }
            .frame(height: height)
            dateAxis
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("In-bed window for each of \(payload.nights.count) nights over the last \(payload.windowDays) days")
        .accessibilityValue(payload.nights.map(SleepRegularityFormat.nightSummary).joined(separator: "; "))
    }

    private var dateAxis: some View {
        HStack(spacing: 0) {
            Spacer().frame(width: axisWidth)
            Text(SleepRegularityFormat.shortDate(payload.start))
            Spacer()
            Text("Today")
        }
        .font(Theme.FontStyle.mono(11))
        .foregroundStyle(Theme.Palette.fg3)
        .frame(height: dateRowHeight)
    }
}

private struct RegularityLegend: View {
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Spacing.md) { items }
            VStack(alignment: .leading, spacing: 6) { items }
        }
        .font(Theme.FontStyle.sans(13))
        .foregroundStyle(Theme.Palette.fg2)
    }

    @ViewBuilder
    private var items: some View {
        swatch(SleepRegularityPalette.weekday, "Weekday night")
        swatch(SleepRegularityPalette.weekend, "Weekend night (wake Sat/Sun)")
        HStack(spacing: 6) {
            Path { p in
                p.move(to: CGPoint(x: 0, y: 0.5))
                p.addLine(to: CGPoint(x: 14, y: 0.5))
            }
            .stroke(SleepRegularityPalette.median, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            .frame(width: 14, height: 1)
            Text("Median bedtime / wake")
        }
    }

    private func swatch(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(label)
        }
    }
}

/// Median, variability, earliest and latest for bedtime or wake time.
private struct TimingTable: View {
    let title: String
    let stats: SleepRegularityPayload.Timing
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(spacing: 8) {
                Circle().fill(accent).frame(width: 8, height: 8)
                Text(title)
                    .font(Theme.FontStyle.sans(15, weight: .medium))
                    .foregroundStyle(Theme.Palette.fg0)
                    .accessibilityAddTraits(.isHeader)
            }
            row("Median", SleepRegularityFormat.clock(stats.median))
            row("Variability (SD)", "± \(SleepRegularityFormat.minutes(stats.sdMin))")
            row("Earliest", "\(SleepRegularityFormat.clock(stats.earliest.hour)) · \(SleepRegularityFormat.shortDate(stats.earliest.date))")
            row("Latest", "\(SleepRegularityFormat.clock(stats.latest.hour)) · \(SleepRegularityFormat.shortDate(stats.latest.date))")
        }
        .padding(Theme.Spacing.md)
    }

    private func row(_ label: String, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(label).foregroundStyle(Theme.Palette.fg2).font(Theme.FontStyle.sans(15))
                Spacer(minLength: 8)
                Text(value).foregroundStyle(Theme.Palette.fg0).font(Theme.FontStyle.mono(15))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label).foregroundStyle(Theme.Palette.fg2).font(Theme.FontStyle.sans(15))
                Text(value).foregroundStyle(Theme.Palette.fg0).font(Theme.FontStyle.mono(15))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct RegularityMethodNote: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text("How this is calculated")
                .font(Theme.FontStyle.sans(15, weight: .medium))
                .foregroundStyle(Theme.Palette.fg0)
                .accessibilityAddTraits(.isHeader)
            Text("SRI (Phillips et al., 2017) = 200 × P(match) − 100, where P(match) is the share of 5-minute clock slots whose sleep/wake state is the same 24 hours later, compared only across back-to-back nights that both have data. 100 is a perfectly repeating schedule; 0 is chance. “Asleep” is Whoop’s in-bed window, so brief wakes count as sleep. Social jetlag is the gap between average mid-sleep on weekend nights (waking Sat/Sun) and weekday nights. All times are local clock time (a DST night is measured on the clock, so it reads an hour longer or shorter). Fewer than 7 nights shows “not enough data”.")
                .font(Theme.FontStyle.sans(13))
                .foregroundStyle(Theme.Palette.fg2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Row on the Sleep screen that opens Sleep regularity. Renders nothing
/// until the server confirms the feature is on; a 404 (flag off) or any
/// failed probe keeps it hidden, matching the web Sleep page's link.
struct SleepRegularityEntry: View {
    @Environment(\.api) private var api
    @State private var preview: SleepRegularityPayload?

    var body: some View {
        Group {
            if let preview {
                VStack(spacing: 0) {
                    LedgerRule()
                    NavigationLink {
                        SleepRegularityView(initialWindow: preview.windowDays)
                    } label: {
                        HStack(alignment: .center, spacing: Theme.Spacing.sm) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Sleep regularity")
                                    .font(Theme.FontStyle.sans(15, weight: .medium))
                                    .foregroundStyle(Theme.Palette.fg0)
                                Text("Regularity index, bed/wake consistency and social jetlag")
                                    .font(Theme.FontStyle.sans(13))
                                    .foregroundStyle(Theme.Palette.fg3)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            if let rating = preview.rating {
                                Text(rating.label)
                                    .font(Theme.FontStyle.mono(13, weight: .medium))
                                    .foregroundStyle(rating.tone.color)
                            }
                            Image(systemName: "chevron.right")
                                .font(Theme.FontStyle.sans(13, weight: .semibold))
                                .foregroundStyle(Theme.Palette.fg3)
                        }
                        .padding(Theme.Spacing.lg)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .task {
            preview = try? await SleepRegularityService(api: api).load(window: SleepRegularityFormat.defaultWindow)
        }
    }
}

#Preview { NavigationStack { SleepRegularityView() } }
