import SwiftUI

/// Fuel's first-run questions: what it's for, how much, and what for. Three
/// short steps on the device-setup pages (`DevicePages`), so on iPhone Duo's
/// open display the question sits before the hinge and the answers after it.
/// Every number starts from what the server suggests (the device's measured
/// burn when there is one) and can be changed before it is saved.
struct FuelOnboardingView: View {
    /// The saved targets when they are being changed; nil the first time.
    var current: FuelProfile?
    /// The saved profile, or nil when the person left without saving.
    let onFinish: (FuelProfile?) -> Void

    @Environment(\.api) private var api
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var goal: FuelGoal?
    @State private var showsAmount = false
    @State private var showsTraining = false
    @State private var suggestion: FuelSuggestion?
    @State private var loadingGoal: FuelGoal?
    @State private var baseKcal = 2200
    @State private var proteinG = 130
    @State private var fatG = 65
    @State private var trainingFor = ""
    @State private var saving = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            page(top: CoverClosePlacement.firstStepTop(inTitleRow: CoverClosePlacement.inTitleRow(sizeClass: sizeClass)),
                 title: "Fuel", isFirstStep: true) { goalStep }
                .navigationDestination(isPresented: $showsAmount) {
                    page(top: DevicePagesLayout.pushedStepTop, title: "How much", isFirstStep: false) { amountStep }
                        .navigationDestination(isPresented: $showsTraining) {
                            page(top: DevicePagesLayout.pushedStepTop, title: "Training", isFirstStep: false) { trainingStep }
                        }
                }
        }
        .tint(Theme.Palette.ink)
        .interactiveDismissDisabled()
        .accessibilityIdentifier("fuel-onboarding")
        .onAppear(perform: prefill)
    }

    private func page<Content: View>(top: CGFloat, title: String, isFirstStep: Bool,
                                     @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            content()
                .padding(.top, top)
                .padding(.bottom, 32)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .coverClose(isFirstStep: isFirstStep, identifier: "fuel-onboarding-close", disabled: saving, action: leave)
        .measuresFold()
        .background(Theme.Palette.canvas)
        .modifier(PageDrawnTitle(title: title))
    }

    private func head(_ title: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .typeRole(.pageTitle)
                .foregroundStyle(Theme.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(caption)
                .typeRole(.heroCaption)
                .foregroundStyle(Theme.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
    }

    // MARK: 1. What for

    private var goalStep: some View {
        DevicePages {
            head(current == nil ? "What’s Fuel for?" : "Your targets", FuelOnboardingCopy.intro(isNew: current == nil))
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(FuelGoal.allCases) { option in
                    Button { choose(option) } label: {
                        DeviceChoiceRow(title: FuelOnboardingCopy.title(option), detail: FuelOnboardingCopy.detail(option),
                                        isConnecting: loadingGoal == option)
                    }
                    .buttonStyle(MarginRowButtonStyle())
                    .disabled(loadingGoal != nil)
                    .accessibilityAddTraits(current?.goal == option ? .isSelected : [])
                    .accessibilityIdentifier("fuel-goal-\(option.rawValue)")
                }
                if let message, !showsAmount {
                    KeyFieldNote(text: message, failed: true).padding(.top, 8)
                }
                InkLink(title: current == nil ? "Not now" : "Keep my targets", chevron: false, action: leave)
                .padding(.top, 20)
                .accessibilityIdentifier("fuel-onboarding-later")
            }
        }
    }

    /// Leaves without saving: the close button and the quiet link do the same.
    private func leave() {
        if current == nil { FuelOnboardingState.skipped = true }
        onFinish(nil)
    }

    private func choose(_ option: FuelGoal) {
        guard loadingGoal == nil else { return }
        message = nil
        // Changing targets keeps the saved numbers when the goal is the same.
        if let current, current.goal == option {
            goal = option
            showsAmount = true
            return
        }
        loadingGoal = option
        Task { @MainActor in
            defer { loadingGoal = nil }
            do {
                let answer = try await FuelService(api: api).suggestion(goal: option)
                guard let suggested = answer.suggestion else { throw APIError.badResponse }
                suggestion = suggested
                baseKcal = suggested.baseKcal
                proteinG = suggested.proteinG
                fatG = suggested.fatG
                goal = option
                showsAmount = true
            } catch {
                guard !APIError.isCancellation(error) else { return }
                message = "Couldn’t load a starting point. Try again."
            }
        }
    }

    // MARK: 2. How much

    private var amountStep: some View {
        DevicePages {
            head("How much do you eat?", FuelOnboardingCopy.amountCaption(suggestion: suggestion, current: current))
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                FuelStepperRow(figure: TodayCopyContext.current.number(Double(baseKcal)), unit: nil,
                               label: "Calories a day", note: "On a day without training",
                               value: $baseKcal, range: 1200 ... 6000, step: 50, identifier: "fuel-base")
                FuelStepperRow(figure: "\(proteinG)", unit: "g", label: "Protein",
                               note: FuelOnboardingCopy.proteinNote(proteinG, weightKg: weightKg),
                               value: $proteinG, range: 20 ... 400, step: 5, identifier: "fuel-protein")
                FuelStepperRow(figure: "\(fatG)", unit: "g", label: "Fat", note: nil,
                               value: $fatG, range: 10 ... 300, step: 5, identifier: "fuel-fat")
                Text(FuelOnboardingCopy.carbsLine(baseKcal: baseKcal, proteinG: proteinG, fatG: fatG))
                    .typeRole(.rowNote)
                    .foregroundStyle(carbsFit ? Theme.Palette.ink2 : Theme.Palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
                    .accessibilityIdentifier("fuel-carbs-line")
                InkCapsule(title: "Continue") { showsTraining = true }
                    .disabled(!carbsFit)
                    .opacity(carbsFit ? 1 : 0.4)
                    .padding(.top, 24)
                    .accessibilityIdentifier("fuel-amount-continue")
            }
            .marginFigures([.value(TodayCopyContext.current.number(Double(baseKcal))), .value("\(proteinG)", unit: "g")])
        }
    }

    private var carbsFit: Bool { 4 * proteinG + 9 * fatG < baseKcal }
    private var weightKg: Double? { suggestion?.weightKg ?? current?.weightKg }

    // MARK: 3. What for

    private var trainingStep: some View {
        DevicePages {
            head("Training for anything?",
                 "A race, a season, a lift you’re chasing. Coach keeps it in mind when it talks about food. Leave it blank if not.")
        } detail: {
            VStack(alignment: .leading, spacing: 0) {
                InsetGroup(title: "Training for") {
                    TextField("Training for", text: $trainingFor,
                              prompt: Text("A half marathon in March").foregroundStyle(Theme.Palette.ink2))
                        .typeRole(.value)
                        .foregroundStyle(Theme.Palette.ink)
                        .submitLabel(.done)
                        .padding(.horizontal, InsetGroupMetrics.rowInset)
                        .frame(minHeight: 52)
                        .accessibilityIdentifier("fuel-training-for")
                }
                if let message {
                    KeyFieldNote(text: message, failed: true).padding(.top, 8)
                }
                InkCapsule(title: current == nil ? "Start Fuel" : "Save targets", busyTitle: saving ? "Saving…" : nil) {
                    Task { await save() }
                }
                .padding(.top, 24)
                .accessibilityIdentifier("fuel-onboarding-save")
            }
        }
    }

    // MARK: Work

    private func prefill() {
        guard let current, goal == nil else { return }
        baseKcal = current.baseKcal
        proteinG = current.proteinG
        fatG = current.fatG
        trainingFor = current.trainingFor ?? ""
    }

    @MainActor
    private func save() async {
        guard let goal, !saving else { return }
        saving = true
        message = nil
        defer { saving = false }
        let text = trainingFor.trimmingCharacters(in: .whitespacesAndNewlines)
        let kept = current?.goal == goal && current?.baseKcal == baseKcal
        let body = FuelService.ProfileBody(
            goal: goal, baseKcal: baseKcal, proteinG: proteinG, fatG: fatG, weightKg: weightKg,
            trainingFor: text.isEmpty ? nil : String(text.prefix(120)),
            baseSource: kept ? current?.baseSource : (suggestion?.baseKcal == baseKcal ? suggestion?.baseSource : "Your own number"))
        do {
            let saved = try await FuelService(api: api).saveProfile(body)
            FuelOnboardingState.skipped = false
            onFinish(saved.profile)
        } catch {
            guard !APIError.isCancellation(error) else { return }
            if case APIError.serverError(400) = error {
                message = "Those numbers don’t add up. Go back and check them."
            } else {
                message = "Couldn’t save your targets. Try again."
            }
        }
    }
}

