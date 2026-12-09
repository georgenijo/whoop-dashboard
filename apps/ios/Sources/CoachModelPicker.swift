import SwiftUI

struct CoachModelPicker: View {
    @Environment(\.api) private var api
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let disabled: Bool

    @Binding var model: CoachChatModel
    @Binding var isPresented: Bool
    @State private var isLoading = true
    @State private var loadGeneration = 0
    @State private var errorMessage: String?

    private var selection: CoachModelSelection { model.selection }

    var body: some View {
        Button {
            isPresented = true
        } label: {
            HStack(spacing: 6) {
                Text(label)
                    .typeRole(.link)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .multilineTextAlignment(.leading)
                // Disabled while a reply runs: the chevron goes, the words stay
                // legible (a 50% fade measured about 1.5:1 on black).
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .opacity(disabled ? 0 : 0.7)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Theme.Palette.ink2)
            .redacted(reason: showsPlaceholder ? .placeholder : [])
            // One 18 pt line on the text edge, as the design has it; the tap
            // target is the full 44, padded out and handed back.
            .frame(minHeight: 18, alignment: .leading)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
            .padding(.vertical, -13)
        }
        // Not `.plain`: a disabled plain button is drawn at about half
        // strength, which put the line near 1.5:1 on black while a reply ran.
        .buttonStyle(ModelLineButtonStyle())
        .disabled(disabled || model.isSaving)
        .accessibilityIdentifier("coach-model-picker-trigger")
        .accessibilityLabel("Coach model")
        .accessibilityValue(accessibilityValue)
        .accessibilityHint("Opens model and reasoning choices")
        .sheet(isPresented: $isPresented) {
            CoachModelPickerSheet(
                selection: $model.selection,
                isLoading: isLoading,
                hasLoadedSettings: model.hasLoadedSettings && !model.needsRefresh,
                isSaving: $model.isSaving,
                errorMessage: $errorMessage,
                onRetryLoad: {
                    Task { await load() }
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .task(id: model.needsRefresh) {
                if model.needsRefresh {
                    await load()
                    return
                }
                // The plan may have been connected or reauthorized on the Mac.
                guard !isLoading,
                      let catalog = await CoachModelSelectionService(api: api).loadChatGPTCatalog(),
                      !Task.isCancelled, !isLoading
                else { return }
                model.selection.chatGPTCatalog = catalog
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .coachSettingsDidChange)) { _ in
            Task { await load() }
        }
        .task {
            guard isLoading else { return }
            await load()
        }
    }

    /// Nothing loaded yet in this app session: show a placeholder rather
    /// than a model name that may not be the saved one.
    private var showsPlaceholder: Bool {
        !model.hasLoadedSettings && isLoading
    }

    private var accessibilityValue: String {
        if showsPlaceholder {
            return "Loading"
        }
        let model = selection.selectedOption
        if model.provider == .anthropic {
            return "\(model.label), \(selection.effectiveEffort.label) reasoning"
        }
        if let reasoning = selection.selectedCursorReasoningLabel {
            return "\(model.label), \(reasoning) reasoning"
        }
        return model.label
    }

    /// "Gemini 4 Neon, high reasoning".
    private var label: String {
        if showsPlaceholder { return "Loading model" }
        guard let reasoning = triggerReasoningLabel else { return selection.triggerLabel }
        return "\(selection.triggerLabel), \(reasoning.lowercased()) reasoning"
    }

    private var triggerReasoningLabel: String? {
        if showsPlaceholder { return nil }
        return selection.selectedOption.provider == .anthropic
            ? (selection.supportedEfforts.isEmpty ? nil : selection.effectiveEffort.label)
            : selection.selectedCursorReasoningLabel
    }

    @MainActor
    private func load() async {
        guard !model.isSaving else { return }
        loadGeneration &+= 1
        let generation = loadGeneration
        isLoading = true
        errorMessage = nil
        defer { if generation == loadGeneration { isLoading = false } }
        let revision = CoachModelSelectionCache.revision
        let refreshing = model.needsRefresh
        do {
            let loaded = try await CoachModelSelectionService(api: api).load()
            // A save that started after this load began is newer; keep it.
            guard generation == loadGeneration, revision == CoachModelSelectionCache.revision,
                  refreshing == model.needsRefresh, !model.isSaving else { return }
            model.applyLoadedSettings(loaded)
            CoachModelSelectionCache.latest = loaded
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            // Settings already loaded in this session stay usable; only a
            // picker with nothing loaded is blocked until a retry succeeds.
            guard generation == loadGeneration else { return }
            errorMessage = model.hasLoadedSettings && !model.needsRefresh
                ? "Couldn’t refresh your Coach settings. Showing the last saved choice."
                : "Couldn’t load your saved Coach settings."
        }
    }
}

/// The model line keeps its ink when disabled (it must stay readable while a
/// reply runs); only a press dims it.
private struct ModelLineButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

private struct CoachModelPickerSheet: View {
    @Environment(\.api) private var api
    @Environment(\.dismiss) private var dismiss

    @Binding var selection: CoachModelSelection
    let isLoading: Bool
    let hasLoadedSettings: Bool
    @Binding var isSaving: Bool
    @Binding var errorMessage: String?
    let onRetryLoad: () -> Void
    @State private var search = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if let errorMessage {
                        errorBanner(errorMessage)
                    }

                    modelGroup(
                        provider: .anthropic,
                        options: filteredOptions(.anthropic)
                    )

                    modelGroup(
                        provider: .cursor,
                        options: filteredOptions(.cursor)
                    )

                    modelGroup(
                        provider: .chatGPT,
                        options: filteredOptions(.chatGPT)
                    )

                    if let notice = selection.chatGPTCatalog?.status.notice {
                        Text(notice)
                            .font(.callout)
                            .foregroundStyle(Theme.Palette.fg2)
                    }

                    if selection.anthropicStatus != .ready {
                        Text("Anthropic models are unavailable. Check your provider key in Settings or retry later. Your saved selection is preserved.")
                            .font(.callout)
                            .foregroundStyle(Theme.Palette.fg2)
                    }
                    if selection.cursorStatus != .ready {
                        catalogState
                    }
                    if !hasLoadedSettings && errorMessage == nil && !isLoading {
                        Button("Retry Coach settings", action: onRetryLoad)
                            .frame(minHeight: 44)
                    } else if hasLoadedSettings && (selection.anthropicStatus != .ready || selection.cursorStatus != .ready
                        || selection.chatGPTCatalog?.status.notice != nil) {
                        Button("Retry model catalogs", action: onRetryLoad)
                            .frame(minHeight: 44)
                            .disabled(isLoading || isSaving)
                    }
                }
                .padding(Theme.Spacing.md)
            }
            .background(Theme.Palette.bg1)
            .searchable(text: $search, prompt: "Find a model")
            .navigationTitle("Choose a model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .disabled(isSaving)
                        .accessibilityIdentifier("coach-model-picker-close")
                }
            }
            .overlay {
                if isLoading {
                    ProgressView("Loading models…")
                        .font(Theme.FontStyle.sans(12))
                        .tint(Theme.Palette.accent)
                        .padding(16)
                        .background(
                            Theme.Palette.bg3,
                            in: RoundedRectangle(cornerRadius: 12)
                        )
                }
            }
        }
    }

    private func filteredOptions(_ provider: CoachModelProvider) -> [CoachModelOption] {
        selection.options.filter {
            $0.provider == provider && (search.isEmpty || $0.label.localizedCaseInsensitiveContains(search) || $0.id.localizedCaseInsensitiveContains(search))
        }
    }

    @ViewBuilder
    private func modelGroup(
        provider: CoachModelProvider,
        options: [CoachModelOption]
    ) -> some View {
        if !options.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(provider.rawValue)
                    .font(Theme.FontStyle.sans(10, weight: .semibold))
                    .foregroundStyle(Theme.Palette.fg3)
                    .padding(.horizontal, 4)
                    .accessibilityAddTraits(.isHeader)

                if provider == .chatGPT, selection.chatGPTCatalog?.status == .ready {
                    Text("Uses your ChatGPT plan")
                        .font(.callout)
                        .foregroundStyle(Theme.Palette.fg2)
                        .padding(.horizontal, 4)
                }

                VStack(spacing: 0) {
                    ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                        if index > 0 {
                            Divider()
                                .overlay(Theme.Palette.borderSubtle)
                                .padding(.leading, 54)
                        }
                        modelRow(option)
                    }
                }
                .background(Theme.Palette.bg3, in: RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(Theme.Palette.borderDefault, lineWidth: 1)
                )
            }
        }
    }

    private func modelRow(_ option: CoachModelOption) -> some View {
        HStack(spacing: 0) {
            Button {
                Task { await selectModel(option) }
            } label: {
                HStack(spacing: 12) {
                    providerBadge(option.provider)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(option.label)
                            .font(Theme.FontStyle.sans(14, weight: .semibold))
                            .foregroundStyle(Theme.Palette.fg0)
                            .lineLimit(2)
                        if let detail = option.detail, !detail.isEmpty {
                            Text(detail)
                                .font(Theme.FontStyle.sans(11.5))
                                .foregroundStyle(Theme.Palette.fg2)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }

                    Spacer(minLength: 8)

                    if selection.modelPref == option.id {
                        Image(systemName: "checkmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.Palette.ai)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
                .padding(.leading, 12)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
            }
            .buttonStyle(.plain)
            .disabled(isLoading || isSaving || !hasLoadedSettings)
            .accessibilityIdentifier("coach-model-\(option.id)")
            .accessibilityLabel(option.label)
            .accessibilityValue(
                selection.modelPref == option.id ? "Selected" : "Not selected"
            )
            .accessibilityHint("Selects this model for your next Coach reply")
            .contextMenu {
                Text(option.id)
                ShareLink(item: option.id) { Label("Share model identifier", systemImage: "square.and.arrow.up") }
            }

            if option.provider == .anthropic,
               option.id == selection.modelPref,
               !selection.supportedEfforts.isEmpty {
                NavigationLink {
                    CoachEffortPicker(
                        selection: $selection,
                        isSaving: $isSaving,
                        errorMessage: $errorMessage
                    )
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.Palette.ai)
                        .frame(width: 48, height: 62)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isLoading || isSaving || !hasLoadedSettings)
                .accessibilityIdentifier("coach-model-customize")
                .accessibilityLabel("Customize \(option.label)")
                .accessibilityValue("\(selection.effectiveEffort.label) reasoning")
                .accessibilityHint("Shows reasoning choices")
            } else if
                let model = selection.cursorModel(for: option),
                let reasoning = model.reasoningParameter,
                reasoning.values.count > 1
            {
                NavigationLink {
                    CursorReasoningPicker(
                        selection: $selection,
                        model: model,
                        parameter: reasoning,
                        isSaving: $isSaving,
                        errorMessage: $errorMessage
                    )
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.Palette.ai)
                        .frame(width: 48, height: 62)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isLoading || isSaving || !hasLoadedSettings)
                .accessibilityIdentifier("coach-model-customize-\(model.id)")
                .accessibilityLabel("Customize \(option.label)")
                .accessibilityValue(
                    selection.cursorParameters(for: model).first(where: {
                        $0.id == reasoning.id
                    })?.value ?? "Default"
                )
                .accessibilityHint("Shows reasoning choices")
            }
        }
    }

    private func providerBadge(_ provider: CoachModelProvider) -> some View {
        let badge: (label: String, foreground: Color, tint: Color)
        switch provider {
        case .anthropic: badge = ("A", Color(hex: "#b7a8ff"), Theme.Palette.ai)
        case .cursor: badge = ("C", Color(hex: "#ff7abf"), Color(hex: "#c2185b"))
        case .chatGPT: badge = ("GPT", Theme.Palette.success, Theme.Palette.success)
        }
        return Text(badge.label)
            .font(Theme.FontStyle.sans(13, weight: .bold))
            .foregroundStyle(badge.foreground)
            .frame(width: 36, height: 36)
            .background(
                badge.tint.opacity(0.18),
                in: RoundedRectangle(cornerRadius: 11)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11)
                    .strokeBorder(badge.tint.opacity(0.45), lineWidth: 1)
            )
            .accessibilityHidden(true)
    }

    private var catalogState: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(
                systemName: selection.cursorStatus == .unavailable
                    ? "wifi.exclamationmark"
                    : "key"
            )
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Theme.Palette.fg2)
            .frame(width: 22)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(selection.cursorStatus.title)
                    .font(Theme.FontStyle.sans(12.5, weight: .semibold))
                    .foregroundStyle(Theme.Palette.fg1)
                Text(selection.cursorStatus.detail)
                    .font(Theme.FontStyle.sans(11.5))
                    .foregroundStyle(Theme.Palette.fg2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Palette.bg2, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.Palette.danger)
                .accessibilityHidden(true)
            Text(message)
                .font(Theme.FontStyle.sans(11.5))
                .foregroundStyle(Theme.Palette.fg1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !hasLoadedSettings {
                Button("Retry", action: onRetryLoad)
                    .font(Theme.FontStyle.sans(11.5, weight: .semibold))
                    .foregroundStyle(Theme.Palette.ai)
                    .disabled(isLoading)
            }
            Button {
                errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
            }
            .accessibilityLabel("Dismiss error")
        }
        .padding(12)
        .background(
            Theme.Palette.danger.opacity(0.12),
            in: RoundedRectangle(cornerRadius: 12)
        )
    }

    @MainActor
    private func selectModel(_ option: CoachModelOption) async {
        guard !isSaving else { return }
        guard option.id != selection.modelPref else {
            dismiss()
            return
        }
        let previous = selection.modelPref
        selection.modelPref = option.id
        isSaving = true
        let session = CoachModelSelectionCache.beginSave()
        var confirmedSelection: CoachModelSelection?
        errorMessage = nil
        defer {
            isSaving = false
            CoachModelSelectionCache.endSave(session: session, selection: confirmedSelection)
        }

        do {
            let saved = try await CoachModelSelectionService(api: api)
                .selectModel(option.id)
            selection.modelPref = saved.modelPref
            selection.effort = saved.coachEffort
            selection.cursorModelParams = saved.cursorModelParams
            confirmedSelection = selection
            dismiss()
        } catch is CancellationError {
            selection.modelPref = previous
        } catch {
            selection.modelPref = previous
            errorMessage = "Couldn’t switch models. Please try again."
        }
    }
}

