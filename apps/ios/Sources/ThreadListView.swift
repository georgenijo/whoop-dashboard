import SwiftUI

/// The thread list: a search field, "New chat", then the conversations under
/// quiet day headings ("Today", "Yesterday", "Previous 7 days"), each a title
/// and one line of what was said last. The open conversation is highlighted,
/// and Settings sits at the foot, search or no search: on a compact width it
/// is Coach's only way there. A row is renamed or deleted from its swipe or
/// its long press. It is the sidebar beside the conversation on a regular
/// width and the drawer under it on a compact one.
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
    /// A conversation was tapped, including the one already open, after
    /// `selection` was set: the container brings the conversation forward
    /// (closes the drawer).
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
    @State private var renamingThread: ChatThread?
    @State private var renameText = ""
    @State private var renameError: String?
    @State private var isRenaming = false
    /// The rows in view, fetched ahead once the list has stopped moving.
    @State private var inView = RowsInView()
    @State private var inViewTask: Task<Void, Never>?
    /// Finds the system list the rows sit in, to ask whether a row is swiped.
    @State private var swipes = ListSwipeProbe.Handle()
    /// The container's bottom inset: the home indicator, or a keyboard.
    @State private var bottomInset: CGFloat = 0
    @State private var titleRefreshTask: Task<Void, Never>?
    @State private var prefetchTask: Task<Void, Never>?
    @State private var threads: [ChatThread] = []
    /// Each thread's preview as plain text, worked out once per load rather
    /// than on every redraw and keystroke.
    @State private var previews: [Int: String] = [:]
    @State private var phase: Phase = .loading
    @State private var lastLoaded: Date?
    @State private var openedAt = Date()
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
    /// The Settings row's height at the foot of the list.
    private static let footRowHeight: CGFloat = 48
    /// How long the rows in view stay put before they are fetched ahead, so
    /// a list being flicked through fetches nothing.
    private static let inViewSettle: Duration = .milliseconds(250)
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
            if isMounted { content }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Search and New chat stay at the head and Settings at the foot; the
        // rows scroll on under both rather than stopping at a solid band.
        .modifier(ThreadListChrome {
            if isMounted { head }
        } foot: {
            // Through a search too, where it rides above the keyboard: on a
            // compact width this row is Coach's only way to Settings.
            if let onOpenSettings, isMounted { settingsRow(onOpenSettings) }
        })
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .ignoresSafeArea(.container, edges: besideRail ? .bottom : [])
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomInset = $0 }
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
            inViewTask?.cancel()
        }
        .alert("Rename conversation", isPresented: Binding(
            get: { renamingThread != nil },
            set: { if !$0 { renamingThread = nil } }
        )) {
            TextField("Title", text: $renameText)
                .textInputAutocapitalization(.sentences)
                .accessibilityIdentifier("thread-rename-field")
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let thread = renamingThread { Task { await rename(thread, to: renameText) } }
            }
            .disabled(renamingThread.map {
                ThreadListLogic.renamedTitle(renameText, current: $0.displayTitle) == nil
            } ?? true)
        }
        .alert("Couldn’t rename conversation", isPresented: Binding(
            get: { renameError != nil }, set: { if !$0 { renameError = nil } }
        )) { Button("OK") { renameError = nil } } message: { Text(renameError ?? "") }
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
            }
        }
        .onChange(of: isMounted) { _, mounted in
            // A drawer put away mid-search comes back whole. Cleared once it
            // is out of sight, not as it sets off: the results under the
            // finger stay as they are while they slide away.
            if !mounted, !isPane { query = "" }
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            // The rename field opens with the old title selected, as Files
            // and Notes do, so typing replaces it. An alert's field takes no
            // selection from SwiftUI.
            guard renamingThread != nil, let field = note.object as? UITextField,
                  ThreadListLogic.selectsWholeTitle(field: field.text, title: renameText) else { return }
            DispatchQueue.main.async {
                field.selectedTextRange = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument)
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

    private var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The head the rows scroll under: the search field once there is
    /// something to search, then "New chat" (put away mid-search).
    @ViewBuilder
    private var head: some View {
        let showsNewChat = onNewChat != nil && !searching
        if showsSearch || showsNewChat {
            VStack(alignment: .leading, spacing: 0) {
                if showsSearch { searchField }
                if let onNewChat, showsNewChat {
                    newChatRow(onNewChat)
                        .padding(.leading, edges.leading - ThreadListEdges.rowBleed)
                        .padding(.trailing, edges.trailing)
                        .padding(.top, showsSearch ? 0 : edges.top)
                }
            }
        }
    }

    /// A message in place of the rows, on the list's text edges, under the head.
    private func notice<Message: View>(@ViewBuilder _ message: () -> Message) -> some View {
        VStack(alignment: .leading, spacing: 4, content: message)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, edges.leading)
            .padding(.trailing, edges.trailing)
            .padding(.top, 12)
            .padding(.top, showsSearch || onNewChat != nil ? 0 : edges.top)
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
        .coachGlass(in: Capsule())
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
        .padding(.top, edges.top)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var results: some View {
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
            let refNow = now ?? lastLoaded ?? openedAt
            let sections = ThreadSections.sections(visible, now: refNow)
            List {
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
                        row(thread, referenceNow: refNow)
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
            .contentMargins(.bottom, 12, for: .scrollContent)
            // The list itself stops short of the fold, so a row's swipe
            // actions, which the system pins to the list's edge, end where
            // the row does and never reach the crease.
            .padding(.trailing, edges.fold)
        }
    }

    /// Row insets inside the list, which already ends `edges.fold` short.
    private var rowInsets: EdgeInsets {
        EdgeInsets(top: 0, leading: edges.leading, bottom: 0, trailing: edges.rowTrailing)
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
            .frame(minHeight: 48)
            .padding(.horizontal, ThreadListEdges.rowBleed)
            .contentShape(Capsule())
            .coachGlass(in: Capsule(), interactive: true)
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
            .frame(minHeight: Self.footRowHeight)
            .padding(.horizontal, ThreadListEdges.rowBleed)
            .contentShape(Capsule())
            .coachGlass(in: Capsule(), interactive: true)
        }
        .buttonStyle(MarginRowButtonStyle())
        .accessibilityIdentifier("coach-sidebar-settings")
        .padding(.leading, edges.leading - ThreadListEdges.rowBleed)
        .padding(.trailing, edges.trailing)
        .padding(.top, 4)
        .padding(.bottom, ThreadListEdges.footBottom(
            besideRail: besideRail, folded: pane?.pose == .folded || !isPane,
            rowHeight: Self.footRowHeight, bottomInset: bottomInset))
        // One piece: when a keyboard goes down the row and its ground move
        // together. Apart, the ground went to the bottom at once and the
        // label travelled down over the rows with nothing behind it.
        .geometryGroup()
    }

    private func row(_ thread: ChatThread, referenceNow: Date) -> some View {
        let isSelected = thread.id == highlightedThreadId
        let state = ThreadListLogic.rowState(for: thread.id, inFlight: inFlight.inFlight)
        let locked = isDeleting || state != .idle
        let canRename = !isDeleting && !isRenaming
        return Button {
            // With a row's actions pulled out, a tap anywhere in the list
            // only puts them away, as it does in a system list.
            guard !swipes.consumeOpenSwipe() else { return }
            // Re-picking the conversation already on screen must not rebuild
            // it: a new chat mid-stream would lose its live reply.
            if !isSelected {
                ThreadSwitchTrace.begin(thread: thread.id)
                selection = .thread(id: thread.id, title: thread.title)
            }
            onPick()
        } label: {
            ThreadRow(thread: thread, preview: previews[thread.id], state: state, now: referenceNow)
                .equatable()
        }
        .buttonStyle(ThreadRowButtonStyle {
            // The finger is down: note whether a row is swiped before the
            // system puts it away, and start on the transcript now, a
            // moment before the tap completes.
            swipes.notePress()
            if !isSelected, !swipes.pressedWithOpenSwipe { transcripts?.warm(thread.id, api: api) }
        })
        .background(ListSwipeProbe(handle: swipes))
        .listRowInsets(rowInsets)
        .listRowSeparator(.hidden)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isSelected ? Theme.Palette.ground : Color.clear)
                .padding(.leading, edges.leading - ThreadListEdges.rowBleed)
                .padding(.trailing, edges.rowTrailing - ThreadListEdges.rowBleed)
                .padding(.vertical, 1)
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onAppear { rowCameIntoView(thread.id) }
        .onDisappear { inView.ids.remove(thread.id) }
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
            if canRename {
                Button {
                    beginRename(thread)
                } label: {
                    Label("Rename", systemImage: "pencil")
                }
                .tint(Color(.systemGray))
            }
        }
        .contextMenu {
            Button("Rename", systemImage: "pencil") { beginRename(thread) }
                .disabled(!canRename)
            // The same word as the swipe; the confirmation says what goes.
            Button("Delete", systemImage: "trash", role: .destructive) {
                deletingThread = thread
            }
            .disabled(locked)
        } preview: {
            // What a long press lifts: the row on its own highlight, as wide
            // as the highlight is. The whole cell is as wide as the list and
            // ran past the drawer's edge once lifted.
            ThreadRow(thread: thread, preview: previews[thread.id], state: state, now: referenceNow)
                .equatable()
                .padding(.horizontal, ThreadListEdges.rowBleed)
                .frame(width: edges.liftWidth(listWidth: width))
                .background(Theme.Palette.ground)
                .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .accessibilityAction(named: "Rename") {
            guard canRename else { return }
            beginRename(thread)
        }
        .accessibilityAction(named: "Delete") {
            guard !locked else { return }
            deletingThread = thread
        }
    }

    /// A row scrolled into view. Once the list has been still for a moment,
    /// the rows in view are fetched ahead, top down, so opening any
    /// conversation the person can see is as quick as going back to one.
    private func rowCameIntoView(_ id: Int) {
        inView.ids.insert(id)
        guard previewThreads == nil, let transcripts else { return }
        inViewTask?.cancel()
        inViewTask = Task(priority: .utility) { [api, inView] in
            try? await Task.sleep(for: Self.inViewSettle)
            guard !Task.isCancelled else { return }
            let wanted = threads.map(\.id).filter { inView.ids.contains($0) }
            await transcripts.prefetch(wanted, api: api)
        }
    }

    private func beginRename(_ thread: ChatThread) {
        renameText = thread.displayTitle
        renamingThread = thread
    }

    @MainActor
    private func rename(_ thread: ChatThread, to input: String) async {
        guard !isRenaming, let title = ThreadListLogic.renamedTitle(input, current: thread.displayTitle) else { return }
        isRenaming = true
        defer { isRenaming = false }
        do {
            let saved = try await ChatService(api: api).renameThread(id: thread.id, title: title)
            let shown = saved ?? title
            show(threads.map { $0.id == thread.id ? $0.retitled(shown) : $0 })
            transcripts?.remember(threads, loadedAt: lastLoaded ?? .now)
            transcripts?.rename(thread.id, to: shown)
        } catch {
            renameError = "The title is unchanged. Check your connection and try again."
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
                await transcripts?.prefetch(ChatTranscriptCache.newest(loaded), api: api)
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

/// The list's edges. Text sits on `leading` and `trailing`; the search field
/// and a row's highlight reach `rowBleed` further out on each side, so their
/// rounded ends hang in the margin and the words stay aligned.
struct ThreadListEdges: Equatable {
    var leading: CGFloat
    var trailing: CGFloat
    /// The part of `trailing` that is the fold: a sidebar that ends in the
    /// fold band keeps this much clear, and the scrolling list stops there.
    var fold: CGFloat = 0
    /// Space above the first element.
    var top: CGFloat = ThreadListEdges.compactTop

    /// The trailing text inset inside a list that already ends `fold` short.
    var rowTrailing: CGFloat { trailing - fold }

    /// How wide a row lifted by a long press is: its highlight, text edge to
    /// text edge and `rowBleed` past each.
    func liftWidth(listWidth: CGFloat) -> CGFloat {
        max(0, listWidth - leading - trailing + 2 * ThreadListEdges.rowBleed)
    }

    /// How far the search field and the highlight extend past the text edges.
    static let rowBleed: CGFloat = 12
    /// Space above the first element on a compact width.
    static let compactTop: CGFloat = 12
    /// The composer's one-line glass beside a sidebar: this tall, ending
    /// `PaneGeometry.capsuleBottomInset` above the pane's bottom.
    static let composerHeight = ChatComposerRules.controlHeight + 2 * ChatComposerRules.glassInset
    /// Under the foot row everywhere else.
    static let footBottom: CGFloat = 8
    /// A bottom inset larger than this is a keyboard, not the home indicator.
    static let keyboardInset: CGFloat = 100

    /// Beside the fold (a sidebar on the inner display, landscape) text starts
    /// on the left page's edge, the first element starts where a page's title
    /// does, and, when the sidebar ends in the fold band, text stops a page
    /// gap before the band. Everywhere else both edges are the folded inset.
    static func resolve(pose: PaneGeometry.Pose?, width: CGFloat, hinge: ClosedRange<CGFloat>?) -> ThreadListEdges {
        let landscape = pose == .landscape
        let leading = landscape ? PaneGeometry.landscapeLeading : PaneGeometry.foldedInset
        let fold = CoachSidebarLayout.listTrailingInset(listWidth: width, hinge: hinge)
        return ThreadListEdges(leading: leading, trailing: PaneGeometry.foldedInset + fold, fold: fold,
                               top: landscape ? PaneGeometry.landscapeTitleTop : compactTop)
    }

    /// Padding under the foot row. Beside iPhone Duo's side rail, where the
    /// pane ignores the bottom inset, the row sits on the composer's centre
    /// line: the composer ends `PaneGeometry.foldedInset` above the bottom
    /// folded and `capsuleBottomInset` unfolded (`ChatView.composerBottomInset`),
    /// so both panes end level. With a keyboard up (`bottomInset` is the safe
    /// area under the row), and everywhere else, it is the plain 8 pt.
    static func footBottom(besideRail: Bool, folded: Bool, rowHeight: CGFloat, bottomInset: CGFloat) -> CGFloat {
        guard besideRail, bottomInset < keyboardInset else { return footBottom }
        let composerBottom = folded ? PaneGeometry.foldedInset : PaneGeometry.capsuleBottomInset
        return composerBottom + (composerHeight - rowHeight) / 2
    }
}

/// The ids of the rows on screen. A reference, so rows coming and going
/// redraw nothing.
final class RowsInView {
    var ids: Set<Int> = []
}

/// Reserve enough scroll room to reveal the first and last conversations.
/// Only the controls draw glass. No material spans the width of the drawer.
private struct ThreadListChrome<Head: View, Foot: View>: ViewModifier {
    @ViewBuilder let head: () -> Head
    @ViewBuilder let foot: () -> Foot

    func body(content: Content) -> some View {
        let list = content
            .safeAreaInset(edge: .top, alignment: .leading, spacing: 0, content: head)
            .safeAreaInset(edge: .bottom, alignment: .leading, spacing: 0, content: foot)
        if #available(iOS 26.0, *) {
            list.scrollEdgeEffectHidden(true, for: .vertical)
        } else {
            list
        }
    }
}

private struct ThreadRowButtonStyle: ButtonStyle {
    let onPress: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.55 : 1)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { onPress() }
            }
    }
}

