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
/// On a regular width the list is a sidebar that stays beside the
/// conversation. On a display with a fold it is the left page, no wider and no
/// narrower: its edge sits on the fold's far side, so the list ends before the
/// crease and the conversation starts after it (#626). Any other width, and
/// no sidebar at all, would lay the conversation across the crease, so there
/// the sidebar always shows. Without a fold the person drags the edge to
/// resize it, clamped so neither side starves, and can hide it.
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
        /// The fold band, when the sidebar is pinned to one.
        var hinge: ClosedRange<CGFloat>?
        var defaultWidth: CGFloat

        /// Whether the edge can be dragged to another width. Not beside a
        /// fold, where the one width is the left page.
        var isResizable: Bool { range.lowerBound < range.upperBound }

        /// Whether the sidebar can be put away. Not beside a fold: the
        /// conversation would spread over both pages and across the crease.
        var canHide: Bool { hinge == nil }

        /// Whether a sidebar the person hid is hidden here. A choice made
        /// on a display without a fold is not carried onto one.
        func isHidden(collapsed: Bool) -> Bool { collapsed && canHide }

        /// Nil when the container cannot hold a sidebar and a conversation
        /// side by side; the list is a drawer there.
        init?(container: CGFloat, hinge: ClosedRange<CGFloat>?) {
            guard container - CoachSidebarLayout.minimumWidth >= CoachSidebarLayout.minimumChat else { return nil }
            if let hinge,
               hinge.upperBound >= CoachSidebarLayout.minimumWidth,
               container - hinge.upperBound >= CoachSidebarLayout.minimumChat {
                range = hinge.upperBound ... hinge.upperBound
                self.hinge = hinge
                defaultWidth = hinge.upperBound
                return
            }
            let widest = min(container - CoachSidebarLayout.minimumChat, CoachSidebarLayout.maximumWidth)
            range = CoachSidebarLayout.minimumWidth ... widest
            self.hinge = nil
            defaultWidth = min(max(container * 0.36, 300), min(360, widest))
        }

        /// Where a sidebar edge dragged to `proposed` comes to rest.
        func resting(_ proposed: CGFloat) -> CGFloat {
            min(max(proposed, range.lowerBound), range.upperBound)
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
    /// The sidebar width under the finger while its edge is dragged.
    var liveSidebarWidth: CGFloat?
    @ObservationIgnored private var dragOrigin: CGFloat?

    nonisolated init() {}

    var isRevealed: Bool { offset > 0 }

    func progress(width: CGFloat) -> CGFloat {
        width > 0 ? min(max(offset / width, 0), 1) : 0
    }

    /// Follows a finger that has moved `translation` since the drag began.
    func drag(translation: CGFloat, width: CGFloat) {
        let origin = dragOrigin ?? offset
        dragOrigin = origin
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
        liveSidebarWidth = nil
    }

    private func settle(open: Bool, width: CGFloat, velocity: CGFloat = 0) {
        let target = open ? width : 0
        let distance = target - offset
        if open {
            // The list takes the screen: a keyboard left up would cover it.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        let animation: Animation = UIAccessibility.isReduceMotionEnabled
            ? .easeOut(duration: 0.2)
            : .interpolatingSpring(duration: 0.36, bounce: 0, initialVelocity: abs(distance) > 1 ? velocity / distance : 0)
        withAnimation(animation) {
            offset = target
            isOpen = open
        }
    }
}

struct CoachView: View {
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
    /// Settings is a page pushed onto the conversation's stack, so opening it
    /// from the thread list never leaves the Coach tab.
    @State private var showsSettings = false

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
            chat: { chat(for: selection ?? .new(id: blankChat, draft: nil)) },
            newChat: startNewChat,
            showsSettings: $showsSettings,
            settings: {
                SettingsView(onSignOut: {
                    showsSettings = false
                    onSignOut()
                })
            }
        )
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { paneTop = $0 }
        .environment(\.coachPaneTop, paneTop)
        .environment(\.chatTranscripts, transcripts)
        .measuresFold()
        .task { consumeComposeRequest() }
        .onChange(of: navigation.composeRequest) { _, _ in consumeComposeRequest() }
        .onChange(of: ObjectIdentifier(api)) { _, _ in transcripts.removeAll() }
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
        selection = .new(id: request.id, draft: request.draft)
        showsSettings = false
        drawer.close()
        navigation.composeRequest = nil
    }

    private func startNewChat() {
        selection = .new(id: UUID(), draft: nil)
        drawer.close()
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
                selection = newValue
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
                     onComposerInteraction: { drawer.close() })
                .id(id)
        case .thread(let id, let title):
            ChatView(threadId: id, initialTitle: title, cached: transcripts.transcript(for: id),
                     onComposerInteraction: { drawer.close() })
                .id(id)
        }
    }
}

