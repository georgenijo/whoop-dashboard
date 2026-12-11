import PhotosUI
import SwiftUI
import UIKit

/// "Log food": a photo, a few words, or both; the estimate as it is read;
/// then every item with its amount, to check before anything is saved.
///
/// The estimate runs on the person's own Coach model and key. Nothing is
/// logged until "Log". Cancel at any point leaves the log as it was.
struct LogFoodSheet: View {
    /// The day the food goes to; today when nil.
    var date: String?
    let onLogged: (FuelLogged, FuelEstimate, FuelMeal) -> Void
    let onCancel: () -> Void

    static let maxPhotos = 3

    @Environment(\.api) private var api
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var photos: [PendingChatImage] = []
    @State private var picks: [PhotosPickerItem] = []
    @State private var note = ""
    @State private var meal = FuelMeal.at(Date())
    @State private var eatenAt = Date()
    @State private var lines: [String] = []
    @State private var estimate: FuelEstimate?
    @State private var correction = ""
    @State private var failure: String?
    @State private var running: Task<Void, Never>?
    @State private var reading = false
    @State private var saving = false
    @State private var showsCamera = false
    @FocusState private var noteFocused: Bool

    private var trimmedNote: String { note.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canEstimate: Bool { !reading && (!photos.isEmpty || !trimmedNote.isEmpty) }

    var body: some View {
        NavigationStack {
            Group {
                if let estimate { review(estimate) } else { compose }
            }
            .scrollDismissesKeyboard(.interactively)
            .modifier(PageDrawnTitle(title: "Log food"))
            .sheetActions(confirm: confirm,
                          cancel: .init(title: "Cancel", identifier: "fuel-sheet-cancel", enabled: !saving, action: cancel))
        }
        .presentationDragIndicator(.visible)
        .sheetSurface()
        .tint(Theme.Palette.ink)
        // Swiping away would throw an estimate away without a word.
        .interactiveDismissDisabled(reading || estimate != nil)
        .fullScreenCover(isPresented: $showsCamera) {
            CameraPicker { add($0) }.ignoresSafeArea()
        }
        .onChange(of: picks) { _, items in Task { await addPicks(items) } }
        .onDisappear { running?.cancel() }
        .accessibilityIdentifier("fuel-log-sheet")
    }

    private var confirm: SheetActions.Action {
        if let estimate {
            return .init(title: "Log", identifier: "fuel-sheet-log",
                         enabled: !reading && estimate.items.contains { $0.quantity > 0 },
                         busyTitle: saving ? "Logging…" : nil) { Task { await log() } }
        }
        return .init(title: "Estimate", identifier: "fuel-sheet-estimate", enabled: canEstimate,
                     busyTitle: reading ? "Estimating…" : nil) { run(correcting: nil) }
    }

    private func cancel() {
        running?.cancel()
        onCancel()
    }

    // MARK: Compose

    /// What you had on the leading page, where there is room to write it;
    /// the estimate on the trailing page, where it is read as it comes in.
    /// One column on compact width: the composer, then the estimate.
    private var compose: some View {
        SheetPages(spacing: 20, firstLines: (.pageTitle, .sectionLabel), pinsLeading: false) {
            VStack(alignment: .leading, spacing: 0) {
                head(title: "Log food",
                     caption: "Take a photo, say what you had, or both. Coach looks up the place’s own numbers where it can. Nothing is saved until you check it.")
                composer.padding(.top, 24)
                mealLens(inset: 0, spacing: Theme.Spacing.md).padding(.top, 20)
            }
            .disabled(reading)
        } trailing: {
            readout
                .animation(.easeOut(duration: 0.25), value: reading)
        }
    }

    /// One prompt box: the words, any photos, and the two ways to add one.
    private var composer: some View {
        SideBySide { wide in composer(wide: wide) }
    }

    private func composer(wide isRegular: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("What you had", text: $note,
                      prompt: Text("2 hot sliders and half the fries").foregroundStyle(Theme.Palette.ink2),
                      axis: .vertical)
                .lineLimit(1 ... (isRegular ? 14 : 8))
                .typeRole(.value)
                .foregroundStyle(Theme.Palette.ink)
                .focused($noteFocused)
                .padding(.horizontal, InsetGroupMetrics.rowInset)
                .padding(.top, 16)
                .frame(minHeight: isRegular ? 220 : 110, alignment: .topLeading)
                .accessibilityIdentifier("fuel-note")
            if !photos.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(photos) { photo in thumbnail(photo) }
                    }
                    .padding(.horizontal, InsetGroupMetrics.rowInset)
                    .padding(.top, 14)
                }
            }
            HStack(spacing: 4) {
                if CameraPicker.isAvailable {
                    Button { showsCamera = true } label: { attachIcon("camera", label: "Take a photo") }
                        .buttonStyle(.plain)
                        .disabled(photos.count >= Self.maxPhotos)
                        .accessibilityIdentifier("fuel-camera")
                }
                PhotosPicker(selection: $picks, maxSelectionCount: max(1, Self.maxPhotos - photos.count), matching: .images) {
                    attachIcon("photo.on.rectangle", label: photos.isEmpty ? "Choose a photo" : "Add another photo")
                }
                .buttonStyle(.plain)
                .disabled(photos.count >= Self.maxPhotos)
                .accessibilityIdentifier("fuel-library")
                Spacer(minLength: 8)
                Text(photos.isEmpty ? "Up to \(Self.maxPhotos) photos" : "\(photos.count) of \(Self.maxPhotos) photos")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink3)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Palette.ground,
                    in: RoundedRectangle(cornerRadius: InsetGroup<EmptyView, EmptyView>.cornerRadius + 4, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: InsetGroup<EmptyView, EmptyView>.cornerRadius + 4, style: .continuous))
        .onTapGesture { noteFocused = true }
    }

    private func attachIcon(_ symbol: String, label: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .regular))
            .foregroundStyle(Theme.Palette.ink)
            .frame(width: 44, height: 44)
            .background(Theme.Palette.raised.opacity(0.6), in: Circle())
            .contentShape(Circle())
            .accessibilityLabel(label)
    }

    /// The estimate's page: an empty plate until it starts, then what it is
    /// reading, line by line, or why it stopped.
    private var readout: some View {
        SideBySide { wide in readout(wide: wide) }
    }

    @ViewBuilder
    private func readout(wide: Bool) -> some View {
        if wide {
            VStack(alignment: .leading, spacing: 8) {
                Text("Estimate")
                    .typeRole(.sectionLabel)
                    .foregroundStyle(Theme.Palette.ink2)
                    .padding(.horizontal, InsetGroupMetrics.rowInset)
                    .accessibilityAddTraits(.isHeader)
                Group {
                    if reading {
                        readingPanel.transition(.opacity)
                    } else {
                        waitingPanel.transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 360, alignment: .topLeading)
                .background(Theme.Palette.ground,
                            in: RoundedRectangle(cornerRadius: InsetGroup<EmptyView, EmptyView>.cornerRadius + 4, style: .continuous))
                if let failure {
                    KeyFieldNote(text: failure, failed: true)
                        .padding(.top, 8)
                        .accessibilityIdentifier("fuel-sheet-failure")
                }
            }
        } else {
            status
        }
    }

    /// Before the estimate: an empty plate, and what will land here.
    private var waitingPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            FuelPlateSpinner(size: 64, empty: true)
            Text(trimmedNote.isEmpty && photos.isEmpty ? "Your estimate lands here." : "Ready when you are.")
                .typeRole(.value)
                .foregroundStyle(Theme.Palette.ink)
                .padding(.top, 20)
            Text("Each food with its amount and where its numbers came from. You check every item before anything is logged.")
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
        .padding(24)
        .accessibilityElement(children: .combine)
    }

    /// The estimate at work, with room: a big plate, the line it is on now,
    /// and the lines it has read ticked off below it.
    private var readingPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            FuelPlateSpinner(size: 64)
            Text(lines.last ?? "Starting the estimate.")
                .typeRole(.value)
                .foregroundStyle(Theme.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .id(lines.count)
                .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                .padding(.top, 20)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(lines.dropLast().enumerated().reversed()), id: \.offset) { _, line in
                    Label {
                        Text(line).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold))
                    }
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .transition(.opacity)
                }
            }
            .padding(.top, 16)
        }
        .padding(24)
        .clipped()
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.82),
                   value: lines.count)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("fuel-reading")
    }

    private func thumbnail(_ photo: PendingChatImage) -> some View {
        Group {
            if let image = photo.image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Theme.Palette.ground
            }
        }
        .frame(width: 76, height: 76)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .topTrailing) {
            Button {
                photos.removeAll { $0.id == photo.id }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 20))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.55))
                    .frame(width: 44, height: 44, alignment: .topTrailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .offset(x: 6, y: -6)
            .accessibilityLabel("Remove photo")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Meal photo")
    }

    private var mealLens: some View { mealLens(inset: InsetGroupMetrics.rowInset, spacing: Theme.Spacing.lg) }

    /// Inset to the row text by default; flush with the page, and a little
    /// tighter, in the composer's column so the four meals fit on one line.
    private func mealLens(inset: CGFloat, spacing: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Meal")
                .typeRole(.sectionLabel)
                .foregroundStyle(Theme.Palette.ink2)
                .accessibilityAddTraits(.isHeader)
            Lens(options: FuelMeal.allCases, selection: $meal, title: \.title,
                 identifier: { "fuel-meal-\($0.rawValue)" }, spacing: spacing)
        }
        .padding(.horizontal, inset)
    }

    /// What the estimate is doing, line by line, or why it stopped.
    @ViewBuilder
    private var status: some View {
        if let failure {
            KeyFieldNote(text: failure, failed: true)
                .accessibilityIdentifier("fuel-sheet-failure")
        }
        if reading {
            readingCard
                .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
        }
    }

    /// The estimate at work: the plate mark beside what it is reading now,
    /// with the lines it has already read ticked off above.
    private var readingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(lines.dropLast().enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.Palette.ink3)
                        .frame(width: 30)
                    Text(line)
                        .typeRole(.rowNote)
                        .foregroundStyle(Theme.Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .transition(.opacity)
            }
            HStack(alignment: .center, spacing: 10) {
                FuelPlateSpinner(size: 30)
                Text(lines.last ?? "Starting the estimate.")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(lines.count)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                            removal: .opacity))
            }
            .clipped()
        }
        .padding(.horizontal, InsetGroupMetrics.rowInset)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Palette.ground,
                    in: RoundedRectangle(cornerRadius: InsetGroup<EmptyView, EmptyView>.cornerRadius, style: .continuous))
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.82),
                   value: lines.count)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("fuel-reading")
    }

    // MARK: Review

    /// Side by side: what you can change (meal, a correction) on the
    /// leading page, Coach's items on the trailing one. One column: the
    /// items first, then the correction under them.
    private func review(_ estimate: FuelEstimate) -> some View {
        SheetPages(spacing: 20, firstLines: (.pageTitle, .sectionLabel), pinsLeading: false) {
            SideBySide { wide in
                VStack(alignment: .leading, spacing: 0) {
                    head(title: estimate.place ?? "Your meal", caption: FuelCopy.reviewCaption(estimate))
                    if wide {
                        mealLens(inset: 0, spacing: Theme.Spacing.md).padding(.top, 24)
                        correctionBox.padding(.top, InsetGroupMetrics.groupGap)
                    }
                }
            }
        } trailing: {
            SideBySide { wide in
                VStack(alignment: .leading, spacing: 0) {
                    if wide {
                        Text("What Coach found")
                            .typeRole(.sectionLabel)
                            .foregroundStyle(Theme.Palette.ink2)
                            .padding(.horizontal, InsetGroupMetrics.rowInset)
                            .accessibilityAddTraits(.isHeader)
                    } else {
                        mealLens
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(estimate.items) { item in
                            FuelItemRow(item: item, quantity: quantity(item.index))
                        }
                    }
                    .padding(.top, 12)
                    .accessibilityIdentifier("fuel-review-items")
                    if !wide {
                        correctionBox.padding(.top, InsetGroupMetrics.groupGap)
                    }
                    status.padding(.top, 16)
                        .animation(.easeOut(duration: 0.25), value: reading)
                }
            }
        }
    }

    /// "Anything off?": a correction, and the link that runs the estimate
    /// again with it.
    private var correctionBox: some View {
        VStack(alignment: .leading, spacing: 0) {
            InsetGroup(title: "Anything off?") {
                TextField("Anything off?", text: $correction,
                          prompt: Text("A bigger portion, no sauce").foregroundStyle(Theme.Palette.ink2),
                          axis: .vertical)
                    .lineLimit(1 ... 6)
                    .typeRole(.value)
                    .foregroundStyle(Theme.Palette.ink)
                    .padding(.horizontal, InsetGroupMetrics.rowInset)
                    .padding(.vertical, 14)
                    .disabled(reading)
                    .accessibilityIdentifier("fuel-correction")
            }
            InkLink(title: "Estimate again") { run(correcting: correction) }
                .disabled(reading || correction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .padding(.leading, InsetGroupMetrics.rowInset)
                .padding(.top, 14)
                .accessibilityIdentifier("fuel-estimate-again")
        }
    }

    private func quantity(_ index: Int) -> Binding<Double> {
        Binding {
            estimate?.items.indices.contains(index) == true ? estimate?.items[index].quantity ?? 0 : 0
        } set: { value in
            guard estimate?.items.indices.contains(index) == true else { return }
            estimate?.items[index].quantity = value
        }
    }

    // MARK: Pieces

    /// A page's head: what it is, and what happens. Reading only.
    private func head(title: String, caption: String) -> some View {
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

    // MARK: Work

    private func run(correcting: String?) {
        guard !reading else { return }
        let fixing = correcting?.trimmingCharacters(in: .whitespacesAndNewlines)
        if fixing == nil, !canEstimate { return }
        failure = nil
        lines = []
        reading = true
        noteFocused = false
        let request = FuelService.EstimateRequest(
            photos: photos.map(\.jpegData), note: note, meal: meal, date: date, eatenAt: eatenAt,
            correction: fixing, previous: fixing == nil ? nil : estimate)
        let service = FuelService(api: api)
        running = Task { @MainActor in
            defer { reading = false }
            do {
                try await service.estimate(request) { event in
                    switch event {
                    case .reading(let line):
                        lines.append(line)
                    case .estimate(let result):
                        estimate = result
                        meal = result.meal
                        correction = ""
                        AccessibilityNotification.Announcement(FuelCopy.reviewCaption(result)).post()
                    case .failed(let reason):
                        failure = FuelCopy.failureLine(reason)
                    }
                }
            } catch {
                guard !Task.isCancelled, !APIError.isCancellation(error) else { return }
                failure = Self.message(for: error)
            }
        }
    }

    @MainActor
    private func log() async {
        guard let estimate, !saving else { return }
        saving = true
        failure = nil
        do {
            let result = try await FuelService(api: api).log(estimate, meal: meal)
            onLogged(result, estimate, meal)
        } catch {
            saving = false
            guard !APIError.isCancellation(error) else { return }
            failure = "Couldn’t log that. Your estimate is still here; try again."
        }
    }

    @MainActor
    private func addPicks(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        for item in items where photos.count < Self.maxPhotos {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            add(data)
        }
        picks = []
    }

    private func add(_ data: Data) {
        guard photos.count < Self.maxPhotos else { return }
        do {
            photos.append(try ChatImageNormalizer.normalize(data))
            failure = nil
        } catch {
            failure = (error as? LocalizedError)?.errorDescription ?? "That photo couldn’t be used."
        }
    }

    /// What a request that never reached the estimate says.
    static func message(for error: Error) -> String {
        if let rejected = error as? ChatRequestRejected {
            if let message = rejected.payload?.message ?? rejected.payload?.error, !message.isEmpty { return message }
            return "Couldn’t estimate that (\(rejected.status)). Try again."
        }
        if case APIError.network = error { return "Couldn’t reach Coach. Check your connection and try again." }
        return "Couldn’t estimate that. Try again."
    }
}

/// Reads whether the enclosing `SheetPages` sits side by side, which the
/// sheet itself can't see from outside its pages.
private struct SideBySide<Content: View>: View {
    @ViewBuilder var content: (Bool) -> Content
    @Environment(\.sheetPagesSideBySide) private var wide

    var body: some View { content(wide) }
}

/// One food in the review: its calories with the amount applied, what it is,
/// where the numbers came from, and a stepper for how many. Zero removes it.
struct FuelItemRow: View {
    let item: FuelEstimateItem
    @Binding var quantity: Double

    var body: some View {
        var shown = item
        shown.quantity = quantity
        let removed = quantity == 0
        let row = MarginRow(figure: .value(TodayCopyContext.current.number(shown.total.kcal.rounded())),
                            label: item.name, note: FuelCopy.reviewNote(shown), quiet: removed,
                            figureColor: removed ? Theme.Palette.ink3 : Theme.Palette.ink,
                            labelColor: removed ? Theme.Palette.ink2 : Theme.Palette.ink)
        let stepper = Stepper(item.name, value: $quantity, in: 0 ... max(10, item.quantity * 4), step: max(0.25, item.step))
            .labelsHidden()
            .accessibilityValue(FuelCopy.amount(quantity, unit: item.unit) ?? (removed ? "Removed" : "1"))
            .accessibilityIdentifier("fuel-item-\(item.index)-stepper")
        // Beside the words when they fit on their lines; under them, at the
        // trailing edge, in a narrow column so the name isn't squeezed to a
        // word a line.
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) { row; stepper }
            VStack(alignment: .trailing, spacing: 6) {
                row
                stepper
            }
            .padding(.bottom, 10)
        }
        .accessibilityIdentifier("fuel-item-\(item.index)")
    }
}

/// The system camera, for one photo of a meal.
struct CameraPicker: UIViewControllerRepresentable {
    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    let onPhoto: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPhoto: onPhoto, dismiss: { dismiss() }) }

    @MainActor
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onPhoto: (Data) -> Void
        let dismiss: () -> Void

        init(onPhoto: @escaping (Data) -> Void, dismiss: @escaping () -> Void) {
            self.onPhoto = onPhoto
            self.dismiss = dismiss
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.9) {
                onPhoto(data)
            }
            dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { dismiss() }
    }
}
