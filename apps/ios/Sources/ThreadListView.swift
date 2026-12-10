import SwiftUI

/// The thread list: a search field, "New chat", then the conversations under
/// quiet day headings ("Today", "Yesterday", "Previous 7 days"), each a title
/// and one line of what was said last. The open conversation is highlighted,
/// and Settings sits at the foot. It is the sidebar beside the conversation on
/// a regular width and the drawer under it on a compact one.
struct ThreadListView: View {
    @Binding var selection: CoachSelection?
    /// The conversation on screen, highlighted in the list.
    var highlightedThreadId: Int?
    /// True when the list is a sidebar beside the conversation.
    var isPane = false
    /// Fixed threads for previews and rendering tests; skips the network.
    var previewThreads: [ChatThread]? = nil
    /// The clock the day headings are read against; tests and renders pin it.
    var now: Date? = nil
    /// A conversation was tapped, including the one already open: the
    /// container brings the conversation forward (closes the drawer).
    var onPick: () -> Void = {}
    /// Starts a new chat; the row is left out when nil.
    var onNewChat: (() -> Void)? = nil
    /// Opens Settings; the row is left out when nil.
    var onOpenSettings: (() -> Void)? = nil
    /// The system bars are on iPhone Duo's side rail, as the Coach shell
    /// measured it: the bottom inset holds no home indicator, so the
    /// Settings foot goes down to the composer's level.
    var besideRail = false

    @Environment(\.api) private var api
    @Environment(\.chatInFlight) private var inFlight
    @Environment(\.chatTranscripts) private var transcripts
    @Environment(\.coachSidebarShown) private var isShown
    @Environment(\.coachSidebarMounted) private var isMounted
    @Environment(\.foldGeometry) private var fold
    @Environment(\.paneGeometry) private var pane
    @State private var deletingThread: ChatThread?
    @State private var deleteError: String?
    @State private var isDeleting = false
    @State private var titleRefreshTask: Task<Void, Never>?
    @State private var prefetchTask: Task<Void, Never>?
    @State private var threads: [ChatThread] = []
    /// Each thread's preview as plain text, worked out once per load rather
    /// than on every redraw and keystroke.
    @State private var previews: [Int: String] = [:]
    @State private var phase: Phase = .loading
    @State private var lastLoaded: Date?
    @State private var query = ""
    @State private var width: CGFloat = 0
    @FocusState private var searchFocused: Bool

    enum Phase {
        case loading
        case loaded
        case error(String)
    }

    /// How long a loaded list is trusted before coming back into view reloads it.
    private static let freshFor: TimeInterval = 60
    /// Rows fade out over this much above the foot: more than a line of
    /// preview, so no line is cut through its letters.
    private static let footFade: CGFloat = 32
    /// The width of the search field's clear button, kept free of typed text.
    private static let clearReach: CGFloat = 40
    /// The column the search, New chat and Settings symbols sit in, each on
    /// the text edge, so the three labels share one edge too.
    @ScaledMetric(relativeTo: .body) private var symbolColumn: CGFloat = 24

