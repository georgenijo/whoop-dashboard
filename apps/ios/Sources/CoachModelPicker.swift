import SwiftUI

/// The model button inside the chat's message box: the model's mark (its
/// name when the model has no known mark) and a chevron that says it opens
/// something. When the model's provider can't answer, the mark carries a
/// small badge on its corner; the sheet says what is wrong. Opens the model sheet.
struct CoachModelPicker: View {
    @Environment(\.api) private var api

    let disabled: Bool
    /// While a message is typed the chevron goes and a name with no mark
    /// shrinks to its first word ("Muse"), so the text keeps the width.
    let compact: Bool
    /// Height of the row the button sits in, so its center is the row's.
    let height: CGFloat
    /// How much larger than usual the mark is drawn: the composer's other
    /// controls grow with the text size, and this one keeps pace.
    let scale: CGFloat
    /// The app's one model store, shared with Settings and every chat.
    let store: CoachModelStore

    init(disabled: Bool, compact: Bool = false, height: CGFloat = 44, scale: CGFloat = 1,
         store: CoachModelStore? = nil, presenting: Binding<Bool>? = nil) {
        self.disabled = disabled
        self.compact = compact
        self.height = height
        self.scale = scale
        self.store = store ?? .shared
        self.presenting = presenting
    }

    private let presenting: Binding<Bool>?
    @State private var isPresented = false
    @State private var didStartLoad = false

    var body: some View {
        Button {
            (presenting ?? $isPresented).wrappedValue = true
        } label: {
            HStack(spacing: 5) {
                Group {
                    if !store.showsPlaceholder, let logo = ModelLogo(store.selection.selectedOption) {
                        logo.image(size: (20 * scale).rounded())
                    } else {
                        Text(store.showsPlaceholder ? "Model" : (compact ? shortName : store.selection.triggerLabel))
                            .font(.system(size: (13 * scale).rounded(), weight: .medium))
                            .lineLimit(1)
                    }
                }
                // The badge sits in a notch cut out of the mark, so whatever
                // surface the line is on shows between the two.
                .mask {
                    Rectangle()
                        .overlay(alignment: .topTrailing) {
                            if problem != nil {
                                Circle()
                                    .frame(width: Self.badgeSize + 2 * Self.badgeGap,
                                           height: Self.badgeSize + 2 * Self.badgeGap)
                                    .offset(x: Self.badgeOffset + Self.badgeGap, y: -Self.badgeOffset - Self.badgeGap)
                                    .blendMode(.destinationOut)
                            }
                        }
                        .compositingGroup()
                }
                .overlay(alignment: .topTrailing) {
                    if problem != nil {
                        Circle()
                            .fill(Theme.Palette.danger)
                            .frame(width: Self.badgeSize, height: Self.badgeSize)
                            .offset(x: Self.badgeOffset, y: -Self.badgeOffset)
                            .accessibilityHidden(true)
                    }
                }
                if CoachModelPickerStatus.showsChevron(disabled: disabled, compact: compact) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: (10 * scale).rounded(), weight: .semibold))
                        .foregroundStyle(Theme.Palette.ink3)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(Theme.Palette.ink2)
            .redacted(reason: store.showsPlaceholder ? .placeholder : [])
            .fixedSize()
            .padding(.horizontal, 8)
            .frame(minWidth: 44, minHeight: height)
            .contentShape(Rectangle())
        }
        // Not `.plain`: a disabled plain button is drawn at about half
        // strength, which put the line near 1.5:1 on black while a reply ran.
        .buttonStyle(ModelLineButtonStyle())
        .disabled(disabled || store.isSaving)
        .accessibilityIdentifier("coach-model-picker-trigger")
        .accessibilityLabel("Coach model")
        .accessibilityValue(store.showsPlaceholder ? "Loading" : label)
        .accessibilityHint("Opens model and reasoning choices")
        .modifier(CoachModelSheetPresentation(isPresented: presenting ?? $isPresented, store: store))
        .onReceive(NotificationCenter.default.publisher(for: .coachSettingsDidChange)) { _ in
            // A provider key changed: the catalogs must be fetched again.
            Task { await store.load(api: api, force: true) }
        }
        // A reply that just ended may have run out the plan, or shown that a
        // rejected key works again: check the providers once it settles.
        // Quiet (the line stays usable), and only a fetch that starts after
        // the reply ended counts.
        .onChange(of: disabled) { wasSending, isSending in
            if Self.turnEnded(wasSending: wasSending, isSending: isSending) {
                Task { await store.turnEnded(api: api) }
            }
        }
        .task {
            guard !didStartLoad else { return }
            // Every conversation makes a picker; they share one store and
            // one request, and catalogs fetched in the last minute are reused.
            await store.load(api: api, maxAge: 60)
            if !Task.isCancelled { didStartLoad = true }
        }
    }

    private static let badgeSize: CGFloat = 8
    /// How far the badge hangs past the mark's corner.
    private static let badgeOffset: CGFloat = 2.5
    /// Clear space between the badge and the mark.
    private static let badgeGap: CGFloat = 1.5

    /// The line was disabled for a reply and is enabled again.
    static func turnEnded(wasSending: Bool, isSending: Bool) -> Bool { wasSending && !isSending }

    private var shortName: String {
        String(store.selection.triggerLabel.split(separator: " ").first ?? "Model")
    }

    /// Read out in full: "Gemini 4 Neon, high reasoning", plus any problem.
    private var label: String {
        if store.showsPlaceholder { return "Loading model" }
        let line = CoachModelWording.line(store.selection)
        guard let problem else { return line }
        return "\(line), \(problem.title.lowercased())"
    }

    /// The chosen model's provider can't answer (out of usage, key rejected,
    /// no key): said on the line itself, so a send isn't the first sign.
    private var problem: CoachProviderHealth? {
        guard !store.showsPlaceholder, store.hasLoadedSettings else { return nil }
        let health = store.selection.health(store.selection.selectedOption.provider)
        switch health {
        case .outOfUsage, .keyRejected, .notConfigured, .reauthorizationRequired: return health
        default: return nil
        }
    }
}