/// The list and the conversation, placed for the width. Separate from
/// CoachView so the fold measured around it reaches it through the environment.
private struct CoachPanes<Chat: View, Settings: View>: View {
    let drawer: CoachDrawerModel
    let selection: Binding<CoachSelection?>
    let highlightedThreadId: Int?
    let chat: () -> Chat
    let newChat: () -> Void
    let showsSettings: Binding<Bool>
    let settings: () -> Settings

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.foldGeometry) private var fold
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(CoachSidebarLayout.widthKey) private var storedWidth: Double = 0
    @AppStorage(CoachSidebarLayout.collapsedKey) private var collapsed = false
    /// The system bars are on iPhone Duo's side rail, not along the top.
    @State private var hasSideRail = false
    /// How wide the side rail's strip of the window is.
    @State private var railInset: CGFloat = 0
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
                    .modifier(DrawerSlide(drawer: drawer, placement: placement, isActive: hasSideRail))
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
                    .navigationDestination(isPresented: showsSettings, destination: settings)
            }
            .modifier(DrawerSlide(drawer: drawer, placement: placement, isActive: !hasSideRail))

            if !placement.isSplit {
                DrawerScrim(drawer: drawer, width: width, railInset: hasSideRail ? railInset : 0)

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
                    railInset = insets.trailing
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
            onPick: { drawer.close() },
            onNewChat: newChat,
            onOpenSettings: openSettings
        )
    }

    private func openSettings() {
        drawer.close()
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

    /// A drag on the sidebar's edge resizes it. Beside a fold there is one
    /// width, so the edge does not move.
    private func sidebarEdgePan(metrics: CoachSidebarLayout.Metrics?, width: CGFloat, hidden: Bool) -> EdgePan? {
        guard let metrics, !hidden, metrics.isResizable else { return nil }
        return EdgePan(
            strip: DrawerEdgeRules.sidebarStrip(edge: width), direction: .either,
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
    /// Not built beside a fold, where the sidebar cannot be hidden.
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
            .opacity(isShown ? 1 : 0)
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
        placement.isSplit ? !placement.collapsed : drawer.isRevealed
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
private struct DrawerSlide: ViewModifier {
    let drawer: CoachDrawerModel
    let placement: CoachPanePlacement
    let isActive: Bool

    func body(content: Content) -> some View {
        content
            .background(Theme.Palette.canvas)
            .offset(x: isActive && !placement.isSplit ? drawer.offset : 0)
    }
}

/// The conversation's page while the drawer is open: out of VoiceOver's
/// reach, unmoved by the keyboard, and on an ordinary iPhone without the tab
/// bar, which would otherwise float half over the drawer and half over the page.
private struct DrawerPage: ViewModifier {
    let drawer: CoachDrawerModel
    let placement: CoachPanePlacement
    let hidesTabBar: Bool

    func body(content: Content) -> some View {
        let open = !placement.isSplit && drawer.isOpen
        content
            .accessibilityHidden(open)
            .environment(\.coachPageCovered, open)
            // The drawer's search brings up a keyboard; the page behind must
            // not lift its composer over it into the strip left in view.
            .ignoresSafeArea(.keyboard, edges: open ? .bottom : [])
            .toolbar(open && hidesTabBar ? .hidden : .automatic, for: .tabBar)
    }
}

/// Dims the page the drawer has slid aside; a tap or a drag on it puts the
/// page back. It is drawn over the navigation stack, so nothing the stack
/// draws (a bar's edge effect) is left undimmed. Beside iPhone Duo's side
/// rail the page stops at the rail: the strip under the rail is canvas, dimmed
/// like the page, so the rail's glass and the clock never sit on slid text and
/// the dimmed plane still runs to the screen's edge.
private struct DrawerScrim: View {
    let drawer: CoachDrawerModel
    let width: CGFloat
    let railInset: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if drawer.isRevealed {
            let progress = drawer.progress(width: width)
            ZStack(alignment: .trailing) {
                if railInset > 0 {
                    Theme.Palette.canvas
                        .frame(width: railInset)
                        .allowsHitTesting(false)
                }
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
            .opacity(0.5)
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
