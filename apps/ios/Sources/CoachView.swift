import SwiftUI

/// What the Coach tab is showing: the conversation beside the thread list on a
/// regular width, the page in front of the drawer on a compact one.
enum CoachSelection: Hashable {
    /// A fresh conversation. The id keeps the composer's state stable while
    /// the server assigns a thread on the first send.
    case new(id: UUID, draft: String?)
    case thread(id: Int, title: String?)
}

/// Where the thread list sits and how wide it is.
///
/// On a regular width the list is a sidebar beside the conversation. On a
/// display with a fold it opens as the left page: its edge sits on the fold's
/// far side, so the list ends before the crease and the conversation starts
/// after it. The person can drag the edge narrower (it snaps back onto the
/// fold near it) or hide the list, and the conversation then crosses the
/// crease by their choice (decision 2026-11-15). Without a fold the edge
/// resizes, clamped so neither side starves, and the list can be hidden.
///
/// On a compact width the list is a drawer under the conversation, which
/// slides aside to show it.
enum CoachSidebarLayout {
    static let widthKey = "coach.sidebar.width"
    static let collapsedKey = "coach.sidebar.collapsed"

    /// The narrowest the sidebar gets: a title and a line of preview still read.
    static let minimumWidth: CGFloat = 280
    /// The narrowest conversation beside it: the right page of iPhone Duo.
    static let minimumChat: CGFloat = 336
    /// The widest sidebar on a display without a fold.
    static let maximumWidth: CGFloat = 480
    /// How much of the conversation stays in view beside an open drawer.
    static let drawerPeek: CGFloat = 56
    static let maximumDrawer: CGFloat = 360
    static let minimumDrawer: CGFloat = 240
    /// The drawer's width before the container has been measured.
    static let fallbackDrawer: CGFloat = 320
    /// How far ahead a drag's velocity is projected when it lets go.
    static let projection: CGFloat = 0.18

    /// The widths a sidebar may take in one container.
    struct Metrics: Equatable {
        var range: ClosedRange<CGFloat>
        /// The fold band, when the sidebar opens onto one.
        var hinge: ClosedRange<CGFloat>?
        var defaultWidth: CGFloat

        /// Whether the edge can be dragged to another width.
        var isResizable: Bool { range.lowerBound < range.upperBound }

        /// Whether the sidebar can be put away. Beside a fold too: the
        /// conversation then spreads over both pages, which is the person's
        /// choice (decision 2026-11-15), not the default.
        var canHide: Bool { true }

        /// Whether a sidebar the person hid is hidden here.
        func isHidden(collapsed: Bool) -> Bool { collapsed }

        /// Nil when the container cannot hold a sidebar and a conversation
        /// side by side; the list is a drawer there.
        init?(container: CGFloat, hinge: ClosedRange<CGFloat>?) {
            guard container - CoachSidebarLayout.minimumWidth >= CoachSidebarLayout.minimumChat else { return nil }
            if let hinge,
               hinge.upperBound >= CoachSidebarLayout.minimumWidth,
               container - hinge.upperBound >= CoachSidebarLayout.minimumChat {
                // Opens as the left page and can be dragged narrower; never
                // wider than the left page, where its rows would cross the
                // crease. A width near the fold snaps onto it (`resting`).
                range = CoachSidebarLayout.minimumWidth ... hinge.upperBound
                self.hinge = hinge
                defaultWidth = hinge.upperBound
                return
            }
            let widest = min(container - CoachSidebarLayout.minimumChat, CoachSidebarLayout.maximumWidth)
            range = CoachSidebarLayout.minimumWidth ... widest
            self.hinge = nil
            defaultWidth = min(max(container * 0.36, 300), min(360, widest))
        }

        /// How close to the fold an edge has to come to land on it.
        static let foldSnap: CGFloat = 24

        /// Where a sidebar edge dragged to `proposed` comes to rest. Beside a
        /// fold an edge let go in the band, or just short of it, lands on the
        /// fold's far side, so it never rests on the crease.
        func resting(_ proposed: CGFloat) -> CGFloat {
            let clamped = min(max(proposed, range.lowerBound), range.upperBound)
            if let hinge, clamped > hinge.lowerBound - Self.foldSnap { return hinge.upperBound }
            return clamped
        }

        /// Whether an edge at `width` lies on the fold's far side.
        func restsOnFold(_ width: CGFloat) -> Bool {
            guard let hinge else { return false }
            return abs(width - hinge.upperBound) < 1
        }

        /// The width to show for what was saved; nothing saved is the default.
        func width(stored: CGFloat?) -> CGFloat {
            guard let stored, stored > 0 else { return defaultWidth }
            return resting(stored)
        }
    }

    /// Space kept clear at the trailing edge of a list pane of `listWidth`
    /// whose edge falls inside the fold band, so rows stop where the fold
    /// begins. A pane that ends before the fold needs no inset.
    static func listTrailingInset(listWidth: CGFloat, hinge: ClosedRange<CGFloat>?) -> CGFloat {
        guard let hinge, listWidth > hinge.lowerBound, listWidth <= hinge.upperBound + 1 else { return 0 }
        return listWidth - hinge.lowerBound
    }

    /// The drawer leaves a strip of the conversation in view to tap or drag back.
    static func drawerWidth(container: CGFloat) -> CGFloat {
        guard container > 0 else { return fallbackDrawer }
        return min(max(container - drawerPeek, minimumDrawer), maximumDrawer)
    }

