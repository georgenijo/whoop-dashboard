import SwiftUI

/// What the Coach tab is showing. On a regular width it fills the detail
/// column beside the thread list; on a compact width the collapsed split
/// view shows it in place of the list.
enum CoachSelection: Hashable {
    /// A fresh conversation. The id keeps the composer's state stable while
    /// the server assigns a thread on the first send.
    case new(id: UUID, draft: String?)
    case thread(id: Int, title: String?)
}

/// How wide the Coach list pane may be on a regular width. On a display with
/// a fold the pane is pinned to the hinge: its width is exactly where the fold
/// ends, so the list fills the left page and the conversation starts after
/// the crease. A flexible range there let the system resize the column to
/// something that straddled the crease (#626). Without a fold the person can
/// drag the divider within a range, or hide the list entirely.
struct CoachPaneLayout: Equatable {
    var minWidth: CGFloat
    var idealWidth: CGFloat
    var maxWidth: CGFloat

    static let minimumPane: CGFloat = 300
    static let minimumSidebar: CGFloat = 280

    static func compute(fold: FoldGeometry, regular: Bool) -> CoachPaneLayout? {
        guard regular, fold.width > 0, fold.width - minimumSidebar >= minimumPane else { return nil }
        let maxWidth = fold.width - minimumPane
        if let hinge = fold.hinge,
           hinge.lowerBound >= minimumPane,
           fold.width - hinge.upperBound >= minimumPane {
            return CoachPaneLayout(minWidth: hinge.upperBound, idealWidth: hinge.upperBound, maxWidth: hinge.upperBound)
        }
        let ideal = min(max(fold.width * 0.4, 320), 420)
        return CoachPaneLayout(
            minWidth: minimumSidebar,
            idealWidth: min(max(ideal, minimumSidebar), maxWidth),
            maxWidth: maxWidth
        )
    }

    /// Space kept clear at the trailing edge of a list pane of `listWidth`
    /// whose edge falls inside the fold band, so rows stop where the fold
    /// begins. A pane dragged past the fold spans it, and needs no inset.
    static func listTrailingInset(listWidth: CGFloat, hinge: ClosedRange<CGFloat>?) -> CGFloat {
        guard let hinge, listWidth > hinge.lowerBound, listWidth <= hinge.upperBound + 1 else { return 0 }
        return listWidth - hinge.lowerBound
    }
}

struct CoachView: View {
    /// Settings is a page pushed onto Coach's own stack while the root says
    /// so: over the list when a collapsed layout is showing the list, over
    /// the conversation otherwise, so Back returns to what was in front.
    var showsSettings: Binding<Bool> = .constant(false)
    var onSignOut: () -> Void = {}
    @Environment(\.appNavigation) private var navigation
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var selection: CoachSelection?
    /// Which column a collapsed (compact) split view shows. Selecting a
    /// conversation moves it to the detail; the system Back moves it back.
    @State private var compactColumn: NavigationSplitViewColumn = .sidebar
    /// Server thread ids assigned to conversations started in this session,
    /// so the list can highlight a new chat once it has been saved and a
    /// rebuilt chat view can resume the thread instead of starting over.
    @State private var createdThreads: [UUID: Int] = [:]
    /// The conversation shown in the detail column when nothing is selected.
    @State private var blankChat = UUID()
    /// Global y of the container the fold is measured in, so views inside can
    /// turn their own frames into pane coordinates.
    @State private var paneTop: CGFloat = 0

    /// One split view at every width. On iPhone Duo's inner display it shows
    /// the list beside the conversation; on a compact width the system
    /// collapses it to a stack. Keeping a single container (rather than
    /// switching between a split view and a stack on size class) keeps the
    /// conversation view, its draft, and its attachments alive while the
    /// device opens and closes.
    var body: some View {
        CoachSplit(
            selection: $selection,
            compactColumn: $compactColumn,
            columnVisibility: $columnVisibility,
            openConversation: openConversation,
            highlightedThreadId: highlightedThreadId,
            blankChat: blankChat,
            chat: { chat(for: $0) },
            newChat: { selection = .new(id: UUID(), draft: nil); compactColumn = .detail },
            showsSettings: showsSettings,
            onSignOut: onSignOut
        )
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { paneTop = $0 }
        .environment(\.coachPaneTop, paneTop)
        .measuresFold()
        .task { consumeComposeRequest() }
        .onChange(of: navigation.composeRequest) { _, _ in consumeComposeRequest() }
        .onChange(of: selection) { old, new in
            // Once the blank conversation has been used and left, the next
            // empty detail column must be a genuinely new chat.
            if CoachIdentity.shouldResetBlankChat(
                old: old, new: new, blankChat: blankChat,
                blankChatHasThread: createdThreads[blankChat] != nil
            ) {
                blankChat = UUID()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .chatThreadCreated)) { note in
            guard let created = note.object as? ChatThreadCreated else { return }
            createdThreads[created.conversation] = created.threadId
            if selection == nil, created.conversation == blankChat {
                // Leave `selection` nil: flipping it to .new(blankChat) while
                // the turn streams re-hosts the detail column and replaces the
                // live ChatView with a fresh one that cannot see the stream.
                // The list highlight comes from createdThreads, and the
                // compact column keeps a collapsed layout on the chat.
                compactColumn = .detail
            }
        }
    }

