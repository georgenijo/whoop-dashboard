import SwiftUI

/// The Activity tab: the training log, and the pages it opens (a run, a
/// metric's history, the year). Loads the log a page of weeks at a time.
struct ActivityView: View {
    /// Settings is a page pushed onto this tab's stack while the root says so.
    var showsSettings: Binding<Bool> = .constant(false)
    var onSignOut: () -> Void = {}

    @Environment(\.api) private var api
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var store = ActivityStore()
    @State private var lens: ActivityLens = .all
    @State private var path: [ActivityRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle("")
                .navigationBarTitleDisplayMode(.inline)
                .background(Theme.Palette.canvas)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { path.append(.year) } label: {
                            Label("Year", systemImage: "calendar")
                                .labelStyle(.iconOnly)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityIdentifier("activity-year")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        SettingsToolbarButton { showsSettings.wrappedValue = true }
                    }
                }
                .navigationDestination(for: ActivityRoute.self) { route in
                    switch route {
                    case .run(let id): RunDetailView(id: id, store: store)
                    case .metric(let kind): MetricHistoryView(kind: kind)
                    case .year: YearView(store: store)
                    }
                }
                .settingsDestination(isPresented: showsSettings, tab: "activity", onSignOut: onSignOut)
                .refreshable { await store.reload(api: api) }
        }
        .task { await store.loadFirst(api: api) }
        .onReceive(NotificationCenter.default.publisher(for: .coachDataDidSync)) { _ in
            Task { await store.reload(api: api) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .coachSettingsDidChange)) { _ in
            Task { await store.refreshUnits(api: api) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            Task { await store.reload(api: api) }
        }
    }

    private var content: some View {
        GeometryReader { viewport in
            let fold = FoldGeometry.measure(viewport)
            let pane = PaneGeometry.resolve(fold: fold, isRegular: sizeClass == .regular)
            Group {
                switch store.phase {
                case .loading:
                    ActivityScreen(model: ActivityStore.placeholderModel, lens: .constant(.all), pane: pane,
                                   interactive: false)
                        .redacted(reason: .placeholder)
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Loading activity")
                        .accessibilityAddTraits(.updatesFrequently)
                case .loaded:
                    ActivityScreen(model: store.model(lens: lens), lens: $lens, pane: pane,
                                   onLastWeekAppear: { Task { await store.loadMore(api: api) } },
                                   hasMore: store.hasMore, modelFor: { store.model(lens: $0) })
                case .failed(let message):
                    failure(message, pane: pane)
                }
            }
            .environment(\.foldGeometry, fold)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .trackScreen("activity.log", tab: "activity")
    }

    private func failure(_ message: String, pane: PaneGeometry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Couldn't load activity")
                .typeRole(.rowLabel)
                .foregroundStyle(Theme.Palette.ink)
            Text(message)
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
            InkLink(title: "Retry") { Task { await store.reload(api: api) } }
        }
        .padding(.leading, pane.leadingEdge)
        .padding(.top, pane.titleTop + 48)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// What the Activity tab has loaded: the weeks so far, the records and the
/// user's distance unit.
@MainActor
@Observable
final class ActivityStore {
    enum Phase: Equatable {
        case loading
        case loaded
        case failed(String)
    }

    private(set) var phase: Phase = .loading
    private(set) var weeks: [ActivityPayload.Week] = []
    private(set) var runDistanceByWeek: [ActivityPayload.WeekDistance] = []
    private(set) var stepsByWeek: [ActivityPayload.WeekSteps] = []
    private(set) var records = ActivityPayload.Records()
    private(set) var year = ActivityPayload.Year(year: 0, sessions: 0, durationSec: 0, runDistanceM: 0, sports: [])
    private(set) var today = ""
    private(set) var nextBefore: String?
    private(set) var units = ActivityUnits(serverValue: nil)
    private var loadingMore = false

    var hasMore: Bool { nextBefore != nil }

    nonisolated init() {}

    func loadFirst(api: APIClient) async {
        guard case .loading = phase else { return }
        await reload(api: api)
    }

    func reload(api: APIClient) async {
        async let unit: Void = refreshUnits(api: api)
        do {
            let page = try await ActivityService(api: api).load()
            weeks = page.weeks
            runDistanceByWeek = page.runDistanceByWeek
            stepsByWeek = page.stepsByWeek
            records = page.records
            year = page.year
            today = page.today
            nextBefore = page.nextBefore
            phase = .loaded
        } catch {
            guard !Task.isCancelled, !APIError.isCancellation(error) else { return }
            // A refresh that fails keeps what is on screen.
            if case .loaded = phase { } else { phase = .failed(TrendsLoadError.describe(error)) }
        }
        await unit
    }

    func refreshUnits(api: APIClient) async {
        let saved = await ActivityService(api: api).distanceUnitSetting()
        units = ActivityUnits(serverValue: saved)
    }

    /// The next page back, when the last loaded week comes into view.
    func loadMore(api: APIClient) async {
        guard let before = nextBefore, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        guard let page = try? await ActivityService(api: api).load(before: before) else { return }
        let known = Set(weeks.map(\.start))
        weeks += page.weeks.filter { !known.contains($0.start) }
        nextBefore = page.nextBefore
    }

    /// Pages back through the year for the Year page's weekly ground.
    func weeksOfYear(api: APIClient) async -> [ActivityPayload.Week] {
        var all = weeks
        var before = nextBefore
        let first = CalendarDay(year: year.year, month: 1, day: 1).weekStart
        var guardCount = 0
        while let cursor = before, guardCount < 4,
              (all.last.flatMap { CalendarDay(key: $0.start) }.map { $0 > first } ?? false) {
            guardCount += 1
            guard let page = try? await ActivityService(api: api).load(weeks: 26, before: cursor) else { break }
            let known = Set(all.map(\.start))
            all += page.weeks.filter { !known.contains($0.start) }
            before = page.nextBefore
        }
        return all
    }

    func model(lens: ActivityLens) -> ActivityLogModel {
        ActivityLogBuilder.build(
            weeks: weeks, runDistanceByWeek: runDistanceByWeek, stepsByWeek: stepsByWeek, records: records, year: year, today: today,
            lens: lens, context: .init(units: units, locale: .current))
    }

    /// A made-up week for the redacted loading state: plausible shapes, no data.
    static let placeholderModel: ActivityLogModel = {
        let rows = (0..<4).map { i in
            ActivityLogModel.Row(id: "p\(i)", dayNumber: String(7 - i), weekday: "Mon", label: "Run, 0.00 mi",
                                 note: "0h 00m", strain: "strain 0.0", kind: .other, hard: false, openId: nil)
        }
        return ActivityLogModel(
            hero: .init(figure: "00.0", unit: "mi", lead: "Last week", badge: nil, quiet: "0 sessions · 0h 00m"),
            heroRows: rows, history: [], landform: nil, heroIsPastWeek: false)
    }()
}