    /// How far the conversation is slid for a finger at `proposed`.
    static func drawerOffset(_ proposed: CGFloat, width: CGFloat) -> CGFloat {
        min(max(proposed, 0), width)
    }

    /// Whether a drawer let go at `offset`, moving at `velocity` points a
    /// second, ends up open: wherever a short throw would carry it past half.
    static func drawerSettlesOpen(offset: CGFloat, velocity: CGFloat, width: CGFloat) -> Bool {
        offset + velocity * projection > width / 2
    }
}

/// The moving parts of the Coach shell: how far the conversation is slid off
/// the drawer, and the sidebar width while its edge is being dragged. The
/// views that draw them read this model directly, so a drag redraws two small
/// modifiers and never the conversation's body.
@MainActor
@Observable
final class CoachDrawerModel {
    /// How far the conversation is slid to the right, in points.
    private(set) var offset: CGFloat = 0
    /// Whether the drawer is, or is settling, open.
    private(set) var isOpen = false
    /// Whether any of the drawer can be on screen: open, under a finger, or
    /// still sliding shut. The list stays built until the slide has ended,
    /// so it is wiped away whole rather than emptied part way.
    private(set) var isMounted = false
    /// Whether the page is aside or still sliding back. The tab bar of an
    /// ordinary iPhone stays away for as long, so it never lands on the
    /// drawer mid-slide.
    private(set) var holdsPage = false
    /// The sidebar width under the finger while its edge is dragged.
    var liveSidebarWidth: CGFloat?
    @ObservationIgnored private var dragOrigin: CGFloat?
    /// Runs a slide and says when it has ended. Tests replace it to stand in
    /// the middle of a slide, which has no length without a screen.
    @ObservationIgnored var slide: (Animation, () -> Void, @escaping () -> Void) -> Void = { animation, change, ended in
        withAnimation(animation, change, completion: ended)
    }

    nonisolated init() {}

    var isRevealed: Bool { offset > 0 }

    func progress(width: CGFloat) -> CGFloat {
        width > 0 ? min(max(offset / width, 0), 1) : 0
    }

    /// Follows a finger that has moved `translation` since the drag began.
    func drag(translation: CGFloat, width: CGFloat) {
        let origin = dragOrigin ?? offset
        dragOrigin = origin
        isMounted = true
        offset = CoachSidebarLayout.drawerOffset(origin + translation, width: width)
    }

    func endDrag(velocity: CGFloat, width: CGFloat) {
        dragOrigin = nil
        let opens = CoachSidebarLayout.drawerSettlesOpen(offset: offset, velocity: velocity, width: width)
        settle(open: opens, width: width, velocity: velocity)
    }

    func toggle(width: CGFloat) {
        settle(open: !isOpen, width: width)
    }

    func close() {
        guard isOpen || isRevealed else { return }
        settle(open: false, width: 0)
    }

    /// Leaves drawer mode (the device opened): nothing stays half slid.
    func reset() {
        dragOrigin = nil
        offset = 0
        isOpen = false
        isMounted = false
        holdsPage = false
        liveSidebarWidth = nil
    }

    /// The slide has come to rest. Shut, the list is put away and the tab
    /// bar comes back; a drawer reopened or caught again mid-slide is left be.
    func settled() {
        guard !isOpen, offset == 0, dragOrigin == nil else { return }
        isMounted = false
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .easeOut(duration: 0.18)) {
            holdsPage = false
        }
    }

    private func settle(open: Bool, width: CGFloat, velocity: CGFloat = 0) {
        let target = open ? width : 0
        let distance = target - offset
        // Opening, the list takes the screen and a keyboard left up would
        // cover it. Closing, the search's keyboard goes with the list, or the
        // page slides home with its composer lifted over it.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let animation: Animation = UIAccessibility.isReduceMotionEnabled
            ? .easeOut(duration: 0.2)
            : .interpolatingSpring(duration: 0.36, bounce: 0, initialVelocity: abs(distance) > 1 ? velocity / distance : 0)
        if open {
            isMounted = true
            holdsPage = true
        }
        slide(animation, {
            offset = target
            isOpen = open
        }, { [weak self] in
            self?.settled()
        })
    }
}

struct CoachView: View {
    /// Settings is a page pushed onto the conversation's stack while the
    /// root says so. The sidebar and the drawer belong to that stack's root
    /// page, so the page covers them and Back returns to the conversation.
    var showsSettings: Binding<Bool> = .constant(false)
    var onSignOut: () -> Void = {}
    @Environment(\.appNavigation) private var navigation
    @Environment(\.api) private var api
    @State private var selection: CoachSelection?
    /// Server thread ids assigned to conversations started in this session,
    /// so the list can highlight a new chat once it has been saved and a
    /// rebuilt chat view can resume the thread instead of starting over.
    @State private var createdThreads: [UUID: Int] = [:]
    /// The conversation shown when nothing is selected: Coach opens on it.
    @State private var blankChat = UUID()
    /// Global y of the container the fold is measured in, so views inside can
    /// turn their own frames into pane coordinates.
    @State private var paneTop: CGFloat = 0
    @State private var drawer = CoachDrawerModel()
    /// Transcripts opened in this session, so going back to one shows it at
    /// once. It lives and dies with the signed-in tab.
    @State private var transcripts = ChatTranscriptCache()
    /// A conversation picked in the list whose transcript is still on its
    /// way. The one on screen stays until it arrives (or a moment passes),
    /// so the pane is never emptied between two conversations.
    @State private var arriving: Int?
    @State private var arrival: Task<Void, Never>?
    /// The page is drawn empty: the drawer has gone and the page is sliding
    /// home ahead of a transcript still on its way. It comes back with the
    /// transcript, at its end, rather than showing the conversation before
    /// it or one that fills in and scrolls while the page is moving.
    @State private var veiled = false
    /// A software keyboard is on screen (the drawer's search).
    @State private var keyboardUp = false
    /// The model sheet is presented from here, not from the composer's
    /// button, so it stays up, on the page it was on, while the device opens
    /// or folds.
    @State private var modelSheet = CoachModelSheetHost()

