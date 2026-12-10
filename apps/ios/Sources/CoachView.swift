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
/// conversation. The person drags its edge to resize it; the width is clamped
/// so neither side starves, and on a display with a fold the edge never rests
/// inside the fold band: near the fold it snaps to the fold's far side, which
/// is also the default, so the list fills the left page and the conversation
/// starts after the crease (#626).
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
    /// How close to the fold band a dragged edge may come before it snaps.
    static let snapDistance: CGFloat = 16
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

        /// Nil when the container cannot hold a sidebar and a conversation
        /// side by side; the list is a drawer there.
        init?(container: CGFloat, hinge: ClosedRange<CGFloat>?) {
            guard container - CoachSidebarLayout.minimumWidth >= CoachSidebarLayout.minimumChat else { return nil }
            if let hinge,
               hinge.upperBound >= CoachSidebarLayout.minimumWidth,
               container - hinge.upperBound >= CoachSidebarLayout.minimumChat {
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

        /// Where a sidebar edge dragged to `proposed` comes to rest.
        func resting(_ proposed: CGFloat) -> CGFloat {
            let clamped = min(max(proposed, range.lowerBound), range.upperBound)
            if let hinge, clamped >= hinge.lowerBound - CoachSidebarLayout.snapDistance { return hinge.upperBound }
            return clamped
        }

        /// The width to show for what was saved; nothing saved is the default.
        func width(stored: CGFloat?) -> CGFloat {
            guard let stored, stored > 0 else { return defaultWidth }
            return resting(stored)
        }

        /// Whether `width` is the snapped position on the fold.
        func isOnFold(_ width: CGFloat) -> Bool {
            hinge.map { abs($0.upperBound - width) < 0.5 } ?? false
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
            openSettings: { navigation.settingsRequested = true }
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
private struct CoachPanes<Chat: View>: View {
    let drawer: CoachDrawerModel
    let selection: Binding<CoachSelection?>
    let highlightedThreadId: Int?
    let chat: () -> Chat
    let newChat: () -> Void
    let openSettings: () -> Void

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.foldGeometry) private var fold
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(CoachSidebarLayout.widthKey) private var storedWidth: Double = 0
    @AppStorage(CoachSidebarLayout.collapsedKey) private var collapsed = false
    /// The system bars are on iPhone Duo's side rail, not along the top.
    @State private var hasSideRail = false

    /// The sidebar's widths, or nil where the list is a drawer.
    private var metrics: CoachSidebarLayout.Metrics? {
        guard sizeClass == .regular else { return nil }
        return CoachSidebarLayout.Metrics(container: fold.width, hinge: fold.hinge)
    }

    var body: some View {
        let metrics = metrics
        let width = metrics?.width(stored: CGFloat(storedWidth))
            ?? CoachSidebarLayout.drawerWidth(container: fold.width)
        let placement = CoachPanePlacement(isSplit: metrics != nil, width: width, collapsed: collapsed)
        ZStack(alignment: .topLeading) {
            NavigationStack {
                chat()
                    .modifier(DrawerEdgeSwipe(drawer: drawer, width: width, isEnabled: metrics == nil))
                    .modifier(DrawerSlide(drawer: drawer, placement: placement, isActive: hasSideRail))
                    .toolbar { toolbar(placement) }
            }
            .modifier(DrawerSlide(drawer: drawer, placement: placement, isActive: !hasSideRail))
            .modifier(ConversationPlacement(drawer: drawer, placement: placement))

            // Over the conversation and cut off at its edge, so it shows
            // exactly where the page has slid away.
            ThreadListView(
                selection: selection,
                highlightedThreadId: highlightedThreadId,
                isPane: metrics != nil,
                onPick: { drawer.close() },
                onNewChat: newChat,
                onOpenSettings: openSettings
            )
            .modifier(SidebarPlacement(drawer: drawer, placement: placement))

            if let metrics, !collapsed {
                SidebarEdgeHandle(drawer: drawer, metrics: metrics, width: width, storedWidth: $storedWidth)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.Palette.canvas)
        // A regular width is laid out once the fold has been measured, so the
        // sidebar never opens at a guessed width and jumps.
        .opacity(sizeClass == .regular && fold.width == 0 ? 0 : 1)
        .onChange(of: metrics != nil) { _, _ in drawer.reset() }
        .onGeometryChange(for: Bool.self) { proxy in
            ChatLayoutRules.hasSideRail(
                insets: proxy.safeAreaInsets,
                regularWidth: sizeClass == .regular,
                isPad: UIDevice.current.userInterfaceIdiom == .pad
            )
        } action: { hasSideRail = $0 }
    }

    @ToolbarContentBuilder
    private func toolbar(_ placement: CoachPanePlacement) -> some ToolbarContent {
        // Both live on the conversation, so iPhone Duo puts them on the side
        // rail on both displays.
        // The side rail lists trailing items top down, so threads comes first
        // there; in a navigation bar it is the leading button.
        ToolbarItem(placement: hasSideRail ? .primaryAction : .topBarLeading) {
            Button {
                toggleThreads(placement)
            } label: {
                Label { Text(threadsLabel(placement)) } icon: { Image(uiImage: ThreadsGlyph.image) }
            }
            .tint(Theme.Palette.ink)
            .accessibilityIdentifier("coach-threads")
        }
        ToolbarItem(placement: .primaryAction) {
            Button(action: newChat) {
                Label("New chat", systemImage: "square.and.pencil")
            }
            .tint(Theme.Palette.ink)
            .accessibilityIdentifier("coach-new-chat")
        }
    }

    private func threadsLabel(_ placement: CoachPanePlacement) -> String {
        guard placement.isSplit else { return "Conversations" }
        return collapsed ? "Show conversations" : "Hide conversations"
    }

    private func toggleThreads(_ placement: CoachPanePlacement) {
        if placement.isSplit {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { collapsed.toggle() }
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
}

/// Two lines, the lower one shorter: the conversations button. Drawn as a
/// template image so the system treats it like a symbol (tint, the side rail).
private enum ThreadsGlyph {
    static let image: UIImage = {
        let size = CGSize(width: 24, height: 24)
        return UIGraphicsImageRenderer(size: size).image { _ in
            UIColor.black.setFill()
            UIBezierPath(roundedRect: CGRect(x: 2, y: 7.5, width: 20, height: 2), cornerRadius: 1).fill()
            UIBezierPath(roundedRect: CGRect(x: 2, y: 14.5, width: 13, height: 2), cornerRadius: 1).fill()
        }
        .withRenderingMode(.alwaysTemplate)
    }()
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
            .accessibilityHidden(placement.isSplit ? placement.collapsed : !drawer.isOpen)
            .environment(\.coachSidebarShown, placement.isSplit ? !placement.collapsed : drawer.isOpen)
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

/// Slides the conversation off the drawer. While the drawer shows, the page
/// is dimmed and a tap or a drag on it puts it back.
///
/// It is applied twice and active once. On an ordinary iPhone the whole
/// navigation stack slides, bar and all. Beside iPhone Duo's side rail the
/// stack stays put and the page inside it slides: a stack moved under the rail
/// is given a wider safe area by the system and rewraps on every frame.
private struct DrawerSlide: ViewModifier {
    let drawer: CoachDrawerModel
    let placement: CoachPanePlacement
    let isActive: Bool
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let slides = isActive && !placement.isSplit
        content
            .background(Theme.Palette.canvas)
            .overlay {
                if slides, drawer.isRevealed { scrim }
            }
            .offset(x: slides ? drawer.offset : 0)
    }

    private var scrim: some View {
        let progress = drawer.progress(width: placement.width)
        return Color.black
            .opacity((colorScheme == .dark ? 0.45 : 0.22) * progress)
            .overlay(alignment: .leading) {
                // The page's edge, so it reads as a sheet over the list.
                Rectangle()
                    .fill(Theme.Palette.ink3)
                    .frame(width: 1 / UIScreen.main.scale)
                    .opacity(progress)
            }
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture { drawer.close() }
            .gesture(
                DragGesture(minimumDistance: 6, coordinateSpace: .global)
                    .onChanged { drawer.drag(translation: $0.translation.width, width: placement.width) }
                    .onEnded { drawer.endDrag(velocity: $0.velocity.width, width: placement.width) }
            )
            .accessibilityElement()
            .accessibilityLabel("Close conversations")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { drawer.close() }
    }
}

/// A drag that starts at the screen's leading edge opens the drawer and
/// follows the finger. Only a touch that lands in the edge strip is ever
/// considered, and only once it moves sideways, so a chart, a table or a code
/// block that scrolls sideways keeps every drag that starts on it, text
/// selection is untouched, and a vertical scroll that starts at the edge still
/// scrolls. It sits on the conversation's root page, so a page pushed over it
/// keeps the system's back swipe.
private struct DrawerEdgeSwipe: ViewModifier {
    let drawer: CoachDrawerModel
    let width: CGFloat
    /// Off beside a sidebar, where there is no drawer to open.
    let isEnabled: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(DrawerEdgePan(drawer: drawer, width: width, isEnabled: isEnabled))
        } else {
            // Earlier systems open the drawer with the threads button.
            content
        }
    }
}

/// When a touch may open the drawer.
enum DrawerEdgeRules {
    /// How far in from the leading edge a drag may start.
    static let strip: CGFloat = 24

    static func startsInStrip(x: CGFloat) -> Bool { x <= strip }

    /// A drag opens the drawer when it heads right more than it heads up or down.
    static func opens(velocity: CGVector) -> Bool {
        velocity.dx > 0 && velocity.dx > abs(velocity.dy)
    }
}

@available(iOS 18.0, *)
private struct DrawerEdgePan: UIGestureRecognizerRepresentable {
    let drawer: CoachDrawerModel
    let width: CGFloat
    let isEnabled: Bool

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        recognizer.isEnabled = isEnabled
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let space = recognizer.view?.window
        switch recognizer.state {
        case .began, .changed:
            drawer.drag(translation: recognizer.translation(in: space).x, width: width)
        case .ended:
            drawer.endDrag(velocity: recognizer.velocity(in: space).x, width: width)
        case .cancelled, .failed:
            drawer.endDrag(velocity: 0, width: width)
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            DrawerEdgeRules.startsInStrip(x: touch.location(in: touch.window).x)
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view?.window)
            return DrawerEdgeRules.opens(velocity: CGVector(dx: velocity.x, dy: velocity.y))
        }

        /// A scroll view under the edge strip waits to see whether this is the
        /// drawer's drag; it scrolls as soon as this one declines.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer
        }
    }
}

