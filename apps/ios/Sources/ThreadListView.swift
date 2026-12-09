import SwiftUI

/// The thread list: the day stacked in a narrow margin column, the title beside
/// it and one line of what was said last. The open thread has the "here" dot.
/// No rules, no boxes.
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
    /// A bar (the tab bar) sits along the bottom edge, so the pinned capsule
    /// only needs to clear it, not the pane's bottom margin.
    @State private var hasBottomBar = false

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
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if pinsNewChat { newChatSlot }
        }
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.safeAreaInsets.bottom >= ChatLayoutRules.bottomBarMinimumInset
        } action: { hasBottomBar = $0 }
        .trackScreen("coach.list", tab: "coach")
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

    /// Whether "New chat" is pinned at the foot of the list: always held
    /// portrait, where the list is the whole wide pane and the lower page would
    /// otherwise be empty, and on any pose when there are no conversations.
    private var pinsNewChat: Bool {
        if pane?.pose == .portrait { return true }
        if case .loaded = phase, threads.isEmpty { return true }
        return false
    }

    /// The design's capsule slot: the capsule and the link line it reserves end
    /// 32 pt above the pane bottom, or the capsule sits 16 pt above a tab bar.
    private var newChatSlot: some View {
        InkCapsule(title: "New chat") {
            selection = .new(id: UUID(), draft: nil)
        }
        .accessibilityIdentifier("thread-list-new-chat")
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, insets.leading)
        .padding(.trailing, insets.trailing)
        .padding(.top, 12)
        .padding(.bottom, ThreadListLogic.capsuleBottomPadding(hasBottomBar: hasBottomBar))
        .background(Theme.Palette.canvas)
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading where threads.isEmpty:
            // The rows are on their way: one quiet line if the load is slow.
            CoachLoadingNote(text: "Loading conversations…")
                .padding(.leading, insets.leading)
                .padding(.trailing, insets.trailing)
                .padding(.top, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
            ThreadRow(thread: thread, state: state, day: item.day, isSelected: isSelected,
                      showsTime: pane?.pose == .portrait, now: now ?? .now)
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
            // "New chat" is pinned at the foot of the pane (`newChatSlot`).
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
    /// Words of the preview VoiceOver reads; the full answer stays in the conversation.
    static let accessibilityPreviewWords = 18

    /// "Good to day to run?, December 9, 4:27 PM. How much faster am I…":
    /// the title, when, and the start of the preview, never a whole report.
    static func accessibilityLabel(title: String, updatedAt: Date, preview: String?, now: Date = .now) -> String {
        let when = updatedAt.formatted(Calendar.current.isDate(updatedAt, equalTo: now, toGranularity: .year)
            ? .dateTime.month(.wide).day().hour().minute()
            : .dateTime.month(.wide).day().year().hour().minute())
        var label = "\(title), \(when)."
        if let short = shortPreview(preview) { label += " \(short)" }
        return label
    }

    /// The first words of a preview on one line, with an ellipsis when cut.
    static func shortPreview(_ preview: String?, words limit: Int = accessibilityPreviewWords) -> String? {
        let words = (preview ?? "").split(whereSeparator: { $0.isWhitespace })
        guard !words.isEmpty else { return nil }
        let head = words.prefix(limit).joined(separator: " ")
        return words.count > limit ? head + "…" : head
    }

    enum RowState: Equatable {
        case idle
        /// A reply is in flight; `question` is the pending message, if known.
        case replying(question: String?)
    }

    /// Space under the pinned "New chat" capsule: 16 pt above a tab bar, or the
    /// design's slot (its 14 pt and link line, then 32 pt) beside a rail.
    static func capsuleBottomPadding(hasBottomBar: Bool) -> CGFloat {
        hasBottomBar ? 16 : PaneGeometry.capsuleBottomInset + PaneGeometry.actionsHeight - 50
    }

    /// The quiet trailing time on a wide row: minutes or hours ago today, else
    /// the time of day (the margin already carries the date).
    static func relativeTime(_ date: Date, now: Date = .now, calendar: Calendar = .current,
                             locale: Locale = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds >= 0, calendar.isDate(date, inSameDayAs: now) {
            let minutes = Int(seconds / 60)
            if minutes < 1 { return "Now" }
            if minutes < 60 { return "\(minutes) min ago" }
            return "\(minutes / 60) h ago"
        }
        let format = DateFormatter()
        format.locale = locale
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.setLocalizedDateFormatFromTemplate("jmm")
        return format.string(from: date)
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

/// The date column of the thread list: 48 pt wide, the day number over its
/// weekday or month, both centered, so one- and two-digit days line up.
enum ThreadDateColumn {
    static let width: CGFloat = 48
    /// Between the date column and the title.
    static let gap: CGFloat = 14
    /// Where the "here" dot's center sits, left of the row's text edge.
    static let dotOffset: CGFloat = -18
}

private extension VerticalAlignment {
    /// The top of the capitals: the day number's and the title's line up here.
    private enum CapTop: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d[.top] }
    }
    static let threadCapTop = VerticalAlignment(CapTop.self)
}