    /// One container at every width. On a regular width the list is a sidebar
    /// beside the conversation; on a compact one it is a drawer under it.
    /// Keeping a single container (rather than switching views on size class)
    /// keeps the conversation, its draft and its attachments alive while the
    /// device opens and closes.
    var body: some View {
        CoachPanes(
            drawer: drawer,
            selection: openConversation,
            highlightedThreadId: highlightedThreadId,
            chat: {
                chat(for: selection ?? .new(id: blankChat, draft: nil))
                    .opacity(veiled ? 0 : 1)
                    .accessibilityHidden(veiled)
            },
            newChat: startNewChat,
            onPick: bringConversationForward,
            showsSettings: showsSettings,
            onSignOut: onSignOut
        )
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { paneTop = $0 }
        .environment(\.coachPaneTop, paneTop)
        .environment(\.chatTranscripts, transcripts)
        .hostsCoachModelSheet(modelSheet)
        .measuresFold()
        .task { consumeComposeRequest() }
        .onChange(of: navigation.composeRequest) { _, _ in consumeComposeRequest() }
        .onChange(of: ObjectIdentifier(api)) { _, _ in transcripts.removeAll() }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardUp = true
        }
        // Gone, not on its way down: a conversation put on the page while
        // the keyboard was still leaving was laid out for the room over it,
        // and one that ends on a question came to rest a keyboard's height
        // short of its end.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
            keyboardUp = false
        }
        .onDisappear {
            arrival?.cancel()
            arriving = nil
            veiled = false
        }
        .onChange(of: selection) { old, new in
            // Once the blank conversation has been used and left, the next
            // empty conversation must be a genuinely new chat.
            if CoachIdentity.shouldResetBlankChat(
                old: old, new: new, blankChat: blankChat,
                blankChatHasThread: createdThreads[blankChat] != nil
            ) {
                blankChat = UUID()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .chatThreadCreated)) { note in
            guard let created = note.object as? ChatThreadCreated else { return }
            // `selection` is left alone: flipping it while the turn streams
            // would replace the live ChatView with a fresh one that cannot
            // see the stream. The list highlight comes from createdThreads.
            createdThreads[created.conversation] = created.threadId
        }
    }

    private func consumeComposeRequest() {
        guard let request = navigation.composeRequest else { return }
        show(.new(id: request.id, draft: request.draft))
        showsSettings.wrappedValue = false
        drawer.close()
        navigation.composeRequest = nil
    }

    private func startNewChat() {
        show(.new(id: UUID(), draft: nil))
        drawer.close()
    }

    /// Puts a conversation on screen now, in place of any still arriving.
    private func show(_ conversation: CoachSelection?) {
        arrival?.cancel()
        arrival = nil
        arriving = nil
        veiled = false
        selection = conversation
    }

    /// A row was tapped, the open conversation's included: the drawer goes.
    /// Not while a picked thread is still arriving: the drawer waits for it,
    /// so the page slides back showing that thread, not the one before it.
    private func bringConversationForward() {
        if arriving == nil { drawer.close() }
    }

    /// Opens what the list picked. A thread whose transcript is in memory
    /// is shown at once. Any other is fetched first, and the list's
    /// highlight moves now. For `ChatTranscriptCache.holdLimit` nothing else
    /// does, which is where a fetch begun on touch down lands. After that a
    /// drawer goes at once, and its page slides home empty until the
    /// transcript is there; beside a sidebar the conversation on screen
    /// stays. Either way the pane changes once, to a transcript at its end.
    /// One that has not come by `arrivalLimit` is opened without it and
    /// loads itself.
    ///
    /// Picked from the drawer's search, with the keyboard up, the page also
    /// slides home empty, and the conversation is put on it once the
    /// keyboard has gone: one laid out over a keyboard arrives at its top and
    /// scrolls its whole length as the page moves, and one laid out while the
    /// keyboard is leaving can come to rest short of its end.
    private func open(_ conversation: CoachSelection?) {
        guard case .thread(let id, _) = conversation, conversation != selection else {
            show(conversation)
            return
        }
        let overKeyboard = CoachArrival.waitsForKeyboard(drawerOpen: drawer.isOpen, keyboardUp: keyboardUp)
        guard overKeyboard || !transcripts.contains(id) else {
            show(conversation)
            return
        }
        arrival?.cancel()
        arriving = id
        if overKeyboard {
            veiled = true
            drawer.close()
        }
        arrival = Task { [transcripts, api] in
            var detail = await transcripts.transcript(for: id, api: api, within: ChatTranscriptCache.holdLimit)
            guard !Task.isCancelled else { return }
            if detail == nil {
                if drawer.isOpen {
                    veiled = true
                    drawer.close()
                }
                detail = await transcripts.transcript(
                    for: id, api: api, within: ChatTranscriptCache.arrivalLimit - ChatTranscriptCache.holdLimit)
                guard !Task.isCancelled else { return }
            }
            if overKeyboard {
                let started = ContinuousClock.now
                while keyboardUp, ContinuousClock.now - started < CoachArrival.keyboardLimit {
                    try? await Task.sleep(for: .milliseconds(16))
                }
                guard !Task.isCancelled else { return }
            }
            guard veiled else {
                show(conversation)
                drawer.close()
                return
            }
            // The conversation is laid out, at its end, before it is seen.
            arriving = nil
            selection = conversation
            try? await Task.sleep(for: CoachArrival.layout)
            guard !Task.isCancelled else { return }
            arrival = nil
            withAnimation(.easeOut(duration: 0.15)) { veiled = false }
        }
    }

    /// Selection as the list sets it.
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
                open(newValue)
            }
        )
    }

    private var highlightedThreadId: Int? {
        if let arriving { return arriving }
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
                     onComposerInteraction: { drawer.close() })
                .id(id)
        case .thread(let id, let title):
            ChatView(threadId: id, initialTitle: title, cached: transcripts.transcript(for: id),
                     onComposerInteraction: { drawer.close() })
                .id(id)
        }
    }
}