/// What the model button shows beside the model's mark.
enum CoachModelPickerStatus {
    /// The chevron says the mark opens something. It goes while a reply runs
    /// (the button is disabled) or a draft needs the width. A provider
    /// problem is a badge on the mark and never takes the chevron's place.
    static func showsChevron(disabled: Bool, compact: Bool) -> Bool { !disabled && !compact }
}

/// The model button keeps its ink when disabled (it must stay readable while
/// a reply runs); only a press dims it.
private struct ModelLineButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Choosing Coach's model, from the chat's model line or Settings.
///
/// The providers are one segmented control over a flat list of the chosen
/// provider's models: no dividers, no surfaces, each with its maker's mark. A
/// provider that can't answer carries a mark on its segment and says why in a
/// caption under the control, with its fix as an ink text button right there.
/// Searching swaps the control for one list of every match. Reasoning is
/// always about the chosen model and always called "Reasoning": up to five
/// levels are a segmented control, more are one pop-up button, and one
/// caption names the model. "Check providers again" is the sheet's footer.
///
/// On a compact width the sheet is as tall as its tallest provider's list
/// and reasoning, so looking at another provider never resizes it; reasoning
/// follows straight under the listed models, and what a shorter list leaves
/// over is at the sheet's end. On iPhone Duo's open display, where a centred
/// sheet straddles the hinge, it is two pages: providers and models before
/// the crease, reasoning after.
struct CoachModelSheet: View {
    let store: CoachModelStore
    /// How full the conversation the sheet was opened from is; nil from
    /// Settings, or before a turn has reported it.
    var context: ChatThreadContext? = nil

    @Environment(\.api) private var api
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var search = ""
    @State private var showsOlder: Set<CoachModelProvider> = []
    /// The sheet's width and where the hinge crosses it.
    @State private var fold = SheetFold.Measure()
    /// What the sheet holds, measured, so it can be exactly that tall.
    @State private var fit = CoachModelSheetLayout.Fit()
    /// The height the sheet takes: decided from `sized` once per state of
    /// what it shows, never once per frame of its own movement
    /// (`FittedDetent`; build 328 resized itself until it was killed).
    @State private var decided = FittedDetent<CoachModelSheetLayout.FitKey>()
    /// Each provider's list, measured, the unlisted ones out of sight: the
    /// sheet is sized for the tallest.
    @State private var listHeights: [CoachModelProvider: CGFloat] = [:]
    /// The height under the bar.
    @State private var viewport: CGFloat = 0
    /// The provider page pushed over the models, if any.
    @State private var path: [CoachModelProvider] = []

    /// The one horizontal inset of everything in the sheet: the inline
    /// title's edge, which on the folded Duo is the 24 pt text edge.
    private static let inset = SheetSurface.margin
    /// The mark column every model label starts after.
    private static let logoSize: CGFloat = 20
    private static let logoGap: CGFloat = 12

