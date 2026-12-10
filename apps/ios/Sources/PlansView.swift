import SwiftUI

/// Loads Plans and hands plain values to `PlansScreen`.
struct PlansView: View {
    /// Settings is a page pushed onto this tab's stack while the root says so.
    /// Nil where Plans is itself a pushed page (from Coach): no account button.
    var showsSettings: Binding<Bool>?
    var onSignOut: () -> Void = {}
    @Environment(\.api) private var api
    @Environment(\.scenePhase) private var scenePhase
    @State private var phase: Phase = .loading
    @State private var lastFetched: Date?
    @State private var isLoading = false
    @State private var showsGuide = false
    @State private var hasAppeared = false

    private static let staleInterval: TimeInterval = 300

    enum Phase {
        case loading
        case loaded(PlansResult)
        case error(String)
    }

    var body: some View {
        NavigationStack {
            PaneReader { pane in
                content(pane)
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .background(Theme.Palette.canvas)
            .toolbar {
                if let showsSettings {
                    ToolbarItem(placement: .topBarTrailing) {
                        SettingsToolbarButton { showsSettings.wrappedValue = true }
                    }
                }
            }
            .settingsDestination(isPresented: showsSettings ?? .constant(false), tab: "plans", onSignOut: onSignOut)
            .trackScreen("plans", tab: "plans")
            .refreshable { await load(showSpinner: false) }
            .sheet(isPresented: $showsGuide) { RecoveryGuideSheet() }
        }
        .onAppear { hasAppeared = true }
        .task { await load(showSpinner: true) }
        .onReceive(NotificationCenter.default.publisher(for: .coachDataDidSync)) { _ in
            // A load that finishes before the screen has appeared can leave it blank, and
            // the load that starts on appearance covers it anyway.
            guard hasAppeared else { return }
            Task { await load(showSpinner: false) }
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard hasAppeared, newPhase == .active, !isLoading else { return }
            if let last = lastFetched, Date().timeIntervalSince(last) < Self.staleInterval { return }
            Task { await load(showSpinner: false) }
        }
    }

    @ViewBuilder
    private func content(_ pane: PaneGeometry) -> some View {
        switch phase {
        case .loading:
            // No skeleton: the canvas, until the plans arrive.
            Color.clear
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Loading plans")
        case .loaded(let result):
            screen(result, pane: pane, interactive: true)
        case .error(let message):
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text("Couldn’t load plans")
                    .typeRole(.rowLabel)
                    .foregroundStyle(Theme.Palette.ink)
                Text(message)
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                InkCapsule(title: "Retry") { Task { await load(showSpinner: true) } }
                    .padding(.top, Theme.Spacing.xs)
            }
            .frame(width: pane.leftWidth, alignment: .leading)
            .padding(.leading, pane.leadingEdge)
            .padding(.top, pane.titleTop + pane.titleBlockHeight)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func screen(_ result: PlansResult, pane: PaneGeometry, interactive: Bool) -> some View {
        PlansScreen(
            plans: result.plans, recovery: result.recovery, facts: result.facts, buildOn: result.buildOn,
            miles: DistanceUnitPreference.usesMiles(), now: Date(), pane: pane, interactive: interactive,
            onBuild: { CoachCompose.request(PlansPresentation.newPlanDraft) },
            onOpenGuide: { showsGuide = true })
    }

    @MainActor
    private func load(showSpinner: Bool) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        let hadData: Bool
        if case .loaded = phase { hadData = true } else { hadData = false }
        if showSpinner, !hadData { phase = .loading }

        do {
            let result = try await PlansService(api: api).load()
            withAnimation(.snappy) { phase = .loaded(result) }
            lastFetched = Date()
        } catch APIError.unauthorized {
            if !hadData { phase = .error("Your session expired. Sign in again.") }
        } catch APIError.network {
            if !hadData { phase = .error("Check your connection and try again.") }
        } catch APIError.serverError(let code) {
            if !hadData { phase = .error("The server had a problem (\(code)).") }
        } catch APIError.decode {
            if !hadData { phase = .error("The server sent something unexpected.") }
        } catch APIError.badResponse {
            if !hadData { phase = .error("The server sent something unexpected.") }
        } catch {
            if !hadData { phase = .error("Something went wrong.") }
        }
    }
}

/// How Coach reads recovery: the three bands and what each asks for. Nothing
/// is cut short: the title and each band's guidance wrap, and the page
/// scrolls above its one action when the detent or the type size is too
/// small to hold it.
struct RecoveryGuideSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Height of the page and of its action bar, once laid out.
    @State private var pageHeight: CGFloat = 0
    @State private var barHeight: CGFloat = 0

    private static let bands: [RecoveryBand] = [.high, .mid, .low]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("How Coach reads recovery")
                    .typeRole(.weekHeading)
                    .foregroundStyle(Theme.Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text("Yesterday’s strain and a short night move the guidance down a step.")
                    .typeRole(.heroCaption)
                    .foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.Spacing.xs)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Self.bands, id: \.range) { band in
                        MarginRow(figure: .value(band.range), label: band.ruleLabel, note: band.guidance,
                                  figureColumn: Self.figureColumn(dynamicTypeSize))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, Theme.Spacing.xl)
            }
            .padding(.horizontal, Theme.Spacing.xl)
            .padding(.top, Theme.Spacing.xxl)
            .padding(.bottom, Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pageHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            InkCapsule(title: "Done") { dismiss() }
                .padding(.horizontal, Theme.Spacing.xl)
                .padding(.top, Theme.Spacing.xs)
                .padding(.bottom, Theme.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Opaque, so a band that scrolls at a short detent passes
                // behind the action, not through it.
                .background(SheetSurface.color)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
        }
        .sheetSurface()
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
    }

    /// The sheet is as tall as what it says, so all three bands show without
    /// scrolling on any display that has the room (a half sheet hid the last
    /// band on iPhone Duo's outer display); taller than the display, it is a
    /// full sheet that scrolls.
    private var detents: Set<PresentationDetent> {
        pageHeight > 0 ? [.height(pageHeight + barHeight), .large] : [.medium, .large]
    }

    /// The figure column: as wide as the widest range at the current type
    /// size, plus the row's gutter and 8 pt, so "67–100%" never shrinks and
    /// the guidance keeps the rest of the measure.
    static func figureColumn(_ dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        let role = Theme.TypeRole.rowFigure
        let font = role.uiFont(pointSize: role.scaledSize(dynamicTypeSize))
        let widest = bands.map { ($0.range as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return (widest + MarginRow.figureGutter + Theme.Spacing.xs).rounded(.up)
    }
}

enum CoachCompose {
    static func request(_ draft: String) {
        NotificationCenter.default.post(name: .coachComposeRequested, object: draft)
    }
}