/// When a conversation picked in the drawer is put on its page.
enum CoachArrival {
    /// How long the page waits for a keyboard to be gone.
    static let keyboardLimit: Duration = .milliseconds(350)
    /// Between putting a conversation on a page drawn empty and showing it:
    /// two frames, for its first layout.
    static let layout: Duration = .milliseconds(34)

    /// Whether a pick waits for the keyboard to go: only the drawer's search
    /// has one up over the list.
    static func waitsForKeyboard(drawerOpen: Bool, keyboardUp: Bool) -> Bool { drawerOpen && keyboardUp }
}

/// The list and the conversation, placed for the width. Separate from
/// CoachView so the fold measured around it reaches it through the environment.
private struct CoachPanes<Chat: View>: View {
    let drawer: CoachDrawerModel
    let selection: Binding<CoachSelection?>
    let highlightedThreadId: Int?
    let chat: () -> Chat
    let newChat: () -> Void
    /// A row of the list was tapped.
    let onPick: () -> Void
    let showsSettings: Binding<Bool>
    let onSignOut: () -> Void

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.foldGeometry) private var fold
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(CoachSidebarLayout.widthKey) private var storedWidth: Double = 0
    @AppStorage(CoachSidebarLayout.collapsedKey) private var collapsed = false
    /// The system bars are on iPhone Duo's side rail, not along the top.
    @State private var hasSideRail = false
    /// The window's own top inset, without the navigation bar's.
    @State private var windowTop: CGFloat = 0

    /// The sidebar's widths, or nil where the list is a drawer.
    private var metrics: CoachSidebarLayout.Metrics? {
        guard sizeClass == .regular else { return nil }
        return CoachSidebarLayout.Metrics(container: fold.width, hinge: fold.hinge)
    }

    var body: some View {
        let metrics = metrics
        let width = metrics?.width(stored: CGFloat(storedWidth))
            ?? CoachSidebarLayout.drawerWidth(container: fold.width)
        let canHide = metrics?.canHide ?? false
        let hidden = metrics?.isHidden(collapsed: collapsed) ?? false
        let placement = CoachPanePlacement(isSplit: metrics != nil, width: width, collapsed: hidden, canHide: canHide)
        ZStack(alignment: .topLeading) {
            NavigationStack {
                chat()
                    .modifier(EdgeSwipe(pan: leadingEdgePan(placement)))
                    .modifier(DrawerSlide(drawer: drawer, placement: placement, isActive: hasSideRail, insideStack: true))
                    .modifier(DrawerPage(drawer: drawer, placement: placement, hidesTabBar: !hasSideRail))
                    .modifier(ConversationPlacement(drawer: drawer, placement: placement))
                    .environment(\.coachSidebarEdge, placement.isSplit && !hidden ? width : 0)
                    // The sidebar is part of the conversation's root page, so
                    // a page pushed onto the stack (Settings) covers both and
                    // is laid out across the whole window from its first frame.
                    .overlay {
                        if let metrics {
                            ZStack(alignment: .topLeading) {
                                threadList(isPane: true)
                                    .modifier(SidebarPlacement(drawer: drawer, placement: placement))
                                if !hidden {
                                    SidebarEdge(drawer: drawer, metrics: metrics, width: width,
                                                storedWidth: $storedWidth)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            // The list starts where the window does, not
                            // under the stack's (empty) navigation bar.
                            .padding(.top, windowTop)
                            .ignoresSafeArea(.container, edges: .top)
                        }
                    }
                    .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: hidden)
                    .toolbar { toolbar(placement) }
                    .settingsDestination(isPresented: showsSettings, tab: "coach", onSignOut: onSignOut)
            }
            .modifier(DrawerSlide(drawer: drawer, placement: placement, isActive: !hasSideRail))

            if !placement.isSplit {
                DrawerScrim(drawer: drawer, width: width)

                // Over the conversation and cut off at its edge, so it shows
                // exactly where the page has slid away.
                threadList(isPane: false)
                    .modifier(SidebarPlacement(drawer: drawer, placement: placement))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.Palette.canvas)
        .modifier(EdgeSwipe(pan: sidebarEdgePan(
            metrics: metrics, width: width, hidden: hidden || showsSettings.wrappedValue)))
        .background {
            if !placement.isSplit || placement.canHide { toggleShortcut(placement) }
        }
        // A regular width is laid out once the fold has been measured, so the
        // sidebar never opens at a guessed width and jumps.
        .opacity(sizeClass == .regular && fold.width == 0 ? 0 : 1)
        .onChange(of: metrics != nil) { _, _ in drawer.reset() }
        // Measured where the keyboard is not counted: a keyboard's bottom
        // inset would otherwise read as a bar along the bottom edge and take
        // the shell out of its side-rail layout for as long as it is up.
        .background {
            Color.clear
                .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets in
                    hasSideRail = ChatLayoutRules.hasSideRail(
                        insets: insets,
                        regularWidth: sizeClass == .regular,
                        isPad: UIDevice.current.userInterfaceIdiom == .pad
                    )
                    windowTop = insets.top
                }
                .ignoresSafeArea(.keyboard)
        }
    }

    private func threadList(isPane: Bool) -> some View {
        ThreadListView(
            selection: selection,
            highlightedThreadId: highlightedThreadId,
            isPane: isPane,
            onPick: onPick,
            onNewChat: newChat,
            onOpenSettings: openSettings,
            besideRail: hasSideRail
        )
    }

    /// Settings is pushed over the conversation. The drawer is put away in
    /// the same step, without a slide: sliding it shut under the push drew
    /// the list's rows over the incoming page and held both up. The push is
    /// the one motion.
    private func openSettings() {
        var still = Transaction(animation: nil)
        still.disablesAnimations = true
        withTransaction(still) { drawer.reset() }
        showsSettings.wrappedValue = true
    }

    /// A drag in from the screen's leading edge: it opens the drawer and
    /// follows the finger, or brings back a hidden sidebar.
    private func leadingEdgePan(_ placement: CoachPanePlacement) -> EdgePan? {
        let strip = 0 ... DrawerEdgeRules.strip
        if !placement.isSplit {
            let width = placement.width
            return EdgePan(strip: strip, direction: .trailing,
                           onChange: { [drawer] in drawer.drag(translation: $0, width: width) },
                           onEnd: { [drawer] in drawer.endDrag(velocity: $0, width: width) })
        }
        guard collapsed, placement.canHide else { return nil }
        return EdgePan(strip: strip, direction: .trailing, onBegin: { collapsed = false })
    }

    /// A drag on the sidebar's edge resizes it. While the edge rests on a
    /// fold the whole band is the handle: no row lies under it, so a sideways
    /// drag there can only move the edge, never swipe a row's actions out
    /// over the crease.
    private func sidebarEdgePan(metrics: CoachSidebarLayout.Metrics?, width: CGFloat, hidden: Bool) -> EdgePan? {
        guard let metrics, !hidden, metrics.isResizable else { return nil }
        let strip = DrawerEdgeRules.sidebarStrip(edge: width, hinge: metrics.hinge)
        return EdgePan(
            strip: strip, direction: .either,
            onChange: { [drawer] in drawer.liveSidebarWidth = metrics.resting(width + $0) },
            onEnd: { [drawer] _ in
                storedWidth = Double(drawer.liveSidebarWidth ?? width)
                drawer.liveSidebarWidth = nil
            }
        )
    }

    @ToolbarContentBuilder
    private func toolbar(_ placement: CoachPanePlacement) -> some ToolbarContent {
        // Both live on the conversation, so iPhone Duo puts them on the side
        // rail on both displays.
        // The side rail lists trailing items top down, so threads comes first
        // there, in a group of its own; in a navigation bar it is the leading
        // button. A sidebar that cannot be hidden has no button.
        if !placement.isSplit || placement.canHide {
            ToolbarItem(placement: hasSideRail ? .primaryAction : .topBarLeading) {
                Button {
                    toggleThreads(placement)
                } label: {
                    Label(threadsLabel(placement), image: "coach.threads")
                }
                .tint(Theme.Palette.ink)
                .accessibilityIdentifier("coach-threads")
            }
            if #available(iOS 26.0, *), hasSideRail {
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button(action: newChat) {
                Label("New chat", systemImage: "square.and.pencil")
            }
            .tint(Theme.Palette.ink)
            .accessibilityIdentifier("coach-new-chat")
        }
    }

    /// ⌃⌘S, the system's shortcut for a sidebar, listed in the ⌘ overlay.
    private func toggleShortcut(_ placement: CoachPanePlacement) -> some View {
        Button(threadsLabel(placement)) { toggleThreads(placement) }
            .keyboardShortcut("s", modifiers: [.control, .command])
            .disabled(showsSettings.wrappedValue)
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)
    }

    private func threadsLabel(_ placement: CoachPanePlacement) -> String {
        guard placement.isSplit else { return "Conversations" }
        return collapsed ? "Show conversations" : "Hide conversations"
    }

    private func toggleThreads(_ placement: CoachPanePlacement) {
        if placement.isSplit {
            collapsed.toggle()
        } else {
            drawer.toggle(width: placement.width)
        }
    }
}