    var body: some View {
        let columns = SheetFold.columns(fold)
        NavigationStack(path: $path) {
            Group {
                // A sheet that changes layout as the device opens or folds
                // forgets the other layout's measurements.
                if let columns {
                    pages(columns).onAppear { fit.foot = 0 }
                } else {
                    column.onAppear { fit.aside = 0 }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { fit.bar = $0 }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 }
            .sheetSurface()
            .modifier(SearchWhenLong(enabled: isSearchable, text: $search))
            .navigationTitle("Model")
            .navigationBarTitleDisplayMode(.inline)
            // Two pages draw the title on the leading one; the bar's own
            // would sit on the crease.
            .modifier(BarTitle(hidden: columns != nil))
            // A page pushed from here opens the way the last page measured
            // its bars (`PageBars`), and a bar keeps the title it opened
            // with. Measured inside this sheet, which is compact and has no
            // rail beside it, the last page said "bars along the top", and
            // the next one opened with a large title over the name drawn on
            // the leading page. The display's bars are on the rail: each time
            // the two pages come forward that is measured again, as the
            // regular width the display is.
            .background {
                if columns != nil, path.isEmpty {
                    Color.clear.measuresPageBars().environment(\.horizontalSizeClass, .regular)
                }
            }
            .navigationDestination(for: CoachModelProvider.self) { provider in
                Group {
                    if provider == .chatGPT {
                        ChatGPTConnectionSettings()
                    } else {
                        ProviderKeySettings(provider: provider)
                    }
                }
                .modifier(OnTrailingPage(title: provider.rawValue))
            }
            .toolbar {
                if columns == nil {
                    // Progress hangs off the title, so it comes and goes
                    // without moving the title or the controls.
                    ToolbarItem(placement: .principal) {
                        Text("Model")
                            .font(.headline)
                            .foregroundStyle(Theme.Palette.ink)
                            .overlay(alignment: .trailing) { statusMark.offset(x: 28) }
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
            .sheetDone(identifier: "coach-model-picker-close", enabled: !store.isSaving) { dismiss() }
        }
        // Measured on the stack, not its root page: a page pushed over the
        // root would leave it without a hinge to measure. Pushed pages read
        // it from here, so they know the hinge from their first frame.
        .onGeometryChange(for: SheetFold.Measure.self) { SheetFold.measure($0) } action: { fold = $0 }
        .environment(\.modelSheetFold, fold)
        // Opening the sheet, from the chat or from Settings, checks the
        // providers again quietly; an answer from the last 30 seconds (the
        // chat line's own refresh on tap) is reused, not asked twice.
        .task { await store.load(api: api, maxAge: 30) }
        // The control follows the chosen model when its provider changes.
        .onChange(of: selection.selectedOption.provider) { _, provider in lens.provider = provider }
        .onAppear { lens.sheetAppeared() }
        .onDisappear { lens.sheetDisappeared() }
        // Decided once the measurements have been still for a moment: a
        // height read mid-animation is noise, and a new measurement cancels
        // the pending decision.
        .task(id: CoachModelSheetLayout.FitInputs(height: sized.height, key: fitKey)) {
            do { try await Task.sleep(for: CoachModelSheetLayout.settleDelay) } catch { return }
            if let height = sized.height { _ = decided.propose(height, for: fitKey) }
        }
        .presentationDetents(CoachModelSheetLayout.detents(height: decided.height, searchable: isSearchable,
                                                           pushed: !path.isEmpty))
        .presentationDragIndicator(.visible)
        .tint(Theme.Palette.ink)
    }

    /// "Saving…", "Loading models…" or "Checking providers…"; nil when idle.
    static func status(isSaving: Bool, isLoading: Bool, hasLoaded: Bool) -> String? {
        if isSaving { return "Saving…" }
        if isLoading { return hasLoaded ? "Checking providers…" : "Loading models…" }
        return nil
    }

    /// A catalog this long gets a search field.
    static let searchThreshold = 12

    /// Every option whose label or id has `query`, across providers (Anthropic,
    /// Cursor, ChatGPT; catalog order within each). An empty query keeps all.
    static func searchResults(_ options: [CoachModelOption], query: String) -> [CoachModelOption] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = query.isEmpty ? options : options.filter {
            $0.label.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query)
        }
        return CoachModelProvider.allCases.flatMap { provider in matches.filter { $0.provider == provider } }
    }

    /// The provider whose models are listed: the one picked, else the chosen
    /// model's. ChatGPT is only a choice while it is on the control.
    static func lensProvider(chosen: CoachModelProvider?, selected: CoachModelProvider,
                             showsChatGPT: Bool) -> CoachModelProvider {
        guard let chosen, chosen != .chatGPT || showsChatGPT else { return selected }
        return chosen
    }

    /// The one line under the reasoning control: what the chosen level
    /// means, and the model it applies to, whichever provider is listed.
    static func reasoningCaption(model: String, note: String?) -> String {
        guard let note, !note.isEmpty else { return "Applies to \(model)." }
        return "\(note). Applies to \(model)."
    }

    private var selection: CoachModelSelection { store.selection }

    private var isSearchable: Bool { selection.options.count > Self.searchThreshold }

    /// What the sheet shows, as far as its height goes. Only a new key lets
    /// the height change freely.
    private var fitKey: CoachModelSheetLayout.FitKey {
        CoachModelSheetLayout.FitKey(
            lens: lensProvider, showsOlder: showsOlder, searching: isSearching, twoPages: SheetFold.columns(fold) != nil,
            placeholder: store.showsPlaceholder, loaded: store.hasLoadedSettings, loading: store.isLoading,
            hasError: store.errorMessage != nil, selected: selection.selectedOption.id, context: context != nil)
    }

    private var isSearching: Bool {
        !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Which provider the control shows. Kept outside the sheet's own state:
    /// a sheet presented from a view that is built again when iPhone Duo
    /// opens (anywhere without a `CoachModelSheetHost`) is presented again.
    private var lens: CoachModelSheetLens { .shared }

    private var providers: [CoachModelProvider] {
        CoachModelProvider.allCases.filter { $0 != .chatGPT || selection.showsChatGPTSection }
    }

    private var lensProvider: CoachModelProvider {
        Self.lensProvider(chosen: lens.provider, selected: selection.selectedOption.provider,
                          showsChatGPT: selection.showsChatGPTSection)
    }

    /// Offered while any provider isn't working, or while the sheet has
    /// nothing current to show. It is about every provider, so it does not
    /// come and go with the one listed.
    private var needsRecheck: Bool {
        Self.needsRecheck(stale: store.needsRefresh || !store.hasLoadedSettings,
                          working: providers.map { selection.health($0).isWorking })
    }

    static func needsRecheck(stale: Bool, working: [Bool]) -> Bool {
        stale || working.contains(false)
    }

    // MARK: Layout

    /// The measurements with the room the tallest provider's list needs over
    /// the listed one's.
    private var sized: CoachModelSheetLayout.Fit {
        var sized = fit
        sized.slack = CoachModelSheetLayout.slack(heights: listHeights, listed: lensProvider, searching: isSearching)
        return sized
    }

    /// One column. Reasoning follows the listed models, so a provider with
    /// few of them leaves no hole in the middle of the sheet. Only when the
    /// models have to scroll does it stay at the sheet's foot, unless it
    /// would leave them a strip (a short sheet, or large text): then it
    /// scrolls with them.
    private var column: some View {
        let pinsFoot = CoachModelSheetLayout.pinsFoot(
            fit: fit, viewport: viewport, accessibilitySize: dynamicTypeSize.isAccessibilitySize)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) { catalog }
                    .padding(.horizontal, Self.inset)
                    .padding(.top, SheetFold.top)
                    .padding(.bottom, 12)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fit.catalog = $0 }
                if !pinsFoot, !store.showsPlaceholder { foot }
            }
            .frame(maxWidth: SheetFold.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if pinsFoot, !store.showsPlaceholder {
                foot.background(SheetSurface.color)
            }
        }
    }

    /// Reasoning, the conversation's context, and the recheck, under the models.
    private var foot: some View {
        VStack(alignment: .leading, spacing: 0) {
            reasoning(for: selection.selectedOption)
            contextMeter
            recheck
        }
        .padding(.horizontal, Self.inset)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(maxWidth: SheetFold.readableWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fit.foot = $0 }
    }