private struct CoachEffortPicker: View {
    @Environment(\.api) private var api

    @Binding var selection: CoachModelSelection
    @Binding var isSaving: Bool
    @Binding var errorMessage: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let errorMessage {
                    effortErrorBanner(errorMessage)
                        .padding(.bottom, 12)
                }

                ForEach(selection.supportedEfforts) { effort in
                    Button {
                        Task { await selectEffort(effort) }
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(effort.label)
                                    .font(Theme.FontStyle.sans(14, weight: .semibold))
                                    .foregroundStyle(Theme.Palette.fg0)
                                Text(effort.detail)
                                    .font(Theme.FontStyle.sans(11.5))
                                    .foregroundStyle(Theme.Palette.fg2)
                            }
                            Spacer()
                            if selection.effectiveEffort == effort {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Theme.Palette.ai)
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 62)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isSaving)
                    .accessibilityIdentifier("coach-effort-\(effort.rawValue)")
                    .accessibilityLabel(effort.label)
                    .accessibilityValue(
                        selection.effectiveEffort == effort ? "Selected" : effort.detail
                    )

                    if effort != selection.supportedEfforts.last {
                        Divider()
                            .overlay(Theme.Palette.borderSubtle)
                            .padding(.leading, 16)
                    }
                }
            }
            .background(Theme.Palette.bg3, in: RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Theme.Palette.borderDefault, lineWidth: 1)
            )
            .padding(Theme.Spacing.md)
        }
        .background(Theme.Palette.bg1)
        .navigationTitle("Reasoning")
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .bottom) {
            if isSaving {
                ProgressView("Saving…")
                    .font(Theme.FontStyle.sans(11.5))
                    .tint(Theme.Palette.accent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Theme.Palette.bg3, in: Capsule())
                    .padding(.bottom, 16)
            }
        }
    }

    private func effortErrorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.Palette.danger)
                .accessibilityHidden(true)
            Text(message)
                .font(Theme.FontStyle.sans(11.5))
                .foregroundStyle(Theme.Palette.fg1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
            }
            .accessibilityLabel("Dismiss error")
        }
        .padding(12)
        .background(
            Theme.Palette.danger.opacity(0.12),
            in: RoundedRectangle(cornerRadius: 12)
        )
    }

    @MainActor
    private func selectEffort(_ effort: CoachEffort) async {
        guard selection.supportedEfforts.contains(effort), effort != selection.effort, !isSaving else { return }
        let previous = selection.effort
        selection.effort = effort
        isSaving = true
        let session = CoachModelSelectionCache.beginSave()
        var confirmedSelection: CoachModelSelection?
        errorMessage = nil
        defer {
            isSaving = false
            CoachModelSelectionCache.endSave(session: session, selection: confirmedSelection)
        }

        do {
            let saved = try await CoachModelSelectionService(api: api)
                .selectEffort(effort)
            selection.modelPref = saved.modelPref
            selection.effort = saved.coachEffort
            selection.cursorModelParams = saved.cursorModelParams
            confirmedSelection = selection
        } catch is CancellationError {
            selection.effort = previous
        } catch {
            selection.effort = previous
            errorMessage = "Couldn’t change reasoning. Please try again."
        }
    }
}