/// How the two panes are arranged at one moment.
private struct CoachPanePlacement: Equatable {
    /// Side by side (regular width); otherwise the list is a drawer.
    var isSplit: Bool
    /// The sidebar's width, or the drawer's.
    var width: CGFloat
    /// The sidebar is hidden with the threads button.
    var collapsed: Bool
    /// The threads button can hide the sidebar (no fold beside it).
    var canHide: Bool
}

/// Places the thread list: a sidebar of the given width, or the drawer the
/// conversation slides off, drawn only where the page has moved away.
private struct SidebarPlacement: ViewModifier {
    let drawer: CoachDrawerModel
    let placement: CoachPanePlacement

    /// The drawer drifts in from this far to the left as it is revealed.
    private static let parallax: CGFloat = 28

    func body(content: Content) -> some View {
        let width = placement.isSplit ? (drawer.liveSidebarWidth ?? placement.width) : placement.width
        content
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .background(Theme.Palette.canvas)
            .offset(x: offset(width: width))
            .mask(alignment: .leading) {
                Rectangle()
                    .frame(width: placement.isSplit ? width : drawer.offset)
                    .ignoresSafeArea()
            }
            // A drawer is shown by its mask alone: fading it as well laid its
            // rows over the conversation while the page slid back.
            .opacity(placement.isSplit && placement.collapsed ? 0 : 1)
            .allowsHitTesting(placement.isSplit ? !placement.collapsed : drawer.isOpen)
            // Open, the page behind the drawer is hidden from VoiceOver, so
            // the drawer and the area that closes it are all there is to
            // read; Escape puts it away too.
            .accessibilityAction(.escape) { drawer.close() }
            .environment(\.coachSidebarShown, placement.isSplit ? !placement.collapsed : drawer.isOpen)
            .environment(\.coachSidebarMounted, isShown)
            .sensoryFeedback(.impact(weight: .light), trigger: drawer.isOpen) { _, open in open }
    }

