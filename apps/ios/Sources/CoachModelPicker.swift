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
        .sheet(isPresented: presenting ?? $isPresented) {
            CoachModelSheet(store: store)
        }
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
/// A row of provider words (Anthropic, Cursor, ChatGPT) over one flat list of
/// that provider's models: no dividers, no surfaces, each with its maker's
/// mark. A provider that can't answer says why under the lens, with the one
/// tap that fixes it, and carries a small mark on its word. Searching swaps the
/// lens for one list of every match. Reasoning is pinned at the bottom and is
/// always about the chosen model: a stepped track, a switch, or one quiet line.
struct CoachModelSheet: View {
    let store: CoachModelStore

    @Environment(\.api) private var api
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var showsOlder: Set<CoachModelProvider> = []
    /// The provider word last tapped; nil follows the chosen model's provider.
    @State private var chosenLens: CoachModelProvider?
    /// The list's own height and the bars around it (title, reasoning,
    /// search), so the sheet is as tall as what it holds.
    @State private var listHeight: CGFloat = 0
    @State private var chromeHeight: CGFloat = 0
    /// The home indicator's inset: inside the bars' measure, but the sheet
    /// adds it to a fitted height itself.
    @State private var homeIndicator: CGFloat = 0
    /// Follows the fitted height as the list changes ("older", search), so
    /// the sheet never stays at a height it no longer offers.
    @State private var detent: PresentationDetent = .medium

