import SwiftUI

/// The model button inside the chat's message box: the model's mark and a
/// chevron (its name when the model has no known mark). Opens the model sheet.
struct CoachModelPicker: View {
    @Environment(\.api) private var api

    let disabled: Bool
    /// While a message is typed, a name with no mark shrinks to its first
    /// word ("Muse") so the text keeps the width.
    let compact: Bool
    /// The app's one model store, shared with Settings and every chat.
    let store: CoachModelStore

    init(disabled: Bool, compact: Bool = false, store: CoachModelStore? = nil, presenting: Binding<Bool>? = nil) {
        self.disabled = disabled
        self.compact = compact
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
            HStack(spacing: 4) {
                if let problem {
                    Image(systemName: problem.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.Palette.danger)
                        .accessibilityHidden(true)
                }
                if !store.showsPlaceholder, let logo = ModelLogo(store.selection.selectedOption) {
                    logo.image(size: 20)
                } else {
                    Text(store.showsPlaceholder ? "Model" : (compact ? shortName : store.selection.triggerLabel))
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                }
                // Disabled while a reply runs: the chevron goes, the mark stays.
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .opacity(disabled ? 0 : 0.7)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Theme.Palette.ink2)
            .redacted(reason: store.showsPlaceholder ? .placeholder : [])
            .fixedSize()
            .padding(.horizontal, 6)
            .frame(minHeight: 44)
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

/// The model button keeps its ink when disabled (it must stay readable while
/// a reply runs); only a press dims it.
private struct ModelLineButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Choosing Coach's model, from the chat's model line or Settings.
///
/// At a glance: what Coach uses now and how hard it reasons; each provider's
/// state and, when it is broken, why and the one tap that fixes it; and the
/// models, where the chosen one shows its reasoning choices in place.
struct CoachModelSheet: View {
    let store: CoachModelStore

    @Environment(\.api) private var api
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var showsOlder: Set<CoachModelProvider> = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: InsetGroupMetrics.groupGap) {
                    if let message = store.errorMessage { errorBanner(message) }
                    current
                    statusRow
                    providerSection(.anthropic)
                    providerSection(.cursor)
                    if selection.showsChatGPTSection { providerSection(.chatGPT) }
                    if needsRecheck {
                        Button("Check providers again") { Task { await store.load(api: api, force: true) } }
                            .typeRole(.link)
                            .foregroundStyle(Theme.Palette.ink)
                            .frame(minHeight: 44)
                            .disabled(store.isLoading || store.isSaving)
                            .accessibilityIdentifier("coach-model-recheck")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .background(Theme.Palette.canvas)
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
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .tint(Theme.Palette.ink)
    }

    /// What the sheet is doing, in a row of its own: always the same height,
    /// so progress never covers a warning or shifts the rows under it.
    private var statusRow: some View {
        HStack(spacing: 8) {
            if let status = Self.status(isSaving: store.isSaving, isLoading: store.isLoading,
                                        hasLoaded: store.hasLoadedSettings) {
                ProgressView().controlSize(.small)
                Text(status)
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
        .padding(.top, -InsetGroupMetrics.groupGap / 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("coach-model-status")
    }

    /// "Saving…", "Loading models…" or "Checking providers…"; nil when idle.
    static func status(isSaving: Bool, isLoading: Bool, hasLoaded: Bool) -> String? {
        if isSaving { return "Saving…" }
        if isLoading { return hasLoaded ? "Checking providers…" : "Loading models…" }
        return nil
    }

    /// A catalog this long gets a search field.
    static let searchThreshold = 12

    private var selection: CoachModelSelection { store.selection }

    private var needsRecheck: Bool {
        store.needsRefresh || !store.hasLoadedSettings || !selection.health(.anthropic).isWorking
            || !selection.health(.cursor).isWorking
            || (selection.showsChatGPTSection && !selection.health(.chatGPT).isWorking)
    }

    // MARK: Now using

    private var current: some View {
        let provider = selection.selectedOption.provider
        let health = selection.health(provider)
        return VStack(alignment: .leading, spacing: 4) {
            Text("Now using")
                .typeRole(.sectionLabel)
                .foregroundStyle(Theme.Palette.ink2)
            HStack(spacing: 10) {
                if !store.showsPlaceholder, let logo = ModelLogo(selection.selectedOption) {
                    logo.image(size: 22)
                }
                Text(store.showsPlaceholder ? "Loading…" : selection.selectedOption.label)
                    .typeRole(.weekHeading)
                    .foregroundStyle(Theme.Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(CoachModelWording.detail(selection))
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink2)
            if !store.showsPlaceholder, !health.isWorking {
                Label(health.detail(provider), systemImage: health.symbol)
                    .typeRole(.rowNote)
                    .foregroundStyle(ProviderHealthLabel.color(health))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
        }
        .redacted(reason: store.showsPlaceholder ? .placeholder : [])
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, InsetGroupMetrics.rowInset)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("coach-model-current")
    }

    // MARK: Providers

    private func options(_ provider: CoachModelProvider) -> [CoachModelOption] {
        selection.options.filter {
            $0.provider == provider && (search.isEmpty
                || $0.label.localizedCaseInsensitiveContains(search)
                || $0.id.localizedCaseInsensitiveContains(search))
        }
    }

    private func providerSection(_ provider: CoachModelProvider) -> some View {
        let health = selection.health(provider)
        let all = options(provider)
        // Searching shows every match; otherwise older versions fold away.
        let split = search.isEmpty && !showsOlder.contains(provider)
            ? ModelFamilies.split(all, selected: selection.modelPref)
            : (latest: all, older: [])
        let models = split.latest
        return InsetGroup(title: provider.rawValue) {
            ProviderHealthLabel(health: health, role: .sectionLabel)
                .redacted(reason: store.hasLoadedSettings ? [] : .placeholder)
        } content: {
            if !health.isWorking {
                providerNotice(provider, health: health)
                if !models.isEmpty { InsetGroupDivider() }
            } else if provider == .chatGPT {
                Text(health.detail(provider))
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .padding(InsetGroupMetrics.rowInset)
                if !models.isEmpty { InsetGroupDivider() }
            }
            ForEach(Array(models.enumerated()), id: \.element.id) { index, option in
                if index > 0 { InsetGroupDivider() }
                modelRow(option)
            }
            if !split.older.isEmpty {
                InsetGroupDivider()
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
                    .padding(.horizontal, InsetGroupMetrics.rowInset)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(MarginRowButtonStyle())
                .accessibilityLabel("Show \(split.older.count) older \(provider.rawValue) models")
                .accessibilityIdentifier("coach-models-older-\(provider.rawValue.lowercased())")
            }
            if models.isEmpty, health.isWorking {
                Text(search.isEmpty ? "No models listed." : "No models match “\(search)”.")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .padding(InsetGroupMetrics.rowInset)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("coach-provider-\(provider.rawValue.lowercased())")
    }

    /// What is wrong with a provider and, when a key fixes it, the way there.
    private func providerNotice(_ provider: CoachModelProvider, health: CoachProviderHealth) -> some View {
        let keyAction = provider == .chatGPT ? health.chatGPTActionLabel : health.keyActionLabel
        return VStack(alignment: .leading, spacing: 8) {
            Text(health.detail(provider))
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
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
        .padding(.horizontal, InsetGroupMetrics.rowInset)
        .padding(.top, 12)
        .padding(.bottom, keyAction == nil ? 12 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func modelRow(_ option: CoachModelOption) -> some View {
        let selected = selection.modelPref == option.id
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                Task { await store.selectModel(option, api: api) }
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    if let logo = ModelLogo(option) { logo.image(size: 20) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(option.label)
                            .typeRole(.rowLabel)
                            .foregroundStyle(Theme.Palette.ink)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        if let detail = option.detail, !detail.isEmpty {
                            Text(detail)
                                .typeRole(.rowNote)
                                .foregroundStyle(Theme.Palette.ink2)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.Palette.ink)
                        .opacity(selected ? 1 : 0)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, InsetGroupMetrics.rowInset)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(MarginRowButtonStyle())
            .disabled(!store.canSelectModel(option))
            .accessibilityIdentifier("coach-model-\(option.id)")
            .accessibilityLabel(option.label)
            .accessibilityValue(selected ? "Selected" : "Not selected")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityHint(selected ? "" : "Uses this model for your next Coach reply")
            .contextMenu {
                Text(option.id)
                ShareLink(item: option.id) { Label("Share model identifier", systemImage: "square.and.arrow.up") }
            }
            if selected {
                reasoning(for: option)
            }
        }
    }

    // MARK: Reasoning, in place under the chosen model

    @ViewBuilder
    private func reasoning(for option: CoachModelOption) -> some View {
        if option.provider == .anthropic {
            let efforts = selection.supportedEfforts
            if !efforts.isEmpty {
                reasoningBlock(note: selection.effectiveEffort.detail) {
                    ForEach(efforts) { effort in
                        ReasoningChip(title: effort.label, selected: selection.effectiveEffort == effort,
                                      enabled: store.canChoose) {
                            Task { await store.selectEffort(effort, api: api) }
                        }
                        .accessibilityIdentifier("coach-effort-\(effort.rawValue)")
                    }
                }
            }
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
                    Text("Reasoning")
                        .typeRole(.rowNote)
                        .foregroundStyle(Theme.Palette.ink)
                }
                .tint(Theme.Palette.run)
                .disabled(!store.canChoose)
                .padding(.horizontal, InsetGroupMetrics.rowInset)
                .padding(.bottom, 12)
                .accessibilityIdentifier("coach-cursor-reasoning-\(model.id)")
            } else {
                reasoningBlock(note: chosen.map(CursorReasoningWording.detail) ?? "Model default") {
                    ForEach(parameter.values) { value in
                        ReasoningChip(title: parameter.displayLabel(for: value.value), selected: chosen == value.value,
                                      enabled: store.canChoose) {
                            Task {
                                await store.selectCursorValue(value.value, model: model, parameter: parameter, api: api)
                            }
                        }
                        .accessibilityIdentifier("coach-cursor-effort-\(model.id)-\(value.value)")
                    }
                }
            }
        }
    }

    private func reasoningBlock<Chips: View>(note: String, @ViewBuilder chips: () -> Chips) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Reasoning")
                .typeRole(.sectionLabel)
                .foregroundStyle(Theme.Palette.ink2)
                .accessibilityAddTraits(.isHeader)
            ChipFlow(spacing: 8) { chips() }
            Text(note)
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink2)
        }
        .padding(.horizontal, InsetGroupMetrics.rowInset)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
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
        .padding(InsetGroupMetrics.rowInset)
        .background(Theme.Palette.ground, in: RoundedRectangle(cornerRadius: InsetGroup<EmptyView, EmptyView>.cornerRadius))
    }
}

/// One reasoning level: ink when chosen, outlined otherwise.
private struct ReasoningChip: View {
    let title: String
    let selected: Bool
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .typeRole(.chartLabel)
                .foregroundStyle(selected ? Theme.Palette.buttonInk : Theme.Palette.ink)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background {
                    Capsule().fill(selected ? Theme.Palette.button : Theme.Palette.canvas)
                }
                .overlay {
                    if !selected { Capsule().strokeBorder(Theme.Palette.ink3, lineWidth: 1) }
                }
                // A 44 pt target around the 36 pt chip.
                .padding(.vertical, 4)
                .contentShape(Rectangle())
                .padding(.vertical, -4)
        }
        .buttonStyle(MarginRowButtonStyle())
        .disabled(!enabled)
        .accessibilityLabel(title)
        .accessibilityValue(selected ? "Selected" : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Lays chips in rows, wrapping to the next row when the width runs out.
struct ChipFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = Self.rows(sizes: subviews.map { $0.sizeThatFits(.unspecified) },
                             width: proposal.width ?? .infinity, spacing: spacing)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var y = bounds.minY
        for row in Self.rows(sizes: sizes, width: bounds.width, spacing: spacing) {
            var x = bounds.minX
            for index in row.indices {
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sizes[index]))
                x += sizes[index].width + spacing
            }
            y += row.height + spacing
        }
    }

    struct Row: Equatable {
        var indices: [Int]
        var width: CGFloat
        var height: CGFloat
    }

    /// Greedy rows: each item goes on the current row unless it would pass `width`.
    static func rows(sizes: [CGSize], width: CGFloat, spacing: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row(indices: [], width: 0, height: 0)
        for (index, size) in sizes.enumerated() {
            let next = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if !current.indices.isEmpty, next > width {
                rows.append(current)
                current = Row(indices: [index], width: size.width, height: size.height)
            } else {
                current.indices.append(index)
                current.width = next
                current.height = max(current.height, size.height)
            }
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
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