    private var isShown: Bool {
        placement.isSplit ? !placement.collapsed : drawer.isMounted
    }

    private func offset(width: CGFloat) -> CGFloat {
        if placement.isSplit { return placement.collapsed ? -width : 0 }
        return -(1 - drawer.progress(width: width)) * Self.parallax
    }
}

/// Places the conversation beside the sidebar on a regular width.
private struct ConversationPlacement: ViewModifier {
    let drawer: CoachDrawerModel
    let placement: CoachPanePlacement

    func body(content: Content) -> some View {
        let sidebar = placement.isSplit && !placement.collapsed ? (drawer.liveSidebarWidth ?? placement.width) : 0
        content.padding(.leading, sidebar)
    }
}

/// Slides the conversation off the drawer.
///
/// It is applied twice and active once. On an ordinary iPhone the whole
/// navigation stack slides, bar and all. Beside iPhone Duo's side rail the
/// stack stays put and the page inside it slides: a stack moved under the rail
/// is given a wider safe area by the system and rewraps on every frame.
///
/// What slides is one geometry group. Picking a thread replaces the
/// conversation in the same moment the page starts back; without the group
/// the new conversation, having no earlier position to move from, was drawn
/// already at rest behind the open drawer while everything else slid.
///
/// The page inside the stack is moved in drawing only (`insideStack`). A
/// page moved in layout no longer counts the rail as its trailing inset, so
/// the conversation took itself for one on an ordinary iPhone and lifted its
/// composer 18 pt for as long as the drawer was open, dropping it back in one
/// frame when the slide came to rest.
private struct DrawerSlide: ViewModifier {
    let drawer: CoachDrawerModel
    let placement: CoachPanePlacement
    let isActive: Bool
    var insideStack = false

    func body(content: Content) -> some View {
        let x = isActive && !placement.isSplit ? drawer.offset : 0
        content
            .background(Theme.Palette.canvas)
            .geometryGroup()
            .modifier(DrawnSlide(x: insideStack ? x : 0).ignoredByLayout())
            .offset(x: insideStack ? 0 : x)
    }
}

/// A sideways move that layout never sees: the view keeps its place, its
/// size and its safe area, and is only drawn `x` further along.
private struct DrawnSlide: GeometryEffect {
    var x: CGFloat

    var animatableData: CGFloat {
        get { x }
        set { x = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: x, y: 0))
    }
}

/// The conversation's page while the drawer is open: out of VoiceOver's
/// reach, unmoved by the keyboard, and on an ordinary iPhone without the tab
/// bar, which would otherwise float half over the drawer and half over the
/// page. The bar comes back once the page has slid home, not as it sets off.
private struct DrawerPage: ViewModifier {
    let drawer: CoachDrawerModel
    let placement: CoachPanePlacement
    let hidesTabBar: Bool
    /// The bottom inset as it is now, and as it was with the tab bar showing.
    @State private var bottomInset: CGFloat = 0
    @State private var barInset: CGFloat = 0
    /// The bar has been asked back but its inset has not arrived yet.
    @State private var awaitsBar = false

    func body(content: Content) -> some View {
        let open = !placement.isSplit && drawer.isOpen
        let holds = !placement.isSplit && drawer.holdsPage
        let hidesBar = holds && hidesTabBar
        let reserve = DrawerEdgeRules.tabBarReserve(
            hidden: hidesBar || awaitsBar, shown: barInset, current: bottomInset)
        content
            // The hidden bar keeps its room, so the composer and the
            // transcript rest where they will when it returns: the bar fades
            // back in and nothing under it moves. The room is given back
            // only as the bar's own inset arrives, which is a moment after
            // the bar is asked for, and never animated: the two swap in one
            // step.
            .safeAreaPadding(.bottom, reserve)
            .animation(nil, value: reserve)
            .accessibilityHidden(open)
            .environment(\.coachPageCovered, open)
            // The drawer's search brings up a keyboard; the page behind must
            // not lift its composer over it into the strip left in view, nor
            // on its way home while that keyboard is still going down.
            .ignoresSafeArea(.keyboard, edges: open || holds ? .all : [])
            .toolbar(hidesBar ? .hidden : .automatic, for: .tabBar)
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { inset in
                bottomInset = inset
                if !hidesBar, !awaitsBar {
                    barInset = inset
                } else if !hidesBar, DrawerEdgeRules.tabBarIsBack(shown: barInset, current: inset) {
                    awaitsBar = false
                }
            }
            .onChange(of: hidesBar) { _, hidden in
                awaitsBar = !hidden
            }
            .task(id: awaitsBar) {
                // An inset that never comes back (the display turned while
                // the drawer was open) must not leave the room kept for good.
                guard awaitsBar else { return }
                try? await Task.sleep(for: .milliseconds(600))
                if !Task.isCancelled { awaitsBar = false }
            }
    }
}