    /// The one horizontal inset of everything in the sheet: the inline
    /// title's edge, which on the folded Duo is the 24 pt text edge.
    private static let inset: CGFloat = 16
    /// The mark column every model label starts after.
    private static let logoSize: CGFloat = 20
    private static let logoGap: CGFloat = 12

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let message = store.errorMessage { errorBanner(message) }
                    if isSearching {
                        searchList
                    } else {
                        lensRow
                        providerList(lensProvider)
                    }
                    if needsRecheck {
                        Button("Check providers again") { Task { await store.load(api: api, force: true) } }
                            .typeRole(.link)
                            .foregroundStyle(Theme.Palette.ink)
                            .frame(minHeight: 44)
                            .disabled(store.isLoading || store.isSaving)
                            .accessibilityIdentifier("coach-model-recheck")
                    }
                }
                .padding(.horizontal, Self.inset)
                .padding(.top, 4)
                .padding(.bottom, 16)
                .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { listHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            // Read inside the bars: the title, reasoning and search bars and
            // the home indicator are the scroll view's insets.
            .onGeometryChange(for: CGFloat.self) {
                ($0.safeAreaInsets.top + $0.safeAreaInsets.bottom).rounded(.up)
            } action: { chromeHeight = $0 }
            .safeAreaInset(edge: .bottom, spacing: 0) { reasoningBar }
            .sheetSurface()
            .modifier(SearchWhenLong(enabled: store.selection.options.count > Self.searchThreshold, text: $search))
            .navigationTitle("Model")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: CoachModelProvider.self) { provider in
                if provider == .chatGPT {
                    ChatGPTConnectionSettings()
                } else {
                    ProviderKeySettings(provider: provider)
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .disabled(store.isSaving)
                        .accessibilityIdentifier("coach-model-picker-close")
                }
            }
        }
        // Opening the sheet, from the chat or from Settings, checks the
        // providers again quietly; an answer from the last 30 seconds (the
        // chat line's own refresh on tap) is reused, not asked twice.
        .task { await store.load(api: api, maxAge: 30) }
        // The lens follows the chosen model when its provider changes.
        .onChange(of: selection.selectedOption.provider) { _, provider in chosenLens = provider }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom.rounded(.up) } action: { homeIndicator = $0 }
        .presentationDetents(detents, selection: $detent)
        .onChange(of: fittedHeight) { _, height in detent = height.map { .height($0) } ?? .medium }
        .presentationDragIndicator(.visible)
        .tint(Theme.Palette.ink)
    }

    /// As tall as the list and its bars, so a short catalog does not leave a
    /// band of empty sheet above Reasoning on a regular iPhone, and the sheet
    /// floats clear of the display's edges with corners that follow it. A
    /// list taller than the display is a full sheet that scrolls.
    private var detents: Set<PresentationDetent> {
        [fittedHeight.map { .height($0) } ?? .medium, .large]
    }

    private var fittedHeight: CGFloat? {
        Self.fittedHeight(list: listHeight, chrome: chromeHeight, homeIndicator: homeIndicator)
    }

    /// The list and its bars, once both are measured; nil before. A height
    /// detent is measured above the home indicator, so its inset comes off.
    static func fittedHeight(list: CGFloat, chrome: CGFloat, homeIndicator: CGFloat) -> CGFloat? {
        guard list > 0, chrome > homeIndicator else { return nil }
        return list + chrome - homeIndicator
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

    /// The provider the lens shows: the one tapped, else the chosen model's.
    /// ChatGPT is only a choice while its word is on the lens.
    static func lensProvider(chosen: CoachModelProvider?, selected: CoachModelProvider,
                             showsChatGPT: Bool) -> CoachModelProvider {
        guard let chosen, chosen != .chatGPT || showsChatGPT else { return selected }
        return chosen
    }

    private var selection: CoachModelSelection { store.selection }

    private var isSearching: Bool {
        !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var lensProvider: CoachModelProvider {
        Self.lensProvider(chosen: chosenLens, selected: selection.selectedOption.provider,
                          showsChatGPT: selection.showsChatGPTSection)
    }

    /// Offered under a provider that isn't working (any provider while
    /// searching), or while the sheet has nothing current to show.
    private var needsRecheck: Bool {
        if store.needsRefresh || !store.hasLoadedSettings { return true }
        guard isSearching else { return !selection.health(lensProvider).isWorking }
        return !selection.health(.anthropic).isWorking || !selection.health(.cursor).isWorking
            || (selection.showsChatGPTSection && !selection.health(.chatGPT).isWorking)
    }

    // MARK: Provider lens

    private var lensRow: some View {
        HStack(spacing: 8) {
            Lens(
                options: CoachModelProvider.allCases.filter { $0 != .chatGPT || selection.showsChatGPTSection },
                selection: Binding(get: { lensProvider }, set: { chosenLens = $0 }),
                title: { $0.rawValue },
                mark: { brokenMark($0) },
                identifier: { "coach-provider-\($0.rawValue.lowercased())" }
            )
            Spacer(minLength: 0)
            // A fixed frame: progress comes and goes without moving anything.
            ZStack {
                if let status = Self.status(isSaving: store.isSaving, isLoading: store.isLoading,
                                            hasLoaded: store.hasLoadedSettings) {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(status)
                        .accessibilityIdentifier("coach-model-status")
                }
            }
            .frame(width: 20, height: 20)
        }
    }

    /// A broken provider's word carries its state; a working one says nothing.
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
            if store.hasLoadedSettings, !health.isWorking { providerNotice(provider, health: health) }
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

    /// What is wrong with a provider and, when a key fixes it, the way there.
    private func providerNotice(_ provider: CoachModelProvider, health: CoachProviderHealth) -> some View {
        let keyAction = provider == .chatGPT ? health.chatGPTActionLabel : health.keyActionLabel
        return VStack(alignment: .leading, spacing: 0) {
            Text(health.detail(provider))
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 8)
            if let action = keyAction {
                NavigationLink(value: provider) {
                    HStack(spacing: 4) {
                        Text(action).typeRole(.link)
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
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
                    .font(.system(size: 17, weight: selected ? .semibold : .regular))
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

    // MARK: Reasoning, pinned under the list

    /// About the chosen model, whichever provider the lens shows.
    @ViewBuilder
    private var reasoningBar: some View {
        if !store.showsPlaceholder {
            VStack(alignment: .leading, spacing: 0) {
                reasoning(for: selection.selectedOption)
            }
            .padding(.horizontal, Self.inset)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SheetSurface.color)
        }
    }

    @ViewBuilder
    private func reasoning(for option: CoachModelOption) -> some View {
        let title = !isSearching && lensProvider == option.provider ? "Reasoning" : "For \(option.label)"
        let efforts = selection.supportedEfforts
        if option.provider == .anthropic, !efforts.isEmpty {
            let current = selection.effectiveEffort
            reasoningHeader(title, level: current.label, note: current.detail)
            ReasoningTrack(stops: efforts.map(\.label), selected: efforts.firstIndex(of: current) ?? 0,
                           enabled: store.canChoose) { index in
                Task { await store.selectEffort(efforts[index], api: api) }
            }
        } else if let model = selection.cursorModel(for: option),
                  let parameter = model.reasoningParameter, parameter.values.count > 1 {
            let chosen = selection.cursorParameters(for: model).first { $0.id == parameter.id }?.value
            reasoningHeader(title, level: chosen.map { parameter.displayLabel(for: $0) } ?? "Model default",
                            note: chosen.map(CursorReasoningWording.detail))
            if let boolean = parameter.booleanValues {
                Toggle("Reasoning", isOn: Binding(
                    get: { chosen == boolean.on.value },
                    set: { on in
                        Task {
                            await store.selectCursorValue(on ? boolean.on.value : boolean.off.value,
                                                          model: model, parameter: parameter, api: api)
                        }
                    })
                )
                .labelsHidden()
                .tint(Theme.Palette.run)
                .disabled(!store.canChoose)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)
                .accessibilityIdentifier("coach-cursor-reasoning-\(model.id)")
            } else {
                ReasoningTrack(stops: parameter.values.map { parameter.displayLabel(for: $0.value) },
                               selected: parameter.values.firstIndex { $0.value == chosen } ?? 0,
                               enabled: store.canChoose) { index in
                    Task {
                        await store.selectCursorValue(parameter.values[index].value, model: model,
                                                      parameter: parameter, api: api)
                    }
                }
            }
        } else {
            Text("\(option.label) has no reasoning setting.")
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink2)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
    }

    /// "Reasoning" or "For <model>" on the left; the level and its note on the right.
    private func reasoningHeader(_ title: String, level: String, note: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .typeRole(.sectionLabel)
                .foregroundStyle(Theme.Palette.ink2)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Text(level)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.Palette.ink)
                if let note {
                    Text(note)
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.Palette.ink2)
                }
            }
            .lineLimit(1)
            .fixedSize()
        }
        .frame(minHeight: 22)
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
