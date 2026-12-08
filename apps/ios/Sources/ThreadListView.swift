import SwiftUI

/// The thread list: the day in the margin, the title beside it and one line of
/// what was said last. The open thread has the "here" dot. No rules, no boxes.
struct ThreadListView: View {
    @Binding var selection: CoachSelection?
    /// The thread shown beside the list on a regular width; nil when the
    /// list is the whole screen.
    var highlightedThreadId: Int?
    /// True when the list is a pane beside the conversation. A split view's
    /// sidebar always reports a compact size class, so the parent decides.
    var isPane = false
    /// Fixed threads for previews and rendering tests; skips the network.
    var previewThreads: [ChatThread]? = nil
    /// The clock the day figures are read against; tests and renders pin it.
    var now: Date? = nil

    @Environment(\.api) private var api
    @Environment(\.chatInFlight) private var inFlight
    @Environment(\.foldGeometry) private var fold
    @Environment(\.paneGeometry) private var pane
    @State private var deletingThread: ChatThread?
    @State private var deleteError: String?
    @State private var isDeleting = false
    @State private var titleRefreshTask: Task<Void, Never>?
    @State private var threads: [ChatThread] = []
    @State private var phase: Phase = .loading
    @State private var lastLoaded: Date?
    @State private var query = ""

    enum Phase {
        case loading
        case loaded
        case error(String)
    }