    private func consumeComposeRequest() {
        guard let request = navigation.composeRequest else { return }
        selection = .new(id: request.id, draft: request.draft)
        compactColumn = .detail
        navigation.composeRequest = nil
    }

    /// Selection as the list sets it: every pick (including re-picking the
    /// current one on a phone) also brings the conversation forward.
    private var openConversation: Binding<CoachSelection?> {
        Binding(
            get: { selection },
            set: { newValue in
                // Clearing a nil selection means the blank chat's own thread
                // went away (the list deletes the highlighted thread this
                // way). Selection doesn't change, so reset the blank chat here.
                if newValue == nil, selection == nil, createdThreads[blankChat] != nil {
                    blankChat = UUID()
                }
                selection = newValue
                if newValue != nil { compactColumn = .detail }
            }
        )
    }

    private var highlightedThreadId: Int? {
        switch selection {
        case .thread(let id, _): return id
        case .new(let id, _): return createdThreads[id]
        case nil: return createdThreads[blankChat]
        }
    }

    @ViewBuilder
    private func chat(for selection: CoachSelection) -> some View {
        switch selection {
        case .new(let id, let draft):
            ChatView(threadId: createdThreads[id], initialTitle: nil, initialDraft: draft, conversation: id,
                     onComposerInteraction: { compactColumn = .detail })
                .id(id)
        case .thread(let id, let title):
            ChatView(threadId: id, initialTitle: title, onComposerInteraction: { compactColumn = .detail })
                .id(id)
        }
    }
}

/// Split container, separate from CoachView so the fold measurement wrapped
/// around it is visible to the columns through the environment.
private struct CoachSplit<Chat: View>: View {
    @Binding var selection: CoachSelection?
    @Binding var compactColumn: NavigationSplitViewColumn
    @Binding var columnVisibility: NavigationSplitViewVisibility
    let openConversation: Binding<CoachSelection?>
    let highlightedThreadId: Int?
    let blankChat: UUID
    let chat: (CoachSelection) -> Chat
    let newChat: () -> Void
    let showsSettings: Binding<Bool>
    let onSignOut: () -> Void
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.foldGeometry) private var fold

    private var layout: CoachPaneLayout? {
        CoachPaneLayout.compute(fold: fold, regular: sizeClass == .regular)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility, preferredCompactColumn: $compactColumn) {
            ThreadListView(
                selection: openConversation,
                highlightedThreadId: sizeClass == .regular ? highlightedThreadId : nil,
                isPane: sizeClass == .regular
            )
            .background(Theme.Palette.canvas)
            .modifier(SidebarWidth(layout: layout))
            // Only a collapsed layout pushes from the list. Beside the
            // conversation, a destination declared in this column would be
            // shown in the detail column and compete with the one there.
            .background {
                if sizeClass == .compact {
                    Color.clear.settingsDestination(isPresented: settings(onList: true), tab: "coach", onSignOut: onSignOut)
                }
            }
        } detail: {
            NavigationStack {
                chat(selection ?? .new(id: blankChat, draft: nil))
                    .toolbar {
                        // On the conversation, not the list header, so iPhone
                        // Duo puts it on the side rail on both displays.
                        ToolbarItem(placement: .primaryAction) {
                            Button(action: newChat) {
                                Label("New chat", systemImage: "square.and.pencil")
                            }
                            .tint(Theme.Palette.ink)
                            .accessibilityIdentifier("coach-new-chat")
                        }
                    }
                    .settingsDestination(isPresented: settings(onList: false), tab: "coach", onSignOut: onSignOut)
            }
        }
        .navigationSplitViewStyle(.balanced)
        .background(Theme.Palette.canvas)
        // Held upright the inner display shows the conversation on its own,
        // as the design has it; the list opens from the sidebar button.
        .onChange(of: isPortraitPane, initial: true) { _, portrait in
            columnVisibility = portrait ? .detailOnly : .all
        }
    }

    /// `showsSettings` as one column sees it. A collapsed layout showing the
    /// list pushes Settings over the list; every other layout pushes it over
    /// the conversation.
    private func settings(onList: Bool) -> Binding<Bool> {
        let listInFront = sizeClass == .compact && compactColumn == .sidebar
        return Binding(
            get: { showsSettings.wrappedValue && listInFront == onList },
            set: { shown in
                if shown || listInFront == onList { showsSettings.wrappedValue = shown }
            })
    }

    /// The inner display held portrait: a horizontal fold, no vertical one.
    private var isPortraitPane: Bool {
        sizeClass == .regular && fold.hinge == nil && fold.band != nil
    }
}

private struct SidebarWidth: ViewModifier {
    let layout: CoachPaneLayout?

    func body(content: Content) -> some View {
        if let layout {
            content.navigationSplitViewColumnWidth(
                min: layout.minWidth, ideal: layout.idealWidth, max: layout.maxWidth)
        } else {
            content.navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 420)
        }
    }
}

private struct CoachPaneTopKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// Global y of the Coach pane's top edge: the container `measuresFold()`
    /// measured, whose space `PaneGeometry` coordinates are in. Zero where the
    /// pane is the window (previews and render tests).
    var coachPaneTop: CGFloat {
        get { self[CoachPaneTopKey.self] }
        set { self[CoachPaneTopKey.self] = newValue }
    }
}

/// Posted by ChatView when the server assigns a thread to a new conversation.
struct ChatThreadCreated {
    let conversation: UUID
    let threadId: Int
}

#Preview {
    CoachView()
}