/// Dims the page the drawer has slid aside; a tap or a drag on it puts the
/// page back. It is drawn over the navigation stack, so nothing the stack
/// draws (a bar's edge effect) is left undimmed. Beside iPhone Duo's side
/// rail the page slides whole, under the rail as it sits when closed: a strip
/// of canvas there cut the page off in a hard line mid-drag.
private struct DrawerScrim: View {
    let drawer: CoachDrawerModel
    let width: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if drawer.isRevealed {
            let progress = drawer.progress(width: width)
            ZStack(alignment: .trailing) {
                Color.black
                    .opacity((colorScheme == .dark ? 0.45 : 0.22) * progress)
                    .overlay(alignment: .leading) {
                        // The page's edge, so it reads as a sheet over the list.
                        Rectangle()
                            .fill(Theme.Palette.ink3)
                            .frame(width: 1 / UIScreen.main.scale)
                            .opacity(progress)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { drawer.close() }
                    .gesture(
                        DragGesture(minimumDistance: 6, coordinateSpace: .global)
                            .onChanged { drawer.drag(translation: $0.translation.width, width: width) }
                            .onEnded { drawer.endDrag(velocity: $0.velocity.width, width: width) }
                    )
                    .accessibilityElement()
                    .accessibilityLabel("Close conversations")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { drawer.close() }
                    .padding(.leading, drawer.offset)
            }
            .ignoresSafeArea()
        }
    }
}

/// When a touch may move the drawer or the sidebar.
enum DrawerEdgeRules {
    /// How far in from the leading edge a drag may start.
    static let strip: CGFloat = 24
    /// How far either side of the sidebar's edge a drag may start.
    static let sidebarReach: CGFloat = 12

    /// Which way a drag has to head.
    enum Direction {
        case trailing, either
    }

    static func startsInStrip(x: CGFloat) -> Bool { x <= strip }

    /// The strip around a sidebar edge at `edge`.
    static func sidebarStrip(edge: CGFloat) -> ClosedRange<CGFloat> {
        edge - sidebarReach ... edge + sidebarReach
    }

    /// The strip around a sidebar edge at `edge`. An edge resting on the
    /// fold's far side takes the whole fold band as well.
    static func sidebarStrip(edge: CGFloat, hinge: ClosedRange<CGFloat>?) -> ClosedRange<CGFloat> {
        let strip = sidebarStrip(edge: edge)
        guard let hinge, abs(edge - hinge.upperBound) < 1 else { return strip }
        return min(strip.lowerBound, hinge.lowerBound - sidebarReach) ... strip.upperBound
    }

    /// Room kept under the page while the drawer hides the tab bar: what the
    /// bar took from the bottom inset (`shown` with it, `current` without).
    /// A keyboard, which makes the inset larger, takes none.
    static func tabBarReserve(hidden: Bool, shown: CGFloat, current: CGFloat) -> CGFloat {
        hidden ? max(0, shown - current) : 0
    }

    /// Whether the returning tab bar's inset has arrived: the bottom inset
    /// is back to what it was with the bar showing.
    static func tabBarIsBack(shown: CGFloat, current: CGFloat) -> Bool {
        current >= shown - 0.5
    }

    /// A drag opens the drawer when it heads right more than it heads up or down.
    static func opens(velocity: CGVector) -> Bool {
        begins(velocity: velocity, direction: .trailing)
    }

    /// A drag counts when it heads sideways more than up or down, and the
    /// right way; a scroll that starts on the strip is left to scroll.
    static func begins(velocity: CGVector, direction: Direction, rightToLeft: Bool = false) -> Bool {
        guard abs(velocity.dx) > abs(velocity.dy) else { return false }
        let towardsTrailing = rightToLeft ? velocity.dx < 0 : velocity.dx > 0
        switch direction {
        case .either: return true
        case .trailing: return towardsTrailing
        }
    }
}

/// A sideways drag that starts in a strip of the window. Only a touch that
/// lands in the strip is ever considered, and only once it moves sideways, so
/// a chart, a table or a code block that scrolls sideways keeps every drag
/// that starts on it, text selection and taps are untouched, and a vertical
/// scroll that starts on the strip still scrolls.
struct EdgePan {
    /// Where, across the window, the touch has to land.
    var strip: ClosedRange<CGFloat>
    var direction: DrawerEdgeRules.Direction
    /// The drag was recognized.
    var onBegin: () -> Void = {}
    /// How far the finger has moved sideways since it began.
    var onChange: (CGFloat) -> Void = { _ in }
    /// The finger lifted, moving sideways at this many points a second.
    var onEnd: (CGFloat) -> Void = { _ in }
}

/// Attaches an `EdgePan`, or none. The drawer's sits on the conversation's
/// root page, so a page pushed over it keeps the system's back swipe.
private struct EdgeSwipe: ViewModifier {
    let pan: EdgePan?

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(EdgePanRecognizer(pan: pan))
        } else {
            // Earlier systems use the threads button.
            content
        }
    }
}