    private var insets: CoachInsets { CoachInsets.list(pane: pane, hinge: fold.hinge) }
    private var titleTop: CGFloat { pane?.titleTop ?? 22 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Coach")
                .typeRole(.pageTitle)
                .foregroundStyle(Theme.Palette.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.leading, insets.leading)
                .padding(.top, titleTop)
                .padding(.bottom, 14)
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.Palette.canvas)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // On a regular width New chat lives on the conversation's
            // toolbar, which iPhone Duo places on the side rail.
            if !isPane {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        selection = .new(id: UUID(), draft: nil)
                    } label: {
                        Label("New chat", systemImage: "square.and.pencil")
                    }
                    .tint(Theme.Palette.ink)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .chatThreadListChanged)) { _ in
            titleRefreshTask?.cancel()
            titleRefreshTask = Task {
                await load()
                // Coalesce title refreshes instead of retaining a task per turn.
                try? await Task.sleep(for: .seconds(6))
                guard !Task.isCancelled else { return }
                await load()
            }
        }
        .onDisappear { titleRefreshTask?.cancel() }
        .confirmationDialog("Delete conversation?", isPresented: Binding(
            get: { deletingThread != nil },
            set: { if !$0 { deletingThread = nil } }
        ), titleVisibility: .visible) {
            if let thread = deletingThread {
                Button("Delete conversation", role: .destructive) {
                    Task { await delete(thread) }
                }
            }
        } message: {
            Text("This permanently removes the conversation and its messages.")
        }
        .alert("Couldn’t delete conversation", isPresented: Binding(
            get: { deleteError != nil }, set: { if !$0 { deleteError = nil } }
        )) { Button("OK") { deleteError = nil } } message: { Text(deleteError ?? "") }
        .task {
            if let previewThreads {
                threads = previewThreads
                phase = .loaded
            } else if let lastLoaded, case .loaded = phase, Date().timeIntervalSince(lastLoaded) < 60 {
                // Back on the tab a moment later: the list is current (new and
                // renamed threads announce themselves), so don't refetch it.
            } else {
                await load()
            }
        }
        .refreshable { await load() }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading where threads.isEmpty:
            // The rows are on their way: the title and nothing shaped like a row.
            Color.clear
                .accessibilityLabel("Loading conversations")
        case .error(let message) where threads.isEmpty:
            VStack(alignment: .leading, spacing: 4) {
                Text("Couldn’t load conversations.")
                    .typeRole(.rowLabel)
                    .foregroundStyle(Theme.Palette.ink)
                Text(message)
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                InkTextButton("Retry") { Task { await load() } }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, insets.leading)
            .padding(.trailing, insets.trailing)
        default:
            if threads.isEmpty {
                emptyState
            } else {
                searchField
                results
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            TextField("Search conversations", text: $query,
                      prompt: Text("Search conversations").foregroundColor(Theme.Palette.ink2))
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink)
                .tint(Theme.Palette.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier("thread-search")
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.Palette.ink3)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .frame(minHeight: 44)
        .padding(.leading, insets.leading)
        .padding(.trailing, insets.trailing)
    }

    @ViewBuilder
    private var results: some View {
        let visible = ThreadListLogic.filter(threads, query: query)
        if visible.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("No matches")
                    .typeRole(.rowLabel)
                    .foregroundStyle(Theme.Palette.ink)
                Text("No conversation title or preview contains “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”.")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, insets.leading)
            .padding(.trailing, insets.trailing)
            .padding(.top, 12)
            Spacer(minLength: 0)
        } else {
            let items = ThreadDays.items(visible, now: now ?? .now)
            List {
                ForEach(items) { item in
                    row(item)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 0)
        }
    }

    private func row(_ item: ThreadDays.Item) -> some View {
        let thread = item.thread
        let isSelected = thread.id == highlightedThreadId
        let state = ThreadListLogic.rowState(for: thread.id, inFlight: inFlight.inFlight)
        let locked = isDeleting || state != .idle
        return Button {
            // Re-picking the conversation already on screen must not rebuild
            // it: a new chat mid-stream would lose its live reply.
            guard !isSelected else { return }
            selection = .thread(id: thread.id, title: thread.title)
        } label: {
            ThreadRow(thread: thread, state: state, day: item.day, now: now ?? .now)
                .overlay(alignment: .topLeading) {
                    if isSelected {
                        // The "here" dot hangs in the margin, level with the figure.
                        Circle()
                            .fill(Theme.Palette.ink)
                            .frame(width: 8, height: 8)
                            .offset(x: -18, y: 16)
                            .accessibilityHidden(true)
                    }
                }
        }
        .buttonStyle(MarginRowButtonStyle())
        .listRowInsets(EdgeInsets(top: 0, leading: insets.leading, bottom: 0, trailing: insets.trailing))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !locked {
                Button(role: .destructive) {
                    deletingThread = thread
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
        .contextMenu {
            Button("Delete conversation", systemImage: "trash", role: .destructive) {
                deletingThread = thread
            }
            .disabled(locked)
        }
        .accessibilityAction(named: "Delete conversation") {
            guard !locked else { return }
            deletingThread = thread
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("No conversations yet")
                .typeRole(.rowLabel)
                .foregroundStyle(Theme.Palette.ink)
            Text("Coach reads your recovery, sleep and training before it answers.")
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
            InkCapsule(title: "New chat") {
                selection = .new(id: UUID(), draft: nil)
            }
            .padding(.top, 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, insets.leading)
        .padding(.trailing, insets.trailing)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @MainActor
    private func delete(_ thread: ChatThread) async {
        guard !isDeleting, inFlight.inFlight[thread.id] == nil else { return }
        isDeleting = true
        defer { isDeleting = false; deletingThread = nil }
        do {
            let _: APIEmptyResponse = try await api.delete("/api/threads/\(thread.id)")
            threads.removeAll { $0.id == thread.id }
            if case .thread(let id, _) = selection, id == thread.id {
                selection = nil
            } else if highlightedThreadId == thread.id {
                selection = nil
            }
        } catch {
            deleteError = "Your conversation is still here. Check your connection and try again."
        }
    }

    @MainActor
    private func load() async {
        guard previewThreads == nil else { return }
        do {
            threads = try await ChatService(api: api).listThreads()
            phase = .loaded
            lastLoaded = Date()
        } catch is CancellationError {
            return
        } catch APIError.unauthorized {
            phase = .error("Session expired. Sign in again.")
        } catch APIError.network(let err) {
            if (err as NSError).code == NSURLErrorCancelled { return }
            phase = .error("Network error: \(err.localizedDescription)")
        } catch APIError.serverError(let code) {
            phase = .error("Server error (\(code))")
        } catch {
            phase = .error("Could not load threads")
        }
    }
}

/// Pure list logic, kept apart from the view so it can be unit tested.
enum ThreadListLogic {
    enum RowState: Equatable {
        case idle
        /// A reply is in flight; `question` is the pending message, if known.
        case replying(question: String?)
    }

    static func rowState(for threadId: Int, inFlight: [Int: ChatInFlightTurn]) -> RowState {
        guard let turn = inFlight[threadId] else { return .idle }
        let question = turn.pendingText?.trimmingCharacters(in: .whitespacesAndNewlines)
        return .replying(question: (question?.isEmpty == false) ? question : nil)
    }

    /// Case- and diacritic-insensitive match on title or preview. An empty
    /// query keeps every thread.
    static func filter(_ threads: [ChatThread], query: String) -> [ChatThread] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return threads }
        return threads.filter { thread in
            thread.displayTitle.localizedStandardContains(needle)
                || (thread.lastPreview.map(MarkdownView.plain)?.localizedStandardContains(needle) ?? false)
        }
    }
}

/// Threads newest first, each tagged with the day figure it carries: the first
/// thread of a calendar day shows the day in the margin, the rest of that day
/// leave it blank.
enum ThreadDays {
    struct Item: Identifiable {
        let thread: ChatThread
        /// The margin figure ("7", "Mon"); nil on every thread after the first of its day.
        let day: DayFigure?
        var id: Int { thread.id }
    }

    struct DayFigure: Equatable {
        /// The day of the month ("7").
        let number: String
        /// The weekday ("Mon") within the last week, else the month ("Nov").
        let unit: String
    }

    static func items(_ threads: [ChatThread], now: Date = .now, calendar: Calendar = .current,
                      locale: Locale = .current) -> [Item] {
        let sorted = threads.sorted { $0.updatedAt > $1.updatedAt }
        var previous: Date?
        return sorted.map { thread in
            defer { previous = thread.updatedAt }
            if let previous, calendar.isDate(previous, inSameDayAs: thread.updatedAt) {
                return Item(thread: thread, day: nil)
            }
            return Item(thread: thread, day: figure(thread.updatedAt, now: now, calendar: calendar, locale: locale))
        }
    }

    /// "7 Mon" for today and the six days before it; "29 Nov" for anything older.
    static func figure(_ date: Date, now: Date = .now, calendar: Calendar = .current,
                       locale: Locale = .current) -> DayFigure {
        let start = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: start, to: today).day ?? 0
        let format = DateFormatter()
        format.locale = locale
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        let number = String(calendar.component(.day, from: date))
        format.setLocalizedDateFormatFromTemplate(days < 7 && days >= 0 ? "EEE" : "MMM")
        return DayFigure(number: number, unit: format.string(from: date))
    }
}