/// A number the person sets: the figure, what it is, and a stepper.
struct FuelStepperRow: View {
    let figure: String
    var unit: String?
    let label: String
    var note: String?
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int
    let identifier: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            MarginRow(figure: .value(figure, unit: unit), label: label, note: note)
            Stepper(label, value: $value, in: range, step: step)
                .labelsHidden()
                .accessibilityValue([figure, unit].compactMap { $0 }.joined(separator: " "))
                .accessibilityIdentifier("\(identifier)-stepper")
        }
        .accessibilityIdentifier(identifier)
    }
}

/// The first-run questions' words.
enum FuelOnboardingCopy {
    static func intro(isNew: Bool) -> String {
        isNew
            ? "Fuel is new. It counts what you eat against what your day asks for. Take a photo or say what you had; Coach looks it up, and you check it before it’s saved."
            : "Pick what Fuel is for, then check the numbers."
    }

    static func title(_ goal: FuelGoal) -> String {
        switch goal {
        case .train: return "Fuel my training"
        case .lose: return "Lose weight"
        case .gain: return "Gain weight"
        case .track: return "Just track"
        }
    }

    static func detail(_ goal: FuelGoal) -> String {
        switch goal {
        case .train: return "Eat enough for the work. Training days ask for more."
        case .lose: return "A steady deficit, with protein kept high."
        case .gain: return "A steady surplus for building."
        case .track: return "Count what I eat. No goal."
        }
    }