/// The sidebar's trailing edge: drag it to resize the list. It snaps onto the
/// fold with a tick, double-tap returns it to the default, and VoiceOver
/// adjusts it in steps.
private struct SidebarEdgeHandle: View {
    let drawer: CoachDrawerModel
    let metrics: CoachSidebarLayout.Metrics
    let width: CGFloat
    @Binding var storedWidth: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragStart: CGFloat?
    @State private var snaps = 0

    private static let hitWidth: CGFloat = 24
    private static let step: CGFloat = 40

    var body: some View {
        let shown = drawer.liveSidebarWidth ?? width
        Color.clear
            .frame(width: Self.hitWidth)
            .frame(maxHeight: .infinity)
            .overlay {
                Capsule()
                    .fill(dragStart == nil ? Theme.Palette.ink3 : Theme.Palette.ink2)
                    .frame(width: dragStart == nil ? 4 : 5, height: dragStart == nil ? 36 : 48)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: dragStart == nil)
            }
            .contentShape(Rectangle())
            .offset(x: shown - Self.hitWidth / 2)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = dragStart ?? width
                        dragStart = start
                        move(to: metrics.resting(start + value.translation.width), from: shown)
                    }
                    .onEnded { _ in
                        storedWidth = Double(drawer.liveSidebarWidth ?? width)
                        drawer.liveSidebarWidth = nil
                        dragStart = nil
                    }
            )
            .onTapGesture(count: 2) {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { storedWidth = 0 }
            }
            .sensoryFeedback(.alignment, trigger: snaps)
            .accessibilityElement()
            .accessibilityLabel("Conversations width")
            .accessibilityValue("\(Int(shown.rounded())) points")
            .accessibilityAdjustableAction { direction in
                let next = metrics.resting(shown + (direction == .increment ? Self.step : -Self.step))
                storedWidth = Double(next)
            }
            .accessibilityIdentifier("coach-sidebar-edge")
    }

    /// Follows the finger; a jump onto or off the fold is eased and ticks.
    private func move(to next: CGFloat, from current: CGFloat) {
        guard next != current else { return }
        let jumps = metrics.isOnFold(next) != metrics.isOnFold(current)
        if jumps { snaps += 1 }
        withAnimation(jumps && !reduceMotion ? .snappy(duration: 0.22) : nil) {
            drawer.liveSidebarWidth = next
        }
    }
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