    /// Two pages, one each side of the hinge. Each scrolls by itself if it
    /// has to, so nothing is ever laid across the crease.
    private func pages(_ columns: (leading: ClosedRange<CGFloat>, trailing: ClosedRange<CGFloat>)) -> some View {
        let leadingWidth = columns.leading.upperBound - columns.leading.lowerBound
        let trailingWidth = columns.trailing.upperBound - columns.trailing.lowerBound
        return HStack(alignment: .top, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center, spacing: 8) {
                        Text("Model")
                            .typeRole(.pageTitle)
                            .foregroundStyle(Theme.Palette.ink)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        statusMark
                    }
                    .padding(.bottom, 12)
                    catalog
                }
                .frame(width: leadingWidth, alignment: .leading)
                .padding(.leading, columns.leading.lowerBound)
                .padding(.top, SheetFold.top)
                .padding(.bottom, SheetFold.bottom)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fit.catalog = $0 }
            }
            .frame(width: columns.leading.upperBound, alignment: .leading)
            .readAsOnePage(first: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !store.showsPlaceholder {
                        reasoning(for: selection.selectedOption)
                        contextMeter
                        recheck
                    }
                }
                .frame(width: trailingWidth, alignment: .leading)
                // The first line's capitals start level with the title's.
                .padding(.top, SheetFold.top + SheetFold.capDrop(leading: .pageTitle, trailing: .sectionLabel, dynamicTypeSize))
                .padding(.bottom, SheetFold.bottom)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fit.aside = $0 }
            }
            .frame(width: trailingWidth, alignment: .leading)
            .padding(.leading, columns.trailing.lowerBound - columns.leading.upperBound)
            .readAsOnePage(first: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .scrollBounceBehavior(.basedOnSize)
    }

    /// The providers and the chosen one's models, or every match of a search.
    /// The other providers' lists are measured out of sight, so the sheet
    /// can be as tall as the tallest: choosing a provider swaps the list
    /// under a control that stays where it is, and the sheet keeps its height.
    @ViewBuilder
    private var catalog: some View {
        if let message = store.errorMessage { errorBanner(message) }
        if isSearching {
            searchList
        } else {
            let listed = lensProvider
            providerControl
            providerPage(listed)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeights[listed] = $0 }
                .background(alignment: .topLeading) {
                    ForEach(providers.filter { $0 != listed }, id: \.self) { provider in
                        providerPage(provider)
                            .fixedSize(horizontal: false, vertical: true)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeights[provider] = $0 }
                            .hidden()
                            .accessibilityHidden(true)
                    }
                }
        }
    }

    /// A small spinner while the sheet saves or checks, in a fixed frame:
    /// progress comes and goes without moving anything.
    private var statusMark: some View {
        ZStack {
            if let status = Self.status(isSaving: store.isSaving, isLoading: store.isLoading,
                                        hasLoaded: store.hasLoadedSettings) {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(status)
                    .accessibilityIdentifier("coach-model-status")
            }
        }
        .frame(width: 20, height: 44)
    }

    // MARK: Providers

    private var providerControl: some View {
        ChoiceControl(
            options: providers,
            selection: Binding(get: { lensProvider }, set: { lens.provider = $0 }),
            name: "Provider",
            title: { $0.rawValue },
            mark: { brokenMark($0) },
            identifier: { "coach-provider-\($0.rawValue.lowercased())" }
        )
        .padding(.vertical, 6)
        .accessibilityIdentifier("coach-provider")
    }

    /// What one provider lists: why it can't answer and its fix, if it
    /// can't, then its models.
    private func providerPage(_ provider: CoachModelProvider) -> some View {
        let health = selection.health(provider)
        let broken = store.hasLoadedSettings && !health.isWorking
        let fix = broken ? (provider == .chatGPT ? health.chatGPTActionLabel : health.keyActionLabel) : nil
        return VStack(alignment: .leading, spacing: 0) {
            if broken {
                Text(health.detail(provider))
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
                    .padding(.bottom, fix == nil ? 10 : 0)
                    .accessibilityIdentifier("coach-provider-status")
            }
            if let fix {
                NavigationLink(value: provider) {
                    HStack(spacing: 4) {
                        Text(fix).typeRole(.rowLabel)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(Theme.Palette.ink)
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(MarginRowButtonStyle())
                .accessibilityIdentifier("coach-provider-fix-\(provider.rawValue.lowercased())")
            }
            providerList(provider)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A broken provider's mark beside its name, on the control and in a
    /// search result.
    private func brokenMark(_ provider: CoachModelProvider) -> LensMark? {
        guard store.hasLoadedSettings else { return nil }
        let health = selection.health(provider)
        guard !health.isWorking else { return nil }
        return LensMark(symbol: health.symbol, color: ProviderHealthLabel.color(health),
                        accessibilityText: health.title)
    }

    // MARK: Models

    private func providerList(_ provider: CoachModelProvider) -> some View {
        let health = selection.health(provider)
        let all = selection.options.filter { $0.provider == provider }
        let split = showsOlder.contains(provider)
            ? (latest: all, older: [])
            : ModelFamilies.split(all, selected: selection.modelPref)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(split.latest) { modelRow($0) }
            if !split.older.isEmpty {
                Button {
                    showsOlder.insert(provider)
                } label: {
                    HStack(spacing: 6) {
                        Text("\(split.older.count) older").typeRole(.link)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(Theme.Palette.ink2)
                    .padding(.leading, Self.logoSize + Self.logoGap)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(MarginRowButtonStyle())
                .accessibilityLabel("Show \(split.older.count) older \(provider.rawValue) models")
                .accessibilityIdentifier("coach-models-older-\(provider.rawValue.lowercased())")
            }
            if all.isEmpty, store.hasLoadedSettings, health.isWorking {
                Text("No models listed.")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .frame(minHeight: 44, alignment: .leading)
            }
        }
    }

    // MARK: Search

    private var searchList: some View {
        let results = Self.searchResults(selection.options, query: search)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(results) { modelRow($0, showsProvider: true) }
            if results.isEmpty {
                Text("No models match “\(search)”.")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .frame(minHeight: 44, alignment: .leading)
            }
        }
    }

    /// One model: its mark, its name, a check when chosen. A search result also
    /// names its provider.
    private func modelRow(_ option: CoachModelOption, showsProvider: Bool = false) -> some View {
        let selected = selection.modelPref == option.id
        let selectable = store.canSelectModel(option)
        return Button {
            Task { await store.selectModel(option, api: api) }
        } label: {
            HStack(spacing: Self.logoGap) {
                Group {
                    if let logo = ModelLogo(option) { logo.image(size: Self.logoSize) } else { Color.clear }
                }
                .frame(width: Self.logoSize, height: Self.logoSize)
                Text(option.label)
                    .typeRole(selected ? .rowLabel : .value)
                    .foregroundStyle(selectable ? Theme.Palette.ink : Theme.Palette.ink2)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if showsProvider { providerWord(option.provider) }
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.Palette.ink)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(MarginRowButtonStyle())
        .disabled(!selectable)
        .accessibilityIdentifier("coach-model-\(option.id)")
        .accessibilityLabel(option.label)
        .accessibilityValue(selected ? "Selected" : "Not selected")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(selected ? "" : "Uses this model for your next Coach reply")
        .contextMenu {
            Text(option.id)
            ShareLink(item: option.id) { Label("Share model identifier", systemImage: "square.and.arrow.up") }
        }
    }

    private func providerWord(_ provider: CoachModelProvider) -> some View {
        HStack(spacing: 5) {
            Text(provider.rawValue)
                .font(.system(size: 15))
                .foregroundStyle(Theme.Palette.ink2)
            if let mark = brokenMark(provider) {
                Image(systemName: mark.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(mark.color)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
    }

    // MARK: Reasoning

    /// About the chosen model, whichever provider is listed: the label never
    /// changes, and the caption names the model.
    @ViewBuilder
    private func reasoning(for option: CoachModelOption) -> some View {
        let efforts = selection.supportedEfforts
        VStack(alignment: .leading, spacing: 0) {
            Text("Reasoning")
                .typeRole(.sectionLabel)
                .foregroundStyle(Theme.Palette.ink2)
                .accessibilityAddTraits(.isHeader)
                .frame(minHeight: 22)
            if option.provider == .anthropic, !efforts.isEmpty {
                let current = selection.effectiveEffort
                reasoningLevels(
                    stops: efforts.map { ReasoningStop(id: $0.rawValue, label: $0.label) },
                    selected: current.rawValue
                ) { id in
                    guard let effort = efforts.first(where: { $0.rawValue == id }) else { return }
                    Task { await store.selectEffort(effort, api: api) }
                }
                reasoningCaption(model: option.label, note: current.detail)
            } else if let model = selection.cursorModel(for: option),
                      let parameter = model.reasoningParameter, parameter.values.count > 1 {
                let chosen = selection.cursorParameters(for: model).first { $0.id == parameter.id }?.value
                if let boolean = parameter.booleanValues {
                    Toggle(isOn: Binding(
                        get: { chosen == boolean.on.value },
                        set: { on in
                            Task {
                                await store.selectCursorValue(on ? boolean.on.value : boolean.off.value,
                                                              model: model, parameter: parameter, api: api)
                            }
                        })
                    ) {
                        Text("Reason before answering")
                            .typeRole(.value)
                            .foregroundStyle(Theme.Palette.ink)
                    }
                    .tint(Theme.Palette.run)
                    .disabled(!store.canChoose)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("coach-cursor-reasoning-\(model.id)")
                } else {
                    reasoningLevels(
                        stops: parameter.values.map {
                            ReasoningStop(id: $0.value, label: parameter.displayLabel(for: $0.value))
                        },
                        selected: chosen
                    ) { value in
                        Task {
                            await store.selectCursorValue(value, model: model, parameter: parameter, api: api)
                        }
                    }
                }
                reasoningCaption(model: option.label,
                                 note: chosen.map(CursorReasoningWording.detail) ?? "Model default")
            } else {
                Text("\(option.label) has no reasoning setting.")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The levels as one tappable choice. Nothing is chosen while the model
    /// runs on its own default.
    private func reasoningLevels(stops: [ReasoningStop], selected: String?,
                                 commit: @escaping (String) -> Void) -> some View {
        ChoiceControl(
            options: stops.map(\.id),
            selection: Binding(get: { selected ?? "" }, set: { if $0 != selected { commit($0) } }),
            name: "Reasoning",
            placeholder: "Model default",
            title: { id in stops.first { $0.id == id }?.label ?? id },
            identifier: { "coach-reasoning-\($0.lowercased())" }
        )
        .disabled(!store.canChoose)
        .opacity(store.canChoose ? 1 : 0.5)
        .padding(.vertical, 6)
        .accessibilityIdentifier("coach-reasoning")
    }

    private func reasoningCaption(model: String, note: String?) -> some View {
        Text(Self.reasoningCaption(model: model, note: note))
            .typeRole(.rowNote)
            .foregroundStyle(Theme.Palette.ink2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("coach-reasoning-caption")
    }

    /// How full the conversation's context is under the chosen model, the
    /// figure the web shows beside its model picker: a bar and one line,
    /// which names the model because the window is the model's. A
    /// conversation filling up says so in ink, and its bar takes the warning
    /// color (red when nearly full).
    @ViewBuilder
    private var contextMeter: some View {
        if let context {
            let reading = CoachContextWindow.reading(context, window: selection.contextWindow,
                                                     model: selection.selectedOption.label)
            VStack(alignment: .leading, spacing: 0) {
                Text("Context")
                    .typeRole(.sectionLabel)
                    .foregroundStyle(Theme.Palette.ink2)
                    .frame(minHeight: 22)
                ContextMeterBar(fraction: reading.fraction, level: reading.level)
                    .padding(.top, 6)
                    .padding(.bottom, 8)
                Text(reading.caption)
                    .typeRole(.rowNote)
                    .foregroundStyle(reading.level == .ok ? Theme.Palette.ink2 : Theme.Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, 16)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Context window")
            .accessibilityValue(reading.spoken)
            .accessibilityIdentifier("coach-context-meter")
        }
    }

    // MARK: Actions

    /// Asking the providers again: the sheet's one action of its own, apart
    /// from the models and never set like one.
    @ViewBuilder
    private var recheck: some View {
        if needsRecheck {
            InkTextButton("Check providers again") { Task { await store.load(api: api, force: true) } }
                .disabled(store.isLoading || store.isSaving)
                .padding(.top, 8)
                .accessibilityIdentifier("coach-model-recheck")
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.Palette.danger)
                .accessibilityHidden(true)
            Text(message)
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if !store.hasLoadedSettings {
                Button("Retry") { Task { await store.load(api: api, force: true) } }
                    .typeRole(.link)
                    .disabled(store.isLoading)
            }
        }
        .padding(.vertical, 8)
    }
}

/// Presents the model sheet from a view that outlives the model button.
///
/// The button sits in the composer, which is laid out again when iPhone Duo
/// opens or folds. A sheet attached to the button went with it and was
/// presented again from its first page: a provider's key page pushed in the
/// sheet, and a key typed there, were lost on the way. Coach's shell keeps
/// one container across both displays and presents the sheet from there; the
/// button only asks for it.
@MainActor
@Observable
final class CoachModelSheetHost {
    var isPresented = false
    private(set) var store: CoachModelStore = .shared
    /// The conversation whose button asked for the sheet: how full its
    /// context is. Kept current while the sheet is up.
    var context: ChatThreadContext?

    nonisolated init() {}

    func present(_ store: CoachModelStore, context: ChatThreadContext? = nil) {
        self.store = store
        self.context = context
        isPresented = true
    }
}

private struct CoachThreadContextKey: EnvironmentKey {
    static let defaultValue: ChatThreadContext? = nil
}

extension EnvironmentValues {
    /// How full the open conversation's context is, for the model sheet its
    /// model button opens. Nil outside a conversation (Settings).
    var coachThreadContext: ChatThreadContext? {
        get { self[CoachThreadContextKey.self] }
        set { self[CoachThreadContextKey.self] = newValue }
    }
}

private struct CoachModelSheetHostKey: EnvironmentKey {
    static let defaultValue: CoachModelSheetHost? = nil
}

extension EnvironmentValues {
    /// The view above that presents the model sheet, if one does.
    var coachModelSheetHost: CoachModelSheetHost? {
        get { self[CoachModelSheetHostKey.self] }
        set { self[CoachModelSheetHostKey.self] = newValue }
    }
}

extension View {
    /// Presents the model sheet for every model button inside this view.
    func hostsCoachModelSheet(_ host: CoachModelSheetHost) -> some View {
        environment(\.coachModelSheetHost, host)
            .sheet(isPresented: Bindable(host).isPresented) {
                CoachModelSheet(store: host.store, context: host.context)
            }
    }
}

/// The model button's sheet: handed to the host above when there is one,
/// presented from the button itself otherwise (Settings, previews).
struct CoachModelSheetPresentation: ViewModifier {
    @Binding var isPresented: Bool
    let store: CoachModelStore
    @Environment(\.coachModelSheetHost) private var host
    @Environment(\.coachThreadContext) private var context

    func body(content: Content) -> some View {
        if let host {
            content
                // A button built again while its sheet is up finds the host
                // already presenting; one whose flag was set before it
                // appeared asks now.
                .onAppear { if isPresented, !host.isPresented { host.present(store, context: context) } }
                .onChange(of: isPresented) { _, shows in
                    if shows { host.present(store, context: context) } else { host.isPresented = false }
                }
                .onChange(of: host.isPresented) { _, shows in
                    if !shows { isPresented = false }
                }
                // A turn that ends with the sheet up brings a new figure.
                .onChange(of: context) { _, figure in
                    if isPresented, host.isPresented { host.context = figure }
                }
        } else {
            content.sheet(isPresented: $isPresented) { CoachModelSheet(store: store, context: context) }
        }
    }
}

/// The context meter's bar: a hairline track filled as far as the
/// conversation has used, quiet ink until it fills up.
private struct ContextMeterBar: View {
    let fraction: Double
    let level: CoachContextWindow.Level

    var body: some View {
        Capsule()
            .fill(Theme.Palette.separator)
            .frame(height: 4)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(color)
                        .frame(width: max(4, proxy.size.width * fraction))
                }
            }
            .accessibilityHidden(true)
    }

    private var color: Color {
        switch level {
        case .ok: Theme.Palette.ink2
        case .warn: Theme.Palette.warning
        case .danger: Theme.Palette.danger
        }
    }
}

/// One level of a model's reasoning: what it is saved as and its name.
private struct ReasoningStop {
    let id: String
    let label: String
}

/// The provider the model sheet's control shows. Held outside the sheet: one
/// presented from a view that is built again when iPhone Duo opens is
/// presented again, and must not jump back to another provider. A sheet the
/// person closed starts from the chosen model's provider next time.
@MainActor
@Observable
final class CoachModelSheetLens {
    static let shared = CoachModelSheetLens()

    /// The provider last picked on the control; nil follows the chosen model's.
    var provider: CoachModelProvider?
    private var dismissal: Task<Void, Never>?

    /// How long a sheet may be gone before its provider is forgotten: longer
    /// than a re-presentation, shorter than closing a sheet and opening it.
    static let grace: Duration = .milliseconds(400)

    func sheetAppeared() {
        dismissal?.cancel()
        dismissal = nil
    }

    func sheetDisappeared() {
        dismissal?.cancel()
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: Self.grace)
            guard !Task.isCancelled else { return }
            self?.provider = nil
        }
    }
}

/// How tall the model sheet is on a compact width.
enum CoachModelSheetLayout {
    /// The measured parts of the sheet.
    struct Fit: Equatable {
        /// The navigation bar, grabber included.
        var bar: CGFloat = 0
        /// The providers and the tallest provider's models.
        var catalog: CGFloat = 0
        /// Reasoning and the recheck, under them in one column.
        var foot: CGFloat = 0
        /// Reasoning and the recheck as the second of two pages.
        var aside: CGFloat = 0
        /// How much taller the tallest provider's list is than the listed
        /// one's: room the sheet keeps, under everything, so it is the same
        /// height whichever provider is listed.
        var slack: CGFloat = 0

        /// All of it; nil until it has been measured. Two pages are as
        /// tall as the taller one.
        var height: CGFloat? {
            guard bar > 0, catalog > 0 else { return nil }
            return (bar + max(catalog + slack + foot, aside)).rounded(.up)
        }
    }

    /// The room the tallest provider's list needs over the listed one's. A
    /// search lists matches, not a provider, and keeps none.
    static func slack(heights: [CoachModelProvider: CGFloat], listed: CoachModelProvider, searching: Bool) -> CGFloat {
        guard !searching, let listedHeight = heights[listed], let tallest = heights.values.max() else { return 0 }
        return max(0, tallest - listedHeight)
    }

    /// The sheet's height before it has been measured: about what a provider
    /// with three models and a reasoning choice comes to.
    static let estimate: CGFloat = 420

    /// The sheet is as tall as its tallest provider's list and reasoning;
    /// the system caps it at the screen, and the list scrolls from there. A catalog long enough to search takes the
    /// whole height: its list is the point. So does a provider's page
    /// pushed over the models, which is a page of its own.
    static func detents(fit: Fit, searchable: Bool, pushed: Bool = false) -> Set<PresentationDetent> {
        detents(height: fit.height, searchable: searchable, pushed: pushed)
    }

    /// The same, from a decided height (`FittedDetent`) rather than the
    /// latest measurement.
    static func detents(height: CGFloat?, searchable: Bool, pushed: Bool = false) -> Set<PresentationDetent> {
        searchable || pushed ? [.large] : [.height(height ?? estimate)]
    }

    /// What the sheet shows, as far as its height goes.
    struct FitKey: Hashable {
        var lens: CoachModelProvider
        var showsOlder: Set<CoachModelProvider>
        var searching: Bool
        var twoPages: Bool
        var placeholder: Bool
        var loaded: Bool
        var loading: Bool
        var hasError: Bool
        var selected: String
        /// The conversation's context figure is shown (it can arrive while the sheet is up).
        var context: Bool = false
    }

    struct FitInputs: Equatable {
        var height: CGFloat?
        var key: FitKey
    }

    /// Measurements unchanged this long have settled.
    static let settleDelay: Duration = .milliseconds(120)

    /// Whether reasoning is held at the sheet's foot while the models
    /// scroll. When the listed models and reasoning all fit, reasoning simply
    /// follows the models, so a short list leaves no hole above it. When they
    /// don't, it is held at the foot if it takes no more than a third of the
    /// sheet; a taller foot would leave the models a strip, so it scrolls
    /// with them. At accessibility text sizes it always scrolls.
    static func pinsFoot(fit: Fit, viewport: CGFloat, accessibilitySize: Bool) -> Bool {
        guard !accessibilitySize, viewport > 0, fit.foot > 0 else { return false }
        guard fit.catalog + fit.foot > viewport + 1 else { return false }
        return fit.foot <= viewport / 3
    }
}

/// When a few fixed choices are segments and when they are a pop-up.
enum ChoiceControlRules {
    /// More choices than this are a pop-up button on any width: a longer
    /// row of segments is hard to scan and to hit.
    static let maxSegments = 5
    /// A name's inset from its segment's edges. The segments share out
    /// whatever room is left, so in a wide column the names sit further in.
    static let labelInset: CGFloat = 8
    /// The inset tried next, before equal segments are given up.
    static let tightInset: CGFloat = 4
    /// The last try for equal segments: the name nearly at its segment's
    /// edge (the thumb's corner still clears it) and its mark close beside it.
    static let snugInset: CGFloat = 2
    /// Between a name and its mark, and in the snug fit.
    static let markGap: CGFloat = 4
    static let snugMarkGap: CGFloat = 2

    /// The fits tried in order for equal segments, roomiest first.
    static let equalFits: [(inset: CGFloat, markGap: CGFloat)] = [
        (labelInset, markGap), (tightInset, markGap), (snugInset, snugMarkGap),
    ]

    static func allowsSegments(count: Int) -> Bool { count <= maxSegments }
}

/// A few fixed choices. Up to five whose names fit on one line are the app's
/// segmented control, as wide as its column, in equal segments; a column
/// that is tight for them sets the names closer to their segments' edges
/// (in two steps) first, and only then lets each segment be as wide as its
/// own name.
/// Otherwise (more choices, or large text) it is one pop-up button on the
/// same track.
struct ChoiceControl<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    /// What the choice is, for VoiceOver.
    let name: String
    /// Shown on the pop-up while the selection is none of the options.
    var placeholder = ""
    let title: (Option) -> String
    var mark: (Option) -> LensMark? = { _ in nil }
    var identifier: (Option) -> String? = { _ in nil }

    var body: some View {
        if ChoiceControlRules.allowsSegments(count: options.count) {
            ViewThatFits(in: .horizontal) {
                ForEach(ChoiceControlRules.equalFits.indices, id: \.self) { index in
                    let fit = ChoiceControlRules.equalFits[index]
                    segments(equal: true, inset: fit.inset, markGap: fit.markGap)
                }
                segments(equal: false, inset: ChoiceControlRules.labelInset, markGap: ChoiceControlRules.markGap)
                popUp
            }
        } else {
            popUp
        }
    }

    private func segments(equal: Bool, inset: CGFloat, markGap: CGFloat) -> some View {
        ChoiceSegments(options: options, selection: $selection, equal: equal, inset: inset, markGap: markGap,
                       title: title, mark: mark, identifier: identifier)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(name)
    }

    private var popUp: some View {
        ChoicePopUp(options: options, selection: $selection, name: name, placeholder: placeholder,
                    title: title, mark: mark, identifier: identifier)
    }
}

/// The app's segmented control (the look of `SettingsSegmented`) filling its
/// column: equal segments where they fit, otherwise each as wide as its own
/// name. A segment can carry a small mark after its name.
private struct ChoiceSegments<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let equal: Bool
    /// Each name's inset from its segment's edges.
    let inset: CGFloat
    /// Between a name and its mark.
    let markGap: CGFloat
    let title: (Option) -> String
    let mark: (Option) -> LensMark?
    let identifier: (Option) -> String?

    @Namespace private var thumb
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private typealias Metrics = SettingsSegmentedMetrics

    var body: some View {
        SegmentRow(equal: equal) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                let mark = mark(option)
                Button { selection = option } label: {
                    // The semibold name reserves the width, so choosing a
                    // segment never changes the control's size.
                    label(option, mark: mark, weight: .semibold)
                        .hidden()
                        .overlay {
                            label(option, mark: mark, weight: selected ? .semibold : .regular)
                                .foregroundStyle(selected ? Theme.Palette.ink : Theme.Palette.ink2)
                        }
                        .padding(.horizontal, inset)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: Metrics.trackHeight)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(colorScheme == .dark ? Theme.Palette.ink.opacity(0.18) : Theme.Palette.canvas)
                                    .shadow(color: .black.opacity(colorScheme == .dark ? 0 : 0.08), radius: 2, y: 1)
                                    .padding(.vertical, Metrics.thumbInset)
                                    .matchedGeometryEffect(id: "thumb", in: thumb)
                            }
                        }
                        .padding(.vertical, Metrics.hitOutset)
                        .contentShape(Rectangle())
                        .padding(.vertical, -Metrics.hitOutset)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(ChoiceSegments.spoken(title(option), mark: mark))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier(identifier(option) ?? "")
            }
        }
        .padding(.horizontal, Metrics.thumbInset)
        .background(Theme.Palette.ink.opacity(colorScheme == .dark ? 0.08 : 0.06),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: selection)
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func label(_ option: Option, mark: LensMark?, weight: Theme.FontStyle.Weight) -> some View {
        HStack(spacing: markGap) {
            Text(title(option))
                .font(Theme.FontStyle.sans(13, weight: weight))
                .lineLimit(1)
            if let mark {
                Image(systemName: mark.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(mark.color)
            }
        }
        .fixedSize()
    }

    /// "Anthropic, Key rejected": a marked choice says what its mark means.
    static func spoken(_ title: String, mark: LensMark?) -> String {
        guard let mark else { return title }
        return "\(title), \(mark.accessibilityText)"
    }
}

/// One row of segments across the whole width offered. `equal` makes each as
/// wide as the widest; otherwise each keeps its own width. Room left over is
/// shared out evenly.
struct SegmentRow: Layout {
    let equal: Bool

    /// Each segment's width for the names' `ideal` widths in `offered`.
    static func widths(ideal: [CGFloat], equal: Bool, offered: CGFloat?) -> [CGFloat] {
        guard !ideal.isEmpty else { return [] }
        let natural = equal ? Array(repeating: ideal.max() ?? 0, count: ideal.count) : ideal
        let total = natural.reduce(0, +)
        guard let offered, offered.isFinite, offered > total else { return natural }
        let extra = (offered - total) / CGFloat(natural.count)
        return natural.map { $0 + extra }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        let widths = Self.widths(ideal: ideal.map(\.width), equal: equal, offered: proposal.width)
        return CGSize(width: widths.reduce(0, +), height: ideal.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }
        let widths = Self.widths(ideal: ideal, equal: equal, offered: bounds.width)
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths) {
            subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                          proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width
        }
    }
}

/// The choices as one pop-up button on the segmented control's track: the
/// chosen one's name and the system's up-down chevrons.
private struct ChoicePopUp<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let name: String
    let placeholder: String
    let title: (Option) -> String
    let mark: (Option) -> LensMark?
    let identifier: (Option) -> String?

    @Environment(\.colorScheme) private var colorScheme

    private typealias Metrics = SettingsSegmentedMetrics

    var body: some View {
        let current = options.contains(selection) ? title(selection) : placeholder
        Menu {
            Picker(name, selection: $selection) {
                ForEach(options, id: \.self) { option in
                    Text(ChoiceSegments<Option>.spoken(title(option), mark: mark(option)))
                        .tag(option)
                        .accessibilityIdentifier(identifier(option) ?? "")
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 6) {
                Text(current)
                    .font(Theme.FontStyle.sans(13, weight: .semibold))
                    .foregroundStyle(Theme.Palette.ink)
                    .multilineTextAlignment(.leading)
                if options.contains(selection), let mark = mark(selection) {
                    Image(systemName: mark.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(mark.color)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.Palette.ink2)
            }
            .padding(.horizontal, Metrics.labelInset + Metrics.thumbInset)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: Metrics.trackHeight, alignment: .leading)
            .background(Theme.Palette.ink.opacity(colorScheme == .dark ? 0.08 : 0.06),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.vertical, Metrics.hitOutset)
            .contentShape(Rectangle())
            .padding(.vertical, -Metrics.hitOutset)
        }
        .sensoryFeedback(.selection, trigger: selection)
        .accessibilityLabel(name)
        .accessibilityValue(current)
    }
}

/// Hides the bar's own title where the page draws it.
private struct BarTitle: ViewModifier {
    let hidden: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.toolbar(removing: hidden ? .title : nil)
        } else {
            content
        }
    }
}