/// Sits behind a list row to find the system list the row is in, which knows
/// whether any row has its swipe actions pulled out. SwiftUI does not say.
private struct ListSwipeProbe: UIViewRepresentable {
    @MainActor
    final class Handle {
        private let anchors = NSHashTable<UIView>.weakObjects()
        /// Whether a row was swiped when the finger last landed on a row.
        private(set) var pressedWithOpenSwipe = false

        func add(_ view: UIView) { anchors.add(view) }

        /// The system list the rows are in, once one of them is on screen.
        private var list: UICollectionView? {
            for anchor in anchors.allObjects {
                var node = anchor.superview
                while let current = node, !(current is UICollectionView) { node = current.superview }
                if let list = node as? UICollectionView { return list }
            }
            return nil
        }

        /// Whether any row of the list has its swipe actions showing.
        var hasOpenSwipe: Bool {
            list?.visibleCells.contains { $0.configurationState.isSwiped } ?? false
        }

        /// Slides a swiped row's actions away. A list entering edit mode
        /// puts them away itself; it leaves edit mode again at once, and the
        /// rows, which have no editing controls, show nothing of either.
        private func closeSwipe() {
            guard let list, hasOpenSwipe else { return }
            list.isEditing = true
            list.isEditing = false
        }

        /// Called as a finger lands on a row, before the system has put a
        /// swiped row away.
        func notePress() { pressedWithOpenSwipe = hasOpenSwipe }