@available(iOS 18.0, *)
private struct EdgePanRecognizer: UIGestureRecognizerRepresentable {
    let pan: EdgePan?

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        context.coordinator.pan = pan
        recognizer.isEnabled = pan != nil
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.pan = pan
        recognizer.isEnabled = pan != nil
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        guard let pan else { return }
        let space = recognizer.view?.window
        switch recognizer.state {
        case .began:
            pan.onBegin()
            pan.onChange(recognizer.translation(in: space).x)
        case .changed:
            pan.onChange(recognizer.translation(in: space).x)
        case .ended:
            pan.onEnd(recognizer.velocity(in: space).x)
        case .cancelled, .failed:
            pan.onEnd(0)
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var pan: EdgePan?

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            pan?.strip.contains(touch.location(in: touch.window).x) ?? false
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan, let recognizer = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = recognizer.velocity(in: recognizer.view?.window)
            return DrawerEdgeRules.begins(
                velocity: CGVector(dx: velocity.x, dy: velocity.y), direction: pan.direction,
                rightToLeft: recognizer.view?.effectiveUserInterfaceLayoutDirection == .rightToLeft)
        }

        /// A scroll view under the strip waits to see whether this is the
        /// edge's drag; it scrolls as soon as this one declines.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer
        }
    }
}

/// The sidebar's trailing edge: a hairline between the list and the
/// conversation. Where the sidebar resizes, a grip shows on it while it is
/// dragged, and VoiceOver adjusts the width in steps.
private struct SidebarEdge: View {
    let drawer: CoachDrawerModel
    let metrics: CoachSidebarLayout.Metrics
    let width: CGFloat
    @Binding var storedWidth: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let step: CGFloat = 40

    var body: some View {
        let dragging = drawer.liveSidebarWidth != nil
        let shown = drawer.liveSidebarWidth ?? width
        Rectangle()
            .fill(Theme.Palette.ink3)
            // Resting on a fold the crease is the divider: a hairline drawn
            // beside it would sit off the crease and hug one page.
            .opacity(metrics.restsOnFold(shown) ? 0 : 0.5)
            .frame(width: 1 / UIScreen.main.scale)
            .frame(maxHeight: .infinity)
            .ignoresSafeArea(edges: .vertical)
            .overlay {
                Capsule()
                    .fill(Theme.Palette.ink2)
                    .frame(width: 5, height: 48)
                    .opacity(dragging ? 1 : 0)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: dragging)
            }
            .offset(x: shown)
            .allowsHitTesting(false)
            .modifier(SidebarWidthAdjustment(metrics: metrics, shown: shown, step: Self.step, storedWidth: $storedWidth))
    }
}

/// VoiceOver's handle on a sidebar that resizes; nothing where it does not.
private struct SidebarWidthAdjustment: ViewModifier {
    let metrics: CoachSidebarLayout.Metrics
    let shown: CGFloat
    let step: CGFloat
    @Binding var storedWidth: Double

    func body(content: Content) -> some View {
        if metrics.isResizable {
            content
                .accessibilityElement()
                .accessibilityLabel("Conversations width")
                .accessibilityValue("\(Int(shown.rounded())) points")
                .accessibilityAdjustableAction { direction in
                    storedWidth = Double(metrics.resting(shown + (direction == .increment ? step : -step)))
                }
                .accessibilityIdentifier("coach-sidebar-edge")
        } else {
            content.accessibilityHidden(true)
        }
    }
}

private struct CoachSidebarMountedKey: EnvironmentKey {
    static let defaultValue = true
}

private struct CoachPageCoveredKey: EnvironmentKey {
    static let defaultValue = false
}

private struct CoachSidebarEdgeKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

private struct CoachPaneTopKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

private struct CoachSidebarShownKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Global y of the Coach pane's top edge: the container `measuresFold()`
    /// measured, whose space `PaneGeometry` coordinates are in. Zero where the
    /// pane is the window (previews and render tests).
    var coachPaneTop: CGFloat {
        get { self[CoachPaneTopKey.self] }
        set { self[CoachPaneTopKey.self] = newValue }
    }

    /// Whether any of the thread list can be seen, a drawer part way open
    /// included. The list builds its rows only while it can: hiding the
    /// list from accessibility does not hide the system list and search
    /// field inside it, so a list put away is taken out of the tree whole.
    var coachSidebarMounted: Bool {
        get { self[CoachSidebarMountedKey.self] }
        set { self[CoachSidebarMountedKey.self] = newValue }
    }

    /// Whether the open drawer has the conversation's page slid aside. A
    /// system-backed control on the page (the photo picker) is not hidden by
    /// hiding the page from accessibility, so it hides itself on this.
    var coachPageCovered: Bool {
        get { self[CoachPageCoveredKey.self] }
        set { self[CoachPageCoveredKey.self] = newValue }
    }

    /// Where the sidebar beside the conversation ends, or zero with none. The
    /// conversation rewraps when it changes, and holds its place.
    var coachSidebarEdge: CGFloat {
        get { self[CoachSidebarEdgeKey.self] }
        set { self[CoachSidebarEdgeKey.self] = newValue }
    }

    /// Whether the thread list is in view: beside the conversation, or the
    /// drawer open. The list refreshes itself when it comes back into view.
    var coachSidebarShown: Bool {
        get { self[CoachSidebarShownKey.self] }
        set { self[CoachSidebarShownKey.self] = newValue }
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