/// A page pushed inside a sheet that a hinge crosses keeps to the page after
/// the hinge, so none of its lines runs across the crease. That goes for its
/// name too: the bar would centre it on the crease, so it is drawn on the
/// page before the hinge, where the sheet's own title is. The hinge is the
/// one the sheet's stack measures, handed down through the environment, so
/// the page knows it from its first frame and follows it as the device opens
/// or folds. The page stands on the sheet's surface by its own means
/// (`SettingsPane`); the empty page beside it is given the same.
///
/// It is one column on one page, not two around the hinge: `SettingsPane`
/// places its pages for a pane that rests on the window's leading edge
/// (`FoldGeometry.hinge(in:)`), which a centred sheet does not.
private struct OnTrailingPage: ViewModifier {
    let title: String
    @Environment(\.modelSheetFold) private var fold

    func body(content: Content) -> some View {
        let columns = SheetFold.columns(fold)
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .padding(.leading, columns.map { $0.trailing.lowerBound - SheetFold.hingeGap } ?? 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SheetSurface.color.ignoresSafeArea())
        .overlay(alignment: .topLeading) {
            if let columns {
                Text(title)
                    .typeRole(.pageTitle)
                    .foregroundStyle(Theme.Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilitySortPriority(1)
                    .frame(width: columns.leading.upperBound - columns.leading.lowerBound, alignment: .leading)
                    .padding(.leading, columns.leading.lowerBound)
                    .padding(.top, SheetFold.top)
            }
        }
        .modifier(BarTitle(hidden: columns != nil))
    }
}

private struct ModelSheetFoldKey: EnvironmentKey {
    static let defaultValue = SheetFold.Measure()
}

private extension EnvironmentValues {
    /// The model sheet's width and hinge, as its stack measures them.
    var modelSheetFold: SheetFold.Measure {
        get { self[ModelSheetFoldKey.self] }
        set { self[ModelSheetFoldKey.self] = newValue }
    }
}

/// What a Cursor reasoning value means, in a few words.
enum CursorReasoningWording {
    static func detail(_ value: String) -> String {
        switch value.lowercased() {
        case "none", "false", "off": return "No extended reasoning"
        case "low": return "Fastest"
        case "medium": return "Balanced"
        case "high": return "Thorough"
        case "true", "on": return "Reasons before answering"
        default: return "Deepest"
        }
    }
}

private struct SearchWhenLong: ViewModifier {
    let enabled: Bool
    @Binding var text: String

    func body(content: Content) -> some View {
        if enabled {
            content.searchable(text: $text, prompt: "Find a model")
        } else {
            content
        }
    }
}

#Preview {
    @Previewable @State var store = CoachModelStore()
    @Previewable @State var presenting = false
    ZStack {
        Theme.Palette.canvas.ignoresSafeArea()
        CoachModelPicker(disabled: false, store: store, presenting: $presenting)
    }
}