private struct CursorReasoningPicker: View {
    @Environment(\.api) private var api

    @Binding var selection: CoachModelSelection
    let model: CursorCoachModel
    let parameter: CursorModelParameterDefinition
    @Binding var isSaving: Bool
    @Binding var errorMessage: String?

    private var selectedValue: String? {
        selection.cursorParameters(for: model).first(where: {
            $0.id == parameter.id
        })?.value
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let errorMessage {
                    cursorErrorBanner(errorMessage)
                        .padding(.bottom, 12)
                }

                if let booleanValues = parameter.booleanValues {
                    let isOn = selectedValue == booleanValues.on.value
                    Toggle(
                        isOn: Binding(
                            get: { isOn },
                            set: { enabled in
                                Task {
                                    await selectValue(
                                        enabled
                                            ? booleanValues.on.value
                                            : booleanValues.off.value
                                    )
                                }
                            }
                        )
                    ) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Reasoning")
                                .font(Theme.FontStyle.sans(14, weight: .semibold))
                                .foregroundStyle(Theme.Palette.fg0)
                            Text(isOn ? "Enabled for the next reply" : "No extended reasoning")
                                .font(Theme.FontStyle.sans(11.5))
                                .foregroundStyle(Theme.Palette.fg2)
                        }
                    }
                    .toggleStyle(.switch)
                    .tint(Theme.Palette.accent)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 62)
                    .disabled(isSaving)
                    .accessibilityIdentifier("coach-cursor-reasoning-\(model.id)")
                    .accessibilityValue(isOn ? "On" : "Off")
                } else {
                    ForEach(parameter.values) { value in
                        Button {
                            Task { await selectValue(value.value) }
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(parameter.displayLabel(for: value.value))
                                        .font(Theme.FontStyle.sans(14, weight: .semibold))
                                        .foregroundStyle(Theme.Palette.fg0)
                                    Text(detail(for: value.value))
                                        .font(Theme.FontStyle.sans(11.5))
                                        .foregroundStyle(Theme.Palette.fg2)
                                }
                                Spacer()
                                if selectedValue == value.value {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(Theme.Palette.ai)
                                        .accessibilityHidden(true)
                                }
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 62)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isSaving)
                        .accessibilityIdentifier(
                            "coach-cursor-effort-\(model.id)-\(value.value)"
                        )
                        .accessibilityLabel(parameter.displayLabel(for: value.value))
                        .accessibilityValue(
                            selectedValue == value.value
                                ? "Selected"
                                : detail(for: value.value)
                        )

                        if value.id != parameter.values.last?.id {
                            Divider()
                                .overlay(Theme.Palette.borderSubtle)
                                .padding(.leading, 16)
                        }
                    }
                }
            }
            .background(Theme.Palette.bg3, in: RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Theme.Palette.borderDefault, lineWidth: 1)
            )
            .padding(Theme.Spacing.md)
        }
        .background(Theme.Palette.bg1)
        .navigationTitle("Reasoning")
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .bottom) {
            if isSaving {
                ProgressView("Saving…")
                    .font(Theme.FontStyle.sans(11.5))
                    .tint(Theme.Palette.accent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Theme.Palette.bg3, in: Capsule())
                    .padding(.bottom, 16)
            }
        }
    }

    private func detail(for value: String) -> String {
        switch value {
        case "none", "false": return "No extended reasoning"
        case "low": return "Fastest"
        case "medium": return "Balanced"
        case "high": return "Thorough"
        default: return "Deepest"
        }
    }

    private func cursorErrorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.Palette.danger)
                .accessibilityHidden(true)
            Text(message)
                .font(Theme.FontStyle.sans(11.5))
                .foregroundStyle(Theme.Palette.fg1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
            }
            .accessibilityLabel("Dismiss error")
        }
        .padding(12)
        .background(
            Theme.Palette.danger.opacity(0.12),
            in: RoundedRectangle(cornerRadius: 12)
        )
    }

    @MainActor
    private func selectValue(_ value: String) async {
        guard value != selectedValue, !isSaving else { return }
        let previous = selection.cursorModelParams
        let next = selection.cursorParameters(for: model)
            .filter { $0.id != parameter.id }
            + [CursorModelParameterSelection(id: parameter.id, value: value)]
        selection.cursorModelParams[model.id] = next
        isSaving = true
        let session = CoachModelSelectionCache.beginSave()
        var confirmedSelection: CoachModelSelection?
        errorMessage = nil
        defer {
            isSaving = false
            CoachModelSelectionCache.endSave(session: session, selection: confirmedSelection)
        }

        do {
            let saved = try await CoachModelSelectionService(api: api)
                .selectCursorParameters(modelID: model.id, params: next)
            selection.modelPref = saved.modelPref
            selection.effort = saved.coachEffort
            selection.cursorModelParams = saved.cursorModelParams
            confirmedSelection = selection
        } catch is CancellationError {
            selection.cursorModelParams = previous
        } catch {
            selection.cursorModelParams = previous
            errorMessage = "Couldn’t change reasoning. Please try again."
        }
    }
}

#Preview {
    @Previewable @State var model = CoachChatModel(confirmed: .fallback)
    @Previewable @State var isPresented = false
    ZStack {
        Theme.Palette.bg0.ignoresSafeArea()
        CoachModelPicker(disabled: false, model: $model, isPresented: $isPresented)
    }
    .preferredColorScheme(.dark)
}