    /// Where the starting number came from, and how training days change it.
    static func amountCaption(suggestion: FuelSuggestion?, current: FuelProfile?) -> String {
        let after = "Days you train add what the workout burned."
        guard let suggestion else {
            return "Your saved numbers for a day without training. \(after)"
        }
        let rest = TodayCopyContext.current.number(Double(suggestion.restDayKcal))
        switch suggestion.baseSource {
        case "A starting point":
            return "A starting point for a day without training; change it to what you know. \(after)"
        case "Estimated from your weight":
            return "Estimated from your weight: about \(rest) on a day without training. \(after)"
        default:
            let device = suggestion.baseSource.replacingOccurrences(of: " measured", with: "")
            let goal = suggestion.goal == .lose ? " less 400 to lose" : suggestion.goal == .gain ? " plus 300 to gain" : ""
            return "Your \(device) measured about \(rest) on days without a workout\(goal). \(after)"
        }
    }

    static func proteinNote(_ grams: Int, weightKg: Double?) -> String? {
        guard let weightKg, weightKg > 0 else { return nil }
        let perKg = Double(grams) / weightKg
        return "\(TodayCopyContext.current.number(perKg, fractionDigits: 1...1)) g per kg of body weight"
    }

    /// Carbs take what protein and fat leave.
    static func carbsLine(baseKcal: Int, proteinG: Int, fatG: Int) -> String {
        let carbs = (baseKcal - 4 * proteinG - 9 * fatG) / 4
        guard carbs > 0 else { return "Protein and fat take all the calories. Lower one of them." }
        return "Carbs take the rest: \(carbs) g on a day without training."
    }
}