        /// Whether the tap now completing only puts a swiped row away, as a
        /// tap does in a system list; it must not also open a conversation.
        func consumeOpenSwipe() -> Bool {
            defer { pressedWithOpenSwipe = false }
            guard pressedWithOpenSwipe || hasOpenSwipe else { return false }
            closeSwipe()
            return true
        }
    }

    let handle: Handle

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        handle.add(view)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        handle.add(view)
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
        let calendar = Calendar.current
        let sameYear = calendar.isDate(updatedAt, equalTo: now, toGranularity: .year)
        let when = LocalizedDateFormatterCache.string(
            from: updatedAt,
            template: sameYear ? "MMMMdjm" : "MMMMdyjm",
            calendar: calendar,
            locale: .current
        )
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

    /// Whether a text field that began editing is the rename alert's, still
    /// holding the title it opened with.
    static func selectsWholeTitle(field: String?, title: String) -> Bool {
        guard let field, !field.isEmpty else { return false }
        return field == title
    }

    /// The longest title a thread can be given; the server's limit.
    static let titleLimit = 120

    /// What a typed title is saved as: trimmed, its runs of whitespace one
    /// space each. Nil when there is nothing to save: empty, over the limit,
    /// or the title the thread already has.
    static func renamedTitle(_ input: String, current: String) -> String? {
        let title = input.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !title.isEmpty, title.count <= titleLimit, title != current else { return nil }
        return title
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

    private struct CacheKey: Hashable {
        let threads: [ChatThread]
        let todayStart: Date
        let calendarId: Calendar.Identifier
        let tzId: String
    }

    private static let cacheLock = NSLock()
    private static var sectionsCache: [CacheKey: [Section]] = [:]

    /// The non-empty sections in order, each newest first.
    static func sections(_ threads: [ChatThread], now: Date = .now, calendar: Calendar = .current) -> [Section] {
        guard !threads.isEmpty else { return [] }
        let todayStart = calendar.startOfDay(for: now)
        let key = CacheKey(
            threads: threads,
            todayStart: todayStart,
            calendarId: calendar.identifier,
            tzId: calendar.timeZone.identifier
        )
        cacheLock.lock()
        if let cached = sectionsCache[key] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let sorted = threads.sorted { $0.updatedAt > $1.updatedAt }
        let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: todayStart)
        let weekStart = calendar.date(byAdding: .day, value: -7, to: todayStart)
        let monthStart = calendar.date(byAdding: .day, value: -30, to: todayStart)

        var todayBucket: [ChatThread] = []
        var yesterdayBucket: [ChatThread] = []
        var weekBucket: [ChatThread] = []
        var monthBucket: [ChatThread] = []
        var olderBucket: [ChatThread] = []

        for thread in sorted {
            let d = thread.updatedAt
            if d >= todayStart {
                todayBucket.append(thread)
            } else if let yesterdayStart, d >= yesterdayStart {
                yesterdayBucket.append(thread)
            } else if let weekStart, d >= weekStart {
                weekBucket.append(thread)
            } else if let monthStart, d >= monthStart {
                monthBucket.append(thread)
            } else {
                olderBucket.append(thread)
            }
        }

        var result: [Section] = []
        result.reserveCapacity(5)
        if !todayBucket.isEmpty { result.append(Section(bucket: .today, threads: todayBucket)) }
        if !yesterdayBucket.isEmpty { result.append(Section(bucket: .yesterday, threads: yesterdayBucket)) }
        if !weekBucket.isEmpty { result.append(Section(bucket: .previousWeek, threads: weekBucket)) }
        if !monthBucket.isEmpty { result.append(Section(bucket: .previousMonth, threads: monthBucket)) }
        if !olderBucket.isEmpty { result.append(Section(bucket: .older, threads: olderBucket)) }

        cacheLock.lock()
        if sectionsCache.count >= 8 { sectionsCache.removeAll(keepingCapacity: true) }
        sectionsCache[key] = result
        cacheLock.unlock()
        return result
    }
}

private struct ThreadRow: View, Equatable {
    let thread: ChatThread
    /// The last message as one plain line, when there is one.
    let preview: String?
    let state: ThreadListLogic.RowState
    var now: Date = .now

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    static func == (lhs: ThreadRow, rhs: ThreadRow) -> Bool {
        lhs.thread == rhs.thread
            && lhs.preview == rhs.preview
            && lhs.state == rhs.state
            && Calendar.current.isDate(lhs.now, equalTo: rhs.now, toGranularity: .year)
    }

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