private struct ThreadRow: View {
    let thread: ChatThread
    let state: ThreadListLogic.RowState
    var day: ThreadDays.DayFigure?
    var isSelected = false
    /// A wide pane (portrait) adds the time on the trailing edge.
    var showsTime = false
    var now: Date = .now

    @ScaledMetric(relativeTo: .title3) private var daySize: CGFloat = 21
    @ScaledMetric(relativeTo: .caption) private var unitSize: CGFloat = 11.5
    @ScaledMetric(relativeTo: .body) private var titleSize: CGFloat = 17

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
        HStack(alignment: .threadCapTop, spacing: ThreadDateColumn.gap) {
            dateBlock
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(thread.displayTitle)
                        .typeRole(.rowLabel)
                        .foregroundStyle(Theme.Palette.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .alignmentGuide(.threadCapTop) { $0[.firstTextBaseline] - Self.capHeight(titleSize) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if showsTime {
                        Text(ThreadListLogic.relativeTime(thread.updatedAt, now: now))
                            .typeRole(.chartLabel)
                            .foregroundStyle(Theme.Palette.ink2)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                Text(note)
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(.bottom, 16)
        .contentShape(Rectangle())
        // Combined children would read the whole last answer, which can be
        // thousands of words; the row says its title, date and a short preview.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        let preview: String?
        if case .replying = state { preview = note } else { preview = thread.lastPreview.map(MarkdownView.plain) }
        return ThreadListLogic.accessibilityLabel(title: thread.displayTitle, updatedAt: thread.updatedAt,
                                                  preview: preview, now: now)
    }

    /// The day number, its cap height level with the title's, and the
    /// weekday or month centered under it. Later threads of a day leave both
    /// blank but keep the column.
    private var dateBlock: some View {
        VStack(alignment: .center, spacing: 0) {
            Text(day?.number ?? " ")
                .font(.system(size: daySize, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(Theme.Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: ThreadDateColumn.width)
                .alignmentGuide(.threadCapTop) { $0[.firstTextBaseline] - Self.capHeight(daySize) }
                .overlay(alignment: .leading) {
                    if isSelected {
                        // The "here" dot hangs in the margin, level with the day.
                        Circle()
                            .fill(Theme.Palette.ink)
                            .frame(width: 8, height: 8)
                            .offset(x: ThreadDateColumn.dotOffset - 4)
                            .accessibilityHidden(true)
                    }
                }
            Text(day?.unit ?? " ")
                .font(.system(size: unitSize, weight: .medium))
                .foregroundStyle(Theme.Palette.ink2)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(width: ThreadDateColumn.width)
        .accessibilityHidden(day == nil)
    }

    private static func capHeight(_ size: CGFloat) -> CGFloat {
        UIFont.systemFont(ofSize: size).capHeight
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