    private var edges: ThreadListEdges {
        ThreadListEdges.resolve(pose: isPane ? pane?.pose : nil, width: width, hinge: isPane ? fold.hinge : nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Put away (a closed drawer, a hidden sidebar) the list is not
            // built at all, so nothing of it is left for VoiceOver to find.
            if isMounted {
                if showsSearch { searchField }
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Not while searching: the keyboard would lift it over the results.
            if let onOpenSettings, isMounted, !searchFocused { settingsRow(onOpenSettings) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .ignoresSafeArea(.container, edges: besideRail ? .bottom : [])
        .trackScreen("coach.list", tab: "coach")
        .background(Theme.Palette.canvas)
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
        .onDisappear {
            titleRefreshTask?.cancel()
            prefetchTask?.cancel()
        }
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
                show(previewThreads)
                phase = .loaded
            } else if !isFresh {
                await load()
            }
        }
        .onAppear {
            // The sidebar and the drawer are two views: the one coming into
            // use as the device opens or closes starts from what the other
            // had loaded rather than from nothing.
            guard previewThreads == nil, threads.isEmpty, let remembered = transcripts?.threadList else { return }
            show(remembered.threads)
            phase = .loaded
            lastLoaded = remembered.loadedAt
        }
        .onChange(of: isShown) { _, shown in
            if shown {
                // Back in view a while later (the drawer opened): catch up.
                if previewThreads == nil, !isFresh { Task { await load() } }
            } else {
                searchFocused = false
                // A drawer put away mid-search comes back whole.
                if !isPane { query = "" }
            }
        }
        .refreshable { await load() }
    }

    /// Loaded a moment ago: new and renamed threads announce themselves, so
    /// the list is current and is not refetched.
    private var isFresh: Bool {
        guard case .loaded = phase, let lastLoaded else { return false }
        return Date().timeIntervalSince(lastLoaded) < Self.freshFor
    }

    private var showsSearch: Bool { !threads.isEmpty }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading where threads.isEmpty:
            // The rows are on their way: one quiet line if the load is slow.
            notice {
                CoachLoadingNote(text: "Loading conversations…")
                    .padding(.top, 8)
            }
        case .error(let message) where threads.isEmpty:
            notice {
                Text("Couldn’t load conversations.")
                    .typeRole(.rowLabel)
                    .foregroundStyle(Theme.Palette.ink)
                Text(message)
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                InkTextButton("Retry") { Task { await load() } }
            }
        default:
            results
        }
    }

    /// A message in place of the rows, on the list's text edges, under "New chat".
    private func notice<Message: View>(@ViewBuilder _ message: () -> Message) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let onNewChat {
                newChatRow(onNewChat)
                    .padding(.leading, edges.leading)
                    .padding(.trailing, edges.trailing)
            }
            VStack(alignment: .leading, spacing: 4, content: message)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, edges.leading)
                .padding(.trailing, edges.trailing)
                .padding(.top, 12)
        }
        .padding(.top, showsSearch ? 0 : ThreadListEdges.top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var searchField: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .typeRole(.rowNote)
                .fontWeight(.medium)
                .foregroundStyle(Theme.Palette.ink2)
                .frame(width: symbolColumn, alignment: .leading)
                .accessibilityHidden(true)
            TextField("Search", text: $query, prompt: Text("Search").foregroundColor(Theme.Palette.ink2))
                .typeRole(.value)
                .foregroundStyle(Theme.Palette.ink)
                .tint(Theme.Palette.ink)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($searchFocused)
                .accessibilityLabel("Search conversations")
                .accessibilityIdentifier("thread-search")
        }
        .padding(.leading, ThreadListEdges.rowBleed)
        .padding(.trailing, query.isEmpty ? ThreadListEdges.rowBleed : Self.clearReach)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .background(Theme.Palette.ground, in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { searchFocused = true }
        // Laid over the field, so showing it never changes the field's height.
        .overlay(alignment: .trailing) {
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .typeRole(.rowNote)
                        .foregroundStyle(Theme.Palette.ink2)
                        .frame(width: Self.clearReach)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, edges.leading - ThreadListEdges.rowBleed)
        .padding(.trailing, edges.trailing - ThreadListEdges.rowBleed)
        .padding(.top, ThreadListEdges.top)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var results: some View {
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let visible = ThreadListLogic.filter(threads, query: query, previews: previews)
        if threads.isEmpty {
            notice {
                Text("No conversations yet")
                    .typeRole(.rowLabel)
                    .foregroundStyle(Theme.Palette.ink)
                Text("Coach reads your recovery, sleep and training before it answers.")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else if visible.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("No matches")
                    .typeRole(.rowLabel)
                    .foregroundStyle(Theme.Palette.ink)
                Text("No conversation title or preview contains “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”.")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.leading, edges.leading)
            .padding(.trailing, edges.trailing)
            .padding(.top, 12)
        } else {
            let sections = ThreadSections.sections(visible, now: now ?? .now)
            List {
                if let onNewChat, !searching {
                    newChatRow(onNewChat)
                        .listRowInsets(rowInsets)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                ForEach(sections) { section in
                    Text(section.bucket.title)
                        .typeRole(.chartLabel)
                        .foregroundStyle(Theme.Palette.ink2)
                        .padding(.top, 18)
                        .padding(.bottom, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                        .listRowInsets(rowInsets)
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    ForEach(section.threads) { thread in
                        row(thread)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            // A scroll puts the keyboard away in one motion. Interactive dismissal
            // tracked the finger and, on the open Duo's split keyboard, could be
            // left resting partway when the drag ended (George, 2026-12-10).
            .scrollDismissesKeyboard(.immediately)
            .environment(\.defaultMinListRowHeight, 0)
            .contentMargins(.bottom, Self.footFade - 8, for: .scrollContent)
        }
    }

    private var rowInsets: EdgeInsets {
        EdgeInsets(top: 0, leading: edges.leading, bottom: 0, trailing: edges.trailing)
    }

    private func newChatRow(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "square.and.pencil")
                    .typeRole(.value)
                    .fontWeight(.medium)
                    .frame(width: symbolColumn, alignment: .leading)
                    .accessibilityHidden(true)
                Text("New chat")
                    .typeRole(.value)
                    .lineLimit(1)
            }
            .foregroundStyle(Theme.Palette.ink)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(MarginRowButtonStyle())
        .accessibilityIdentifier("thread-list-new-chat")
    }

    private func settingsRow(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "gearshape")
                    .typeRole(.value)
                    .fontWeight(.medium)
                    .frame(width: symbolColumn, alignment: .leading)
                    .accessibilityHidden(true)
                Text("Settings")
                    .typeRole(.value)
                    .lineLimit(1)
            }
            .foregroundStyle(Theme.Palette.ink)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(MarginRowButtonStyle())
        .accessibilityIdentifier("coach-sidebar-settings")
        .padding(.leading, edges.leading)
        .padding(.trailing, edges.trailing)
        .padding(.top, 4)
        .padding(.bottom, settingsBottomInset)
        .background(Theme.Palette.canvas.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) {
            // Rows scroll out under the foot through a short fade, not a rule.
            LinearGradient(colors: [Theme.Palette.canvas.opacity(0), Theme.Palette.canvas],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: Self.footFade)
                .offset(y: -Self.footFade)
                .allowsHitTesting(false)
        }
    }

    /// Beside the rail the Settings foot ends as far above the display's
    /// bottom as the conversation's composer does (`ChatView.composerBottomInset`),
    /// so both panes end on one line. Elsewhere the home indicator's inset
    /// is kept and 8 pt is enough.
    private var settingsBottomInset: CGFloat {
        guard besideRail else { return 8 }
        return pane?.pose == .folded || !isPane ? PaneGeometry.foldedInset : PaneGeometry.capsuleBottomInset
    }

    private func row(_ thread: ChatThread) -> some View {
        let isSelected = thread.id == highlightedThreadId
        let state = ThreadListLogic.rowState(for: thread.id, inFlight: inFlight.inFlight)
        let locked = isDeleting || state != .idle
        return Button {
            onPick()
            // Re-picking the conversation already on screen must not rebuild
            // it: a new chat mid-stream would lose its live reply.
            guard !isSelected else { return }
            ThreadSwitchTrace.begin(thread: thread.id)
            selection = .thread(id: thread.id, title: thread.title)
        } label: {
            ThreadRow(thread: thread, preview: previews[thread.id], state: state, now: now ?? .now)
        }
        .buttonStyle(MarginRowButtonStyle())
        .listRowInsets(rowInsets)
        .listRowSeparator(.hidden)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isSelected ? Theme.Palette.ground : Color.clear)
                .padding(.leading, edges.leading - ThreadListEdges.rowBleed)
                .padding(.trailing, edges.trailing - ThreadListEdges.rowBleed)
                .padding(.vertical, 1)
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !locked {
                Button(role: .destructive) {
                    deletingThread = thread
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                // The app's tint is ink, which would draw this as a pale
                // capsule with a white glyph.
                .tint(.red)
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

    @MainActor
    private func delete(_ thread: ChatThread) async {
        guard !isDeleting, inFlight.inFlight[thread.id] == nil else { return }
        isDeleting = true
        defer { isDeleting = false; deletingThread = nil }
        do {
            let _: APIEmptyResponse = try await api.delete("/api/threads/\(thread.id)")
            transcripts?.remove(thread.id)
            show(threads.filter { $0.id != thread.id })
            transcripts?.remember(threads, loadedAt: lastLoaded ?? .now)
            if case .thread(let id, _) = selection, id == thread.id {
                selection = nil
            } else if highlightedThreadId == thread.id {
                selection = nil
            }
        } catch {
            deleteError = "Your conversation is still here. Check your connection and try again."
        }
    }

    private func show(_ loaded: [ChatThread]) {
        threads = loaded
        previews = ThreadListLogic.previews(loaded)
    }

    @MainActor
    private func load() async {
        guard previewThreads == nil else { return }
        do {
            let loaded = try await ChatService(api: api).listThreads()
            show(loaded)
            phase = .loaded
            lastLoaded = Date()
            transcripts?.remember(loaded, loadedAt: lastLoaded ?? .now)
            prefetchTask?.cancel()
            prefetchTask = Task(priority: .utility) { [transcripts, api] in
                await transcripts?.prefetch(loaded, api: api)
            }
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

/// The list's horizontal edges. Text sits on `leading` and `trailing`; the
/// search field and a row's highlight reach `rowBleed` further out on each
/// side, so their rounded ends hang in the margin and the words stay aligned.
struct ThreadListEdges: Equatable {
    var leading: CGFloat
    var trailing: CGFloat

    /// How far the search field and the highlight extend past the text edges.
    static let rowBleed: CGFloat = 12
    /// Space above the first element.
    static let top: CGFloat = 12

    /// Beside the fold (a sidebar on the inner display, landscape) text starts
    /// on the left page's edge and, when the sidebar ends in the fold band,
    /// stops a page gap before the band. Everywhere else both edges are the
    /// folded inset.
    static func resolve(pose: PaneGeometry.Pose?, width: CGFloat, hinge: ClosedRange<CGFloat>?) -> ThreadListEdges {
        let leading = pose == .landscape ? PaneGeometry.landscapeLeading : PaneGeometry.foldedInset
        let fold = CoachSidebarLayout.listTrailingInset(listWidth: width, hinge: hinge)
        return ThreadListEdges(leading: leading, trailing: PaneGeometry.foldedInset + fold)
    }
}

/// Pure list logic, kept apart from the view so it can be unit tested.
enum ThreadListLogic {
    /// Words of the preview VoiceOver reads; the full answer stays in the conversation.
    static let accessibilityPreviewWords = 18
    /// A preview is one line: this much of the last message is plenty.
    static let previewCharacters = 240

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

    static func rowState(for threadId: Int, inFlight: [Int: ChatInFlightTurn]) -> RowState {
        guard let turn = inFlight[threadId] else { return .idle }
        let question = turn.pendingText?.trimmingCharacters(in: .whitespacesAndNewlines)
        return .replying(question: (question?.isEmpty == false) ? question : nil)
    }

    /// The start of a message as one plain line: headings, list and quote
    /// markers, emphasis, code ticks and link targets removed, tables and
    /// code fences skipped. Plain string work on the first few hundred
    /// characters, so a list of previews costs nothing to prepare.
    static func plainPreview(_ markdown: String?, limit: Int = previewCharacters) -> String? {
        guard let markdown else { return nil }
        var line = ""
        for raw in markdown.prefix(limit * 4).split(whereSeparator: \.isNewline) {
            var text = raw.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("|") || text.hasPrefix("```") { continue }
            while let first = text.first, first == "#" || first == ">" { text.removeFirst() }
            for marker in ["- ", "* ", "+ "] where text.hasPrefix(marker) { text.removeFirst(marker.count) }
            text = text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            line += line.isEmpty ? text : " " + text
            if line.count >= limit { break }
        }
        line = line.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        line = line.replacingOccurrences(of: #"\*\*|__|~~|`"#, with: "", options: .regularExpression)
        line = line.replacingOccurrences(
            of: #"(?<![\w*_])[*_](?=\S)|(?<=\S)[*_](?![\w*_])"#, with: "", options: .regularExpression)
        return line.isEmpty ? nil : line
    }

    /// Every thread's plain preview, by thread id.
    static func previews(_ threads: [ChatThread]) -> [Int: String] {
        var result: [Int: String] = [:]
        for thread in threads {
            if let preview = plainPreview(thread.lastPreview) { result[thread.id] = preview }
        }
        return result
    }

    /// Case- and diacritic-insensitive match on title or preview. An empty
    /// query keeps every thread. `previews` saves working the plain previews
    /// out again on each keystroke.
    static func filter(_ threads: [ChatThread], query: String, previews: [Int: String]? = nil) -> [ChatThread] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return threads }
        return threads.filter { thread in
            if thread.displayTitle.localizedStandardContains(needle) { return true }
            let preview = previews.map { $0[thread.id] } ?? plainPreview(thread.lastPreview)
            return preview?.localizedStandardContains(needle) ?? false
        }
    }
}

/// Threads newest first under the day headings a conversation list uses.
enum ThreadSections {
    enum Bucket: Int, CaseIterable, Comparable {
        case today, yesterday, previousWeek, previousMonth, older

        var title: String {
            switch self {
            case .today: "Today"
            case .yesterday: "Yesterday"
            case .previousWeek: "Previous 7 days"
            case .previousMonth: "Previous 30 days"
            case .older: "Older"
            }
        }

        static func < (lhs: Bucket, rhs: Bucket) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    struct Section: Identifiable, Equatable {
        let bucket: Bucket
        let threads: [ChatThread]
        var id: Bucket { bucket }
    }

    /// Which heading a conversation last updated at `date` sits under, by
    /// calendar days before `now`: 0 is today (as is a clock that runs ahead),
    /// 1 yesterday, 2 to 7 the previous 7 days, 8 to 30 the previous 30.
    static func bucket(for date: Date, now: Date = .now, calendar: Calendar = .current) -> Bucket {
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return .today
        case 1: return .yesterday
        case 2 ... 7: return .previousWeek
        case 8 ... 30: return .previousMonth
        default: return .older
        }
    }

    /// The non-empty sections in order, each newest first.
    static func sections(_ threads: [ChatThread], now: Date = .now, calendar: Calendar = .current) -> [Section] {
        let sorted = threads.sorted { $0.updatedAt > $1.updatedAt }
        let grouped = Dictionary(grouping: sorted) { bucket(for: $0.updatedAt, now: now, calendar: calendar) }
        return Bucket.allCases.compactMap { bucket in
            grouped[bucket].map { Section(bucket: bucket, threads: $0) }
        }
    }
}

private struct ThreadRow: View {
    let thread: ChatThread
    /// The last message as one plain line, when there is one.
    let preview: String?
    let state: ThreadListLogic.RowState
    var now: Date = .now

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The second line: the question while a reply is in flight, else the
    /// last thing said.
    private var note: String? {
        if case .replying(let question) = state {
            return question.map { "Replying: \($0)" } ?? "Replying…"
        }
        return preview
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(thread.displayTitle)
                .typeRole(.value)
                .foregroundStyle(Theme.Palette.ink)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                .multilineTextAlignment(.leading)
            if let note {
                Text(note)
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        // Combined children would read the whole last answer, which can be
        // thousands of words; the row says its title, date and a short preview.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ThreadListLogic.accessibilityLabel(
            title: thread.displayTitle, updatedAt: thread.updatedAt, preview: note, now: now))
    }
}

#Preview {
    ThreadListView(selection: .constant(nil), onNewChat: {}, onOpenSettings: {})
}