private struct ThreadRow: View {
    let thread: ChatThread
    let state: ThreadListLogic.RowState
    var day: ThreadDays.DayFigure?
    var now: Date = .now

    /// What the second line says: the question while a reply is in flight, the
    /// last thing said, or the time of the last message.
    private var note: String {
        if case .replying(let question) = state {
            return question.map { "Replying: \($0)" } ?? "Replying…"
        }
        if let preview = thread.lastPreview.map(MarkdownView.plain), !preview.isEmpty { return preview }
        return Self.timestamp(thread.updatedAt, now: now)
    }

    var body: some View {
        // A title may take two lines, so the gap between threads is 16 pt
        // under every row rather than a fixed row height.
        MarginRow(
            figure: day.map { .value($0.number, unit: $0.unit) } ?? .value(""),
            label: thread.displayTitle, note: note, noteLineLimit: 1,
            labelLineLimit: 2, minHeightOverride: 0)
            .padding(.bottom, 16)
    }

    static func timestamp(_ date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) || calendar.isDateInYesterday(date) {
            return date.formatted(.dateTime.hour().minute())
        }
        if let days = calendar.dateComponents([.day], from: date, to: now).day, days < 7 {
            return date.formatted(.dateTime.weekday(.abbreviated))
        }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

#Preview {
    NavigationStack { ThreadListView(selection: .constant(nil)) }
}
