import PhotosUI
import SwiftUI

/// Non-observed staging buffer: token arrival does not invalidate the view.
/// Only the bounded flush updates the visible transcript.
private final class ChatStreamBuffer {
    var pending = ""
}

struct ChatView: View {
    let initialTitle: String?

    @Environment(\.api) private var api
    @Environment(\.chatInFlight) private var chatInFlight
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL
    @Environment(\.paneGeometry) private var pane
    @Environment(\.coachPaneTop) private var paneTop
    @Environment(\.coachSidebarEdge) private var sidebarEdge
    @Environment(\.coachPageCovered) private var isCovered
    private let conversation: UUID?
    private let onComposerInteraction: (() -> Void)?
    @State private var threadId: Int?
    @State private var rows: [ChatRow] = []
    @State private var currentTitle: String?
    @State private var input: String = ""
    /// Width the composer field was last laid out at. A multi-line field keeps the
    /// height it measured at its first width, so a draft injected while the
    /// screen is still settling would leave it too tall.
    @State private var composerFieldWidth: CGFloat = 0
    /// Bumped on submit to rebuild the field; see `submit()`.
    @State private var composerResetCount = 0
    @State private var hasSideRail = false
    /// Identifies the running dropped-reply recovery. Bumping it (on a send, a
    /// history refresh or "Stop waiting") makes an older probe loop stand down
    /// without touching rows or in-flight state.
    @State private var recoveryGeneration = 0
    @State private var isSending = false
    /// History reloads still running. The queue waits for them so a follow-up
    /// never starts against stale message IDs.
    @State private var reloadsInFlight = 0
    /// Set when a refresh after a recovered turn failed. Queued messages stay
    /// put until a reload applies, so none starts against stale message IDs.
    @State private var needsHistoryRefresh = false
    /// Messages sent while a reply was running. Per ChatView instance; each
    /// thread gets its own view, so leaving the thread discards the queue.
    @State private var queue = ChatSendQueue<ChatSubmission>()
    private let chatModel = CoachModelStore.shared
    @State private var showModelPicker = false
    @State private var queuedModelConfirmation: QueuedModelConfirmation?
    @State private var showQueuedModelConfirmation = false
    @State private var loadError: String?
    @State private var sendError: String?
    /// What the current send error offers (Retry, Provider keys). Its actions
    /// show only while `sendError` still says its message.
    @State private var sendFailure: ChatSendFailure?
    @State private var showProviderKeys = false
    /// Stored failed turns whose question was sent again from here, and the
    /// one being sent again now; see `retryFailedTurn`.
    @State private var retriedFailedTurns: Set<Int> = []
    @State private var retryingFailedTurn: Int?
    @State private var didLoadInitial = false
    /// The first frame showed a cached transcript (`ChatTranscriptCache`).
    @State private var openedFromCache = false
    @Environment(\.chatTranscripts) private var transcripts
    /// The first history load. Not tied to the view's `.task`: the split view
    /// can re-host this view as it collapses, cancelling that task mid-request,
    /// and a cancelled first load used to leave the conversation blank (canvas
    /// and composer only) until it was reopened.
    @State private var initialLoad: Task<Void, Never>?
    /// Shown when the first load is slow, so an empty canvas is never mistaken
    /// for an empty conversation.
    @State private var showsLoadingCue = false
    @State private var streamingAssistant: StreamingAssistant?
    /// The live reply's answer text and the narration folded out of it.
    @State private var streamText = CoachStreamText()
    @State private var streamBuffer = ChatStreamBuffer()
    @State private var streamFlushTask: Task<Void, Never>?
    @State private var activeTools: [LiveToolActivity] = []
    /// The running send, so Stop can cancel it.
    @State private var sendTask: Task<Void, Never>?
    /// The turn whose reply is streaming now; Stop is offered while it is set.
    @State private var stoppableTurn: UUID?
    /// Bumped when a turn starts. A stopped turn's history re-read applies
    /// only while this still has the value it started with, so it can never
    /// replace a newer turn with an older snapshot.
    @State private var turnGeneration = 0
    /// Stop's decision for the reply in flight, and the turns stopped here.
    /// Only those get a stopped placeholder when history shows their question
    /// with no visible answer: an unanswered question alone does not prove a
    /// stop (a truncated reply whose row is a hidden tool call looks the
    /// same), so it is never inferred.
    @State private var stopState = ChatStopState()
    @State private var recoveryStatus: RecoveryStatus?
    @State private var showAbandonRecoveryConfirmation = false
    @State private var photoPickerItems: [PhotosPickerItem] = []
    @State private var pendingImages: [PendingChatImage] = []
    @State private var isPreparingImages = false
    @State private var selectedAttachment: ChatAttachment?
    @State private var attachmentCache = ChatAttachmentCache()
    @State private var scrollState = ChatScrollState()
    @State private var jumpRequest = 0
    /// Where the scroll content starts, in global y, before any scrolling.
    /// With `paneTop` it places the opening and the follow-ups on the pane's
    /// rhythm and keeps inline charts off the portrait fold.
    @State private var contentTopGlobal: CGFloat?
    /// The visible height of the transcript, so a short conversation can put
    /// its follow-ups just above the composer instead of leaving a void.
    @State private var viewportFill: CGFloat = 0
    @State private var openingHeaderHeight: CGFloat = 0
    @State private var transcriptHeight: CGFloat = 0
    @State private var followUpsHeight: CGFloat = 0
    /// A message is waiting for a model change to finish saving.
    @State private var savingModelBeforeSend = false
    /// The opening's heading: rounded semibold 26, scaled like a title.
    @ScaledMetric(relativeTo: .title) private var openingHeadingSize: CGFloat = 26
    @FocusState private var isComposerFocused: Bool

    private struct QueuedModelConfirmation {
        let id: UUID
        let epoch: Int
        let model: CoachModelOption
    }

    /// `initialDraft` only pre-fills the composer; nothing is sent until the user taps send.
    /// `conversation` identifies a new chat to its container (CoachView), which
    /// is told the thread id once the server assigns one.
    /// Fixed transcript for previews and rendering tests; skips the network.
    struct Seed {
        var messages: [ChatMessage] = []
        var sending = false
        var tools: [LiveToolActivity] = []
        /// A question sent but not answered yet.
        var pendingQuestion: String?
        /// Narration already folded into the live work log.
        var notes: [String] = []
        /// Answer text streaming now.
        var streaming: String?
    }

    init(threadId: Int?, initialTitle: String?, initialDraft: String? = nil, conversation: UUID? = nil,
         seed: Seed? = nil, cached: ChatThreadDetail? = nil, onComposerInteraction: (() -> Void)? = nil) {
        self.initialTitle = initialTitle
        self.conversation = conversation
        self.onComposerInteraction = onComposerInteraction
        self._threadId = State(initialValue: threadId)
        self._input = State(initialValue: initialDraft ?? "")
        if seed == nil, let cached {
            // A transcript opened before: shown in the first frame, then
            // refreshed by the usual history load.
            self._rows = State(initialValue: Self.historyRows(cached.messages))
            self._currentTitle = State(initialValue: cached.thread.title)
            self._openedFromCache = State(initialValue: true)
        }
        if let seed {
            var seeded = seed.messages.map { ChatRow.persisted($0) }
            if let question = seed.pendingQuestion {
                seeded.append(.optimistic(id: UUID(), content: question, attachments: []))
            }
            if seed.sending { seeded.append(.typing) }
            if let streaming = seed.streaming { seeded.append(.streaming(id: UUID(), content: streaming)) }
            self._rows = State(initialValue: seeded)
            self._isSending = State(initialValue: seed.sending)
            self._stoppableTurn = State(initialValue: seed.sending ? UUID() : nil)
            self._activeTools = State(initialValue: seed.tools)
            var text = CoachStreamText()
            if !seed.notes.isEmpty {
                text.append(seed.notes.joined(separator: "\n\n"))
                text.toolStarted()
            }
            self._streamText = State(initialValue: text)
            self._didLoadInitial = State(initialValue: true)
        }
    }

    /// The opening's questions. A tap asks it.
    static let starterPrompts: [String] = [
        "Why is my recovery where it is today?",
        "How did my running week compare to last month?",
        "Build a 3-day plan around this week’s recovery."
    ]

    /// Offered under a conversation's first answer. A tap asks it.
    static let followUpPrompts: [String] = [
        "What should today’s training look like?",
        "Compare this week with my 30-day average"
    ]

    struct StreamingAssistant {
        let id: UUID
        var text: String
    }

    enum RecoveryStatus: Equatable {
        case checking
        case waiting
    }

    enum ChatRow: Identifiable, Hashable {
        case persisted(ChatMessage)
        case optimistic(id: UUID, content: String, attachments: [PendingChatImage])
        case streaming(id: UUID, content: String)
        case completed(id: UUID, message: ChatMessage)
        case sent(id: UUID, content: String, attachments: [PendingChatImage])
        case typing

        var id: String {
            switch self {
            case .persisted(let m): return "p-\(m.id)"
            case .optimistic(let id, _, _): return "o-\(id.uuidString)"
            case .streaming(let id, _): return "s-\(id.uuidString)"
            case .completed(let id, _): return "c-\(id.uuidString)"
            case .sent(let id, _, _): return "o-\(id.uuidString)"
            case .typing: return "typing"
            }
        }

        /// A user message opens a new turn; extra space above it separates turns.
        var startsTurn: Bool {
            switch self {
            case .persisted(let m): return m.role == .user
            case .optimistic, .sent: return true
            case .streaming, .completed, .typing: return false
            }
        }
    }

    /// The one pair of text edges the conversation, banners and composer share.
    private var insets: CoachInsets { CoachInsets.chat(pane: pane) }

    var body: some View {
        messagesList
            .environment(\.failedTurnRetry, FailedTurnRetryContext(
                retried: retriedFailedTurns,
                retrying: retryingFailedTurn,
                busy: isBusy || hasUnresolvedTurn || isPreparingImages,
                perform: { retryFailedTurn($0) }
            ))
            .onChange(of: isComposerFocused) { _, focused in
                if focused { onComposerInteraction?() }
            }
            .trackScreen("coach.chat", tab: "coach")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .canvasBackground()
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    // While checking, the reply shows as the usual inline
                    // "Coach · Working" row; the bar only appears once the
                    // reply is overdue and the person may want to act.
                    if recoveryStatus == .waiting {
                        recoveryBar(.waiting)
                    }
                    if let loadError, !rows.isEmpty {
                        sendErrorBanner("History couldn’t refresh. Your current reply is still shown. \(loadError)", onDismiss: { self.loadError = nil })
                    }
                    if let sendError {
                        sendErrorBanner(sendError)
                    }
                    if savingModelBeforeSend {
                        notice("Saving model…") { EmptyView() }
                            .accessibilityIdentifier("chat-saving-model")
                    }
                    if queuePaused && !queue.isEmpty {
                        queuePausedBar
                    }
                    composer
                }
                .background(Theme.Palette.canvas.ignoresSafeArea())
                .overlay(alignment: .top) {
                    JumpToLatestButton(scroll: scrollState, hidden: rows.isEmpty && queue.isEmpty) {
                        jumpRequest += 1
                    }
                    .offset(y: -54)
                }
            }
        // iPhone Duo draws its system bars on a side rail on both displays, so
        // the bottom inset holds no home indicator and only leaves a gap under
        // the composer. Ordinary iPhones keep it. Keyboard avoidance is kept.
        .ignoresSafeArea(.container, edges: hasSideRail ? .bottom : [])
        .onGeometryChange(for: Bool.self) { proxy in
            ChatLayoutRules.hasSideRail(
                insets: proxy.safeAreaInsets,
                regularWidth: sizeClass == .regular,
                isPad: UIDevice.current.userInterfaceIdiom == .pad
            )
        } action: { hasSideRail = $0 }
        // The conversation opens on its first question, which is its title;
        // the bar keeps the name for the system (Back, accessibility) but draws none.
        .modifier(PageDrawnTitle(title: currentTitle ?? initialTitle ?? "New chat"))
        .toolbarBackground(Theme.Palette.canvas, for: .navigationBar)
        // Beside the side rail the bar holds nothing (Back and New chat are on
        // the rail), so an opaque bar was only a blank band over the first lines.
        .toolbarBackground(hasSideRail ? .hidden : .visible, for: .navigationBar)
        .toolbar {
            // A navigation-bar item (not `.keyboard`, which floats over the composer),
            // so iPhone Duo's cover display puts it on the side rail with Back/New chat.
            if isComposerFocused {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isComposerFocused = false
                    } label: {
                        Label("Hide keyboard", systemImage: "keyboard.chevron.compact.down")
                    }
                    .accessibilityIdentifier("chat-dismiss-keyboard")
                }
            }
        }
        .task {
            guard !didLoadInitial else { return }
            if initialLoad == nil {
                // Unstructured, so the load always finishes: with the
                // transcript, or with the load error and its Retry.
                initialLoad = Task { @MainActor in
                    await loadHistory()
                    didLoadInitial = true
                    showsLoadingCue = false
                    // recoveryStatus is view-local @State, so it doesn't survive leaving and
                    // reopening this thread; re-arm the bar/send-block from the shared store.
                    if let threadId, chatInFlight.inFlight[threadId] != nil {
                        await reconcileDroppedTurn(baselineMessageId: recoveryBaselineMessageId)
                    }
                }
            }
            // A quick load never flashes the cue.
            try? await Task.sleep(for: .milliseconds(ChatLoadingCue.delayMilliseconds))
            if !Task.isCancelled, !didLoadInitial { showsLoadingCue = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: .chatThreadNeedsRefresh)) { note in
            guard let id = note.object as? Int, id == threadId, !isSending else { return }
            endRecovery()
            // Counted synchronously so the queue cannot start in the gap before
            // the reload task begins; the marker is already gone by now.
            reloadsInFlight += 1
            Task {
                let applied = await loadHistory()
                reloadsInFlight -= 1
                if !applied { needsHistoryRefresh = true }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // A stream that dropped in the background has no local recovery;
            // restart it so queued messages are not blocked behind the marker.
            guard phase == .active, !queue.isEmpty, hasUnresolvedTurn,
                  recoveryStatus == nil, !isSending else { return }
            Task { await reconcileDroppedTurn(baselineMessageId: recoveryBaselineMessageId) }
        }
        .onDisappear {
            // A message waiting on a model save must not go out later from a
            // conversation no longer on screen. A reply already running keeps
            // going (it is recovered when the conversation reopens).
            if savingModelBeforeSend { sendTask?.cancel() }
        }
        .onChange(of: drainReady) { _, ready in
            if ready { Task { await sendNextQueued() } }
        }
        .onChange(of: photoPickerItems) { _, items in
            guard !items.isEmpty else { return }
            onComposerInteraction?()
            Task { await prepareSelectedPhotos(items) }
        }
        .sheet(isPresented: $showProviderKeys) {
            NavigationStack {
                ProviderKeysView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showProviderKeys = false }
                        }
                    }
            }
        }
        .sheet(item: $selectedAttachment) { attachment in
            ChatAttachmentViewer(
                attachment: attachment,
                api: api,
                cache: attachmentCache
            )
        }
        .confirmationDialog(
            "Stop waiting for this reply?",
            isPresented: $showAbandonRecoveryConfirmation,
            titleVisibility: .visible
        ) {
            Button("Stop waiting", role: .destructive) {
                abandonRecovery()
            }
            Button("Keep checking", role: .cancel) {}
        } message: {
            Text("The reply may still be running. Sending another message could overlap it.")
        }
    }

    /// One sentence on the text edge and ink text buttons: no tinted box.
    private func notice<Actions: View>(_ text: String, @ViewBuilder actions: () -> Actions) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(text)
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 20) { actions() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, insets.leading)
        .padding(.trailing, insets.trailing)
        .padding(.top, 8)
        .accessibilityElement(children: .contain)
    }

    private func recoveryBar(_ status: RecoveryStatus) -> some View {
        notice(status == .checking ? "Checking for reply…" : "Reply is still running…") {
            if status == .waiting {
                InkTextButton("Check now") {
                    Task {
                        await reconcileDroppedTurn(
                            baselineMessageId: recoveryBaselineMessageId
                        )
                    }
                }
                InkTextButton("Stop waiting") {
                    showAbandonRecoveryConfirmation = true
                }
            }
        }
    }

    private var queuePausedBar: some View {
        notice(queuedModelNeedsConfirmation ? "Confirm the model for the next queued message." : "Queued messages paused.") {
            InkTextButton("Resume") { Task { await resumeQueue() } }
                .disabled(chatModel.confirmedOption == nil)
            InkTextButton("Clear") { queue.clear() }
        }
        .confirmationDialog(
            "Send queued message with this model?",
            isPresented: $showQueuedModelConfirmation,
            titleVisibility: .visible,
            presenting: queuedModelConfirmation
        ) { confirmation in
            Button("Send with \(confirmation.model.label)") {
                guard queue.epoch == confirmation.epoch,
                      chatModel.confirmedOption?.id == confirmation.model.id,
                      queue.confirmModel(confirmation.model.id, forFirst: confirmation.id)
                else { return }
                queue.resume()
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This message was queued for a different model.")
        }
    }

    private func sendErrorBanner(_ text: String, onDismiss: (() -> Void)? = nil) -> some View {
        let actions = onDismiss == nil && sendFailure?.message == text ? sendFailure?.actions ?? [] : []
        return notice(text) {
            if actions.contains(.retry) {
                InkTextButton("Retry") { Task { await retryFailedSend() } }
                    .disabled(bannerRetryTarget == nil)
                    .accessibilityHint("Sends your message again")
                    .accessibilityIdentifier("chat-send-retry")
            }
            if actions.contains(.providerKeys) {
                InkTextButton("Provider keys") { showProviderKeys = true }
                    .accessibilityHint("Opens your model provider keys")
                    .accessibilityIdentifier("chat-send-provider-keys")
            }
            if actions.contains(.refreshModel) || actions.contains(.reconnectChatGPT) {
                InkTextButton(actions.contains(.refreshModel) ? "Choose a model" : "Check connection") {
                    showModelPicker = true
                }
                .disabled(isSending || chatModel.isSaving)
            }
            ForEach(actions.compactMap { action -> URL? in
                if case .viewUsage(let url) = action { return url }
                return nil
            }, id: \.self) { url in
                InkTextButton("View ChatGPT usage") { openURL(url) }
            }
            InkTextButton("Dismiss") {
                if let onDismiss { onDismiss() } else { sendError = nil }
            }
            .accessibilityLabel("Dismiss error")
        }
    }

    private static let bottomAnchorId = "chat-bottom"
    private static let scrollSpace = "chat-scroll"


    private func loadErrorCard(_ loadError: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Couldn’t load this conversation.")
                .typeRole(.rowLabel)
                .foregroundStyle(Theme.Palette.ink)
            Text(loadError)
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
            InkTextButton("Retry") { Task { await loadHistory() } }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, insets.leading)
        .padding(.trailing, insets.trailing)
        .padding(.top, 24)
    }

    @ViewBuilder
    private var messagesList: some View {
        if rows.isEmpty, queue.isEmpty, let loadError {
            loadErrorCard(loadError)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if rows.isEmpty && queue.isEmpty && threadId != nil && !didLoadInitial {
            // History is on its way: the canvas and the composer, and after a
            // moment one quiet line saying so, nothing shaped like text.
            ZStack {
                if showsLoadingCue {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Loading conversation")
                            .typeRole(.rowNote)
                            .foregroundStyle(Theme.Palette.ink2)
                    }
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: showsLoadingCue)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading conversation")
            .accessibilityIdentifier("chat-loading")
        } else if rows.isEmpty && queue.isEmpty {
            ScrollView {
                emptyAsk
            }
            .scrollDismissesKeyboard(.interactively)
            .modifier(TranscriptViewport(pose: pane?.pose, top: $contentTopGlobal, fill: $viewportFill))
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        LazyVStack(spacing: 0) {
                            if rows.isEmpty, let loadError {
                                loadErrorCard(loadError)
                            }
                            ForEach(Array(Self.turns(rows).enumerated()), id: \.element.id) { index, turn in
                                ChatTurnView(
                                    rows: turn.rows,
                                    portrait: pane?.pose == .portrait,
                                    thinking: index == lastTurnIndex && showsThinkingCue,
                                    activeTools: activeTools,
                                    liveNotes: streamText.notes,
                                    api: api,
                                    cache: attachmentCache,
                                    onAttachmentTap: { selectedAttachment = $0 }
                                )
                                .padding(.top, index > 0 ? 30 : 0)
                                .transition(
                                    .asymmetric(
                                        insertion: .opacity.combined(with: .offset(y: 14)),
                                        removal: .opacity
                                    )
                                )
                            }
                            ForEach(queue.items) { item in
                                QueuedMessageBubble(
                                    draft: item.payload.draft,
                                    isPaused: queuePaused,
                                    onRemove: { queue.remove(item.id) }
                                )
                                .id("q-\(item.id.uuidString)")
                                .padding(.top, 30)
                            }
                        }
                        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: rows.count)
                        .onAppear { ThreadSwitchTrace.transcriptAppeared(thread: threadId, cached: openedFromCache) }
                        // Only a one-turn conversation can show follow-ups, so a
                        // long transcript never writes state as it is estimated.
                        .onGeometryChange(for: CGFloat.self) { [single = Self.turns(rows).count <= 1] proxy in
                            single ? proxy.size.height : 0
                        } action: { transcriptHeight = $0 }
                        if showsFollowUps {
                            // Takes a short conversation down to the composer.
                            Color.clear.frame(height: followUpGap)
                            followUps
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { followUpsHeight = $0 }
                        }
                        Color.clear
                            .frame(height: 1)
                            .id(Self.bottomAnchorId)
                            // Any frame change, including a split-view
                            // relayout, reports where the end now is.
                            .onGeometryChange(for: CGFloat.self) { proxy in
                                proxy.frame(in: .named(Self.scrollSpace)).minY
                            } action: { minY in
                                scrollState.update(bottomEdge: minY)
                            }
                    }
                    .padding(.leading, insets.leading)
                    .padding(.trailing, insets.trailing)
                    .padding(.top, Self.transcriptTop)
                    .padding(.bottom, Theme.Spacing.md)
                    .coordinateSpace(name: FoldClearanceSpace.contentSpace)
                    .environment(\.coachInsets, insets)
                    .environment(\.foldClearance, foldClearance)
                    .frame(maxWidth: ChatLayoutRules.readingColumn)
                    .frame(maxWidth: .infinity)
                }
                .scrollContentBackground(.hidden)
                .coordinateSpace(name: Self.scrollSpace)
                .modifier(TranscriptViewport(pose: pane?.pose, top: $contentTopGlobal, fill: $viewportFill))
                .background {
                    GeometryReader { geometry in
                        Color.clear.onChange(of: geometry.size.height, initial: true) { _, height in
                            scrollState.viewportHeight = height
                        }
                    }
                }
                .modifier(InitialBottomAnchor())
                .modifier(UserScrollSignal { scrollState.userBeganScrolling() })
                .onAppear {
                    // Lazy rows are estimated until drawn; if the transcript
                    // ever ends above the viewport, go back to its end.
                    scrollState.onPastEnd = { proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom) }
                    scrollState.onHoldBottom = { proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom) }
                    if scrollState.takeInitialPosition() {
                        proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom)
                    } else if scrollState.holdBottomIfPinned() {
                        // A split-view reappearance (unfolding moves the
                        // conversation into another column).
                        settleAtEnd(proxy)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: rows.last?.id) { _, newLastId in
                    if let newLastId, scrollState.isAtBottom {
                        withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(newLastId, anchor: .bottom) }
                    }
                }
                .onChange(of: queue.count) { old, new in
                    if new > old, scrollState.isAtBottom {
                        withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom) }
                    }
                }
                .onChange(of: jumpRequest) { _, _ in
                    withAnimation(reduceMotion ? nil : .snappy) { proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom) }
                }
                // Folding or unfolding rewraps every row. Someone reading the
                // latest reply stays on it; someone reading older messages is
                // left where they are.
                .onChange(of: pane) { _, _ in
                    guard scrollState.holdBottomIfPinned() else { return }
                    settleAtEnd(proxy)
                }
                // So does the sidebar beside it showing, hiding or resizing.
                .onChange(of: sidebarEdge) { _, _ in
                    guard scrollState.holdBottomIfPinned() else { return }
                    settleAtEnd(proxy)
                }
            }
        }
    }

    /// Goes to the end now and again as rewrapped rows settle: a split view
    /// resizes its columns over an animation, and lazy rows are measured only
    /// as they draw, so one jump lands short.
    private func settleAtEnd(_ proxy: ScrollViewProxy) {
        proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom)
        Task { @MainActor in
            for delay in ChatScrollState.settleDelaysMilliseconds {
                try? await Task.sleep(for: .milliseconds(delay))
                guard scrollState.isHoldingBottom else { return }
                proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom)
            }
        }
    }

    /// The rows of one turn: a question and what answers it. Rows before the
    /// first question (an answer that opened the thread) form a turn of their own.
    struct Turn: Identifiable {
        let rows: [ChatRow]
        var id: String { rows.first?.id ?? "empty" }
    }

    nonisolated static func turns(_ rows: [ChatRow]) -> [Turn] {
        var result: [[ChatRow]] = []
        for row in rows {
            if row.startsTurn || result.isEmpty { result.append([row]) } else { result[result.count - 1].append(row) }
        }
        return result.map(Turn.init)
    }

    /// Top padding of the transcript's first turn.
    static let transcriptTop: CGFloat = 28

    /// Where the scroll content starts in pane coordinates, once measured.
    private var contentTop: CGFloat? { contentTopGlobal.map { $0 - paneTop } }

    private var lastTurnIndex: Int { Self.turns(rows).count - 1 }

    /// The reply to the last question is still owed but nothing on screen says
    /// so (no live work row): a quiet "Thinking…" under the question.
    private var showsThinkingCue: Bool {
        ChatFollowUpRules.needsThinkingCue(
            rows: rows, awaitingReply: isSending || hasUnresolvedTurn || recoveryStatus != nil)
    }

    private var showsFollowUps: Bool {
        ChatFollowUpRules.showsFollowUps(
            rows: rows,
            busy: isSending || hasUnresolvedTurn || recoveryStatus != nil,
            hasQueue: !queue.isEmpty,
            composerEmpty: ChatComposerRules.showsStarters(text: input, imageCount: pendingImages.count))
    }

    /// Space above the follow-ups: enough to end them just above the composer
    /// when the conversation is short, and never less than a turn's gap.
    private var followUpGap: CGFloat {
        ChatFollowUpRules.gap(viewport: viewportFill, transcript: transcriptHeight, followUps: followUpsHeight,
                              chrome: Self.transcriptTop + Theme.Spacing.md + 1)
    }

    /// Held portrait, inline charts are pushed below the fold band rather
    /// than drawn across it.
    private var foldClearance: FoldClearanceSpace? {
        guard pane?.pose == .portrait, let band = pane?.band, let contentTop else { return nil }
        return FoldClearanceSpace(originY: contentTop, band: band)
    }

    /// Asks a starter or follow-up straight away.
    @MainActor
    private func ask(_ prompt: String) {
        input = prompt
        submit()
    }

    /// One plain line that asks a question: the words, then a quiet `›`.
    private func promptLine(_ prompt: String, color: Color) -> some View {
        Button {
            ask(prompt)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(prompt)
                    .typeRole(.heroCaption)
                    .foregroundStyle(color)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text("›")
                    .typeRole(.heroCaption)
                    .foregroundStyle(Theme.Palette.ink3)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(MarginRowButtonStyle())
        .accessibilityLabel(prompt)
        .accessibilityHint("Asks Coach")
    }

    /// The opening of a new conversation: a heading, what Coach reads, and
    /// three questions. Words only, no cards or chips. It starts on the pane's
    /// rhythm (y 159 beside the fold, 100 folded); held portrait the heading
    /// is on the upper page and the questions start on the lower one, so
    /// nothing sits on the fold.
    private var emptyAsk: some View {
        let layout = ChatOpeningLayout(pane: pane, contentTop: contentTop)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Ask Coach")
                    .font(.system(size: openingHeadingSize, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text("Reads your recovery, sleep, workouts and trends before answering.")
                    .typeRole(.heroCaption)
                    .foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { openingHeaderHeight = $0 }
            if ChatComposerRules.showsStarters(text: input, imageCount: pendingImages.count) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Self.starterPrompts, id: \.self) { prompt in
                        promptLine(prompt, color: Theme.Palette.ink)
                    }
                }
                .padding(.top, layout.startersGap(headerHeight: openingHeaderHeight))
            }
        }
        .padding(.leading, insets.leading)
        .padding(.trailing, insets.trailing)
        .padding(.top, layout.headingPadding)
        .padding(.bottom, Theme.Spacing.md)
        .frame(maxWidth: ChatLayoutRules.readingColumn, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .top)
    }

    /// Two quiet questions under a first answer, just above the composer.
    private var followUps: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Follow up")
                .typeRole(.sectionLabel)
                .foregroundStyle(Theme.Palette.ink2)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 2)
            ForEach(Self.followUpPrompts, id: \.self) { prompt in
                promptLine(prompt, color: Theme.Palette.ink2)
            }
        }
        .frame(maxWidth: ChatTurnLayout.portraitMeasure, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    /// A glass field in the place the capsule would sit, with the model as a
    /// quiet link under it. Send is ink only when there is something to send.
    private var composer: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if !pendingImages.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(pendingImages) { image in
                                ZStack(alignment: .topTrailing) {
                                    if let thumbnail = image.image {
                                        Image(uiImage: thumbnail)
                                            .resizable()
                                            .aspectRatio(contentMode: .fill)
                                            .frame(width: 54, height: 54)
                                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    Button {
                                        removePendingImage(image.id)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 18))
                                            .foregroundStyle(Theme.Palette.ink)
                                            .background(Circle().fill(Theme.Palette.canvas))
                                            .frame(width: 44, height: 44)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .offset(x: 13, y: -13)
                                    .accessibilityLabel("Remove selected image")
                                }
                                .padding(.top, 13)
                                .padding(.trailing, 13)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }

                if isPreparingImages {
                    HStack(spacing: 7) {
                        ProgressView().controlSize(.mini)
                        Text("Preparing images…")
                            .typeRole(.rowNote)
                            .foregroundStyle(Theme.Palette.ink2)
                    }
                    .padding(.horizontal, 16)
                }

                // Bottom-aligned, so Attach and Send stay beside the last line
                // when a long draft or large text grows the field.
                HStack(alignment: .bottom, spacing: 0) {
                    PhotosPicker(
                        selection: $photoPickerItems,
                        maxSelectionCount: max(1, 3 - pendingImages.count),
                        matching: .images
                    ) {
                        Image(systemName: "plus")
                            .font(.system(size: 20, weight: .regular))
                            .foregroundStyle(Theme.Palette.ink)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(isPreparingImages || pendingImages.count >= 3 || isCovered)
                    .opacity(pendingImages.count >= 3 ? 0.4 : 1)
                    .accessibilityLabel("Attach photos")
                    .accessibilityValue("\(pendingImages.count) of 3 selected")
                    .accessibilityHidden(isCovered)

                    TextField("Message Coach", text: $input,
                              prompt: Text("Ask Coach")
                                  .foregroundColor(Theme.Palette.ink2),
                              axis: .vertical)
                        // The draft scales with the text-size setting like the
                        // transcript; past the limit the field scrolls.
                        .font(Theme.TypeRole.heroCaption.font(dynamicTypeSize))
                        .foregroundStyle(Theme.Palette.ink)
                        .tint(Theme.Palette.ink)
                        .lineLimit(ChatComposerRules.lineLimit(dynamicTypeSize))
                        .textFieldStyle(.plain)
                        .focused($isComposerFocused)
                        .id(ComposerFieldIdentity(width: Int(composerFieldWidth.rounded()), resets: composerResetCount))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 8)
                        .accessibilityIdentifier("chat-message-input")

                    // The model, as its maker's mark, between the field and
                    // Send: one line of chrome instead of a second line below.
                    CoachModelPicker(disabled: isSending, compact: !input.isEmpty,
                                     store: chatModel, presenting: $showModelPicker)
                        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: input.isEmpty)

                    composerAction
                        .sensoryFeedback(.impact(weight: .light), trigger: isSending) { _, sending in sending }
                }
                .padding(.horizontal, 4)
            }
            .padding(.vertical, pendingImages.isEmpty && !isPreparingImages ? 3 : 8)
            .frame(minHeight: 50)
            .coachGlass(in: RoundedRectangle(cornerRadius: 25, style: .continuous))
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                // Replacing the field drops focus; give it back if it had it.
                let hadFocus = isComposerFocused
                composerFieldWidth = width
                if hadFocus { Task { @MainActor in isComposerFocused = true } }
            }
        }
        .padding(.leading, insets.leading)
        .padding(.trailing, insets.trailing)
        .padding(.top, 8)
        .padding(.bottom, composerBottomInset)
        .frame(maxWidth: ChatLayoutRules.readingColumn)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat-composer")
    }

    /// Send, Queue, or Stop while a reply streams and there is nothing to queue.
    @ViewBuilder
    private var composerAction: some View {
        switch ChatComposerRules.action(canSubmit: canSend, isBusy: isBusy,
                                        canStop: stoppableTurn != nil || savingModelBeforeSend) {
        case .stop:
            Button {
                stopReply()
            } label: {
                ZStack {
                    Circle().fill(Theme.Palette.button)
                    Image(systemName: "stop.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.Palette.buttonInk)
                }
                .frame(width: 36, height: 36)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(ChatPressStyle())
            .accessibilityLabel("Stop reply")
            .accessibilityIdentifier("chat-stop-reply")
        case .send, .queue:
            let queues = isBusy
            Button {
                submit()
            } label: {
                ZStack {
                    Circle()
                        .fill(canSend ? Theme.Palette.button : Theme.Palette.ground)
                    Image(systemName: queues ? "text.append" : "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(canSend ? Theme.Palette.buttonInk : Theme.Palette.ink3)
                }
                .frame(width: 36, height: 36)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(ChatPressStyle())
            .disabled(!canSend)
            .accessibilityLabel(queues ? "Queue message" : "Send message")
        }
    }

    /// Stops the streaming reply, as the web client's Stop does: the request
    /// is cancelled, which aborts the turn on the server.
    @MainActor
    private func stopReply() {
        // Still waiting for a model change to save: nothing has gone out, so
        // Stop ends only the wait (the save carries on) and the message comes
        // back to the composer with the queue paused.
        if savingModelBeforeSend {
            queue.pause()
            sendTask?.cancel()
            return
        }
        // Decided now, from the thread id known now, with the queue paused;
        // events the stream already delivered cannot change it.
        guard stoppableTurn != nil, stopState.stop(queue: &queue) != nil else { return }
        sendTask?.cancel()
    }

    /// The message box ends 32 pt above the pane bottom beside the rail (24
    /// folded), or 16 above the tab bar when it is along the bottom edge.
    private var composerBottomInset: CGFloat {
        if hasSideRail { return pane?.pose == .folded ? PaneGeometry.foldedInset : PaneGeometry.capsuleBottomInset }
        return pane?.pose == .portrait ? 16 : 8
    }

    private var canSend: Bool {
        chatModel.visibleOption != nil && ChatComposerRules.canSubmit(
            text: input,
            imageCount: pendingImages.count,
            isPreparingImages: isPreparingImages
        )
    }

    private var queuePaused: Bool {
        queue.isHalted || needsHistoryRefresh || queuedModelNeedsConfirmation
    }

    private var queuedModelNeedsConfirmation: Bool {
        guard let model = chatModel.confirmedOption else { return false }
        return queue.firstNeedsModelConfirmation(currentModelPref: model.id)
    }

    /// Resuming after a failed reload re-runs it first; the queue stays paused
    /// (with the history error shown) unless the transcript was applied.
    @MainActor
    private func resumeQueue() async {
        let epoch = queue.epoch
        let account = chatModel.account
        if needsHistoryRefresh {
            guard await loadHistory() else { return }
        }
        // Cleared or halted again while the reload ran: that is a different
        // queue now, and it needs its own Resume.
        guard account == chatModel.account, queue.epoch == epoch, let model = chatModel.confirmedOption else { return }
        if let first = queue.items.first, queue.firstNeedsModelConfirmation(currentModelPref: model.id) {
            queuedModelConfirmation = .init(id: first.id, epoch: epoch, model: model)
            showQueuedModelConfirmation = true
            return
        }
        queue.resume()
    }

    private var isBusy: Bool {
        queue.shouldQueueNewMessage(isSending: isSending, isRecovering: recoveryStatus != nil)
    }

    /// A turn that dropped while the app was backgrounded stays marked until it
    /// is reconciled; sending another message over it could overlap the reply.
    private var hasUnresolvedTurn: Bool {
        guard let threadId else { return false }
        return chatInFlight.inFlight[threadId] != nil
    }

    private var drainReady: Bool {
        chatModel.confirmedOption != nil && !queuedModelNeedsConfirmation && !hasUnresolvedTurn
            && reloadsInFlight == 0 && !needsHistoryRefresh && queue.shouldDrain(
            isSending: isSending,
            isRecovering: recoveryStatus != nil,
            isPreparingImages: isPreparingImages
        )
    }

    /// Sends now when idle; otherwise the message waits in the queue and the
    /// composer is freed for the next one.
    @MainActor
    private func submit() {
        guard canSend, let model = chatModel.visibleOption else { return }
        let draft = ChatDraft(text: input, images: pendingImages)
        let submission = ChatSubmission(draft: draft, modelPref: model.id)
        input = ""
        pendingImages = []
        // A vertical TextField can keep showing text it has not finalised
        // (dictation, an inline prediction) after its binding is cleared, so the
        // sent message stays visible in the composer. A fresh field starts empty.
        let hadFocus = isComposerFocused
        composerResetCount &+= 1
        if hadFocus { Task { @MainActor in isComposerFocused = true } }
        if isBusy {
            queue.enqueue(submission)
        } else {
            sendError = nil
            isSending = true
            // Sending directly ends a Stop's pause of the (empty) queue, so
            // follow-ups typed during this reply queue and send as usual.
            if queue.isEmpty { queue.resume() }
            let account = chatModel.account
            sendTask = Task { _ = await send(submission, fromQueue: false, account: account) }
        }
    }

    @MainActor
    private func sendNextQueued() async {
        guard drainReady, let next = queue.popNext() else { return }
        // Its own task, so Stop cancels the send and nothing else.
        isSending = true
        let account = chatModel.account
        let task = Task { _ = await send(next.payload, fromQueue: true, account: account) }
        sendTask = task
        await task.value
    }

    @MainActor
    private func prepareSelectedPhotos(_ items: [PhotosPickerItem]) async {
        isPreparingImages = true
        defer {
            isPreparingImages = false
            photoPickerItems = []
        }

        do {
            var additions: [PendingChatImage] = []
            for item in items {
                try Task.checkCancellation()
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw ChatImageProcessingError.invalidImage
                }
                try Task.checkCancellation()
                additions.append(try ChatImageNormalizer.normalize(data))
            }
            try Task.checkCancellation()
            guard pendingImages.count + additions.count <= 3 else {
                sendError = "You can attach up to 3 images."
                return
            }
            pendingImages.append(contentsOf: additions)
            sendError = nil
        } catch is CancellationError {
            return
        } catch {
            sendError = (error as? LocalizedError)?.errorDescription ?? "That photo could not be prepared."
        }
    }

    private func removePendingImage(_ id: UUID) {
        pendingImages.removeAll { $0.id == id }
        sendError = nil
    }

    private var latestPersistedMessageId: Int? {
        rows.reversed().compactMap { row -> Int? in
            // Stopped placeholders carry a negative id; they are not server rows.
            if case .persisted(let message) = row, message.id > 0 { return message.id }
            return nil
        }.first
    }

    private var recoveryBaselineMessageId: Int? {
        guard
            let threadId,
            let turn = chatInFlight.inFlight[threadId]
        else { return latestPersistedMessageId }
        return turn.baselineMessageId
    }

    /// Returns true only when the refreshed transcript was applied.
    @MainActor
    @discardableResult
    private func loadHistory() async -> Bool {
        guard let threadId else { return false }
        reloadsInFlight += 1
        defer { reloadsInFlight -= 1 }
        loadError = nil
        do {
            ThreadSwitchTrace.mark("history requested", thread: threadId)
            let detail = try await ChatService(api: api).threadDetail(id: threadId)
            ThreadSwitchTrace.mark("history decoded", thread: threadId)
            transcripts?.store(detail, for: threadId)
            // A refresh that matches what is shown (a cached transcript) must
            // not redraw it.
            let fresh = Self.historyRows(detail.messages, placeholders: stopState.placeholders(in: detail.messages))
            if fresh != rows { rows = fresh }
            // A turn still running server-side is not persisted yet; keep the
            // user's own message visible until history catches up.
            if !isSending,
               let pending = ChatRecovery.pendingUserText(
                   history: detail.messages, turn: chatInFlight.inFlight[threadId]) {
                rows.append(.optimistic(id: UUID(), content: pending, attachments: []))
            }
            currentTitle = detail.thread.title
            // In-flight removal is NOT owned here. The live turn clears it in
            // send() on done/error; a turn recovered after backgrounding is
            // cleared by CoachApp.reconcileInFlight once it is terminal. A bare
            // history fetch must not drop the marker — the turn may still be
            // running server-side, and clearing early would lose the reply.
            needsHistoryRefresh = false
            return true
        } catch APIError.unauthorized {
            loadError = "Session expired. Sign in again."
        } catch APIError.network(let err) {
            // A cancelled fetch (view went away mid-load) is not a failure.
            if Task.isCancelled || (err as? URLError)?.code == .cancelled { return false }
            loadError = "Network error: \(err.localizedDescription)"
        } catch APIError.serverError(let code) {
            loadError = "Server error (\(code))"
        } catch {
            if Task.isCancelled { return false }
            loadError = "Could not load thread"
        }
        return false
    }

    /// Returns how the send flow ended, or nil when it never started (history
    /// couldn't refresh first).
    @MainActor
    @discardableResult
    private func send(_ submission: ChatSubmission, fromQueue: Bool, account: Int) async -> ChatSendFlow.Result? {
        guard account == chatModel.account else { return .cancelled }
        // A previous done event can be complete locally while its history
        // reconciliation failed. Establish fresh server IDs before another
        // turn so dropped-stream recovery cannot mistake that older reply for
        // the new turn's response.
        isSending = true
        // The handle Stop and leaving cancel covers the whole send: the wait
        // for a save, and a resend after a refusal, not only the first try.
        defer { sendTask = nil }
        if rows.contains(where: { if case .completed = $0 { return true }; return false }) {
            await loadHistory()
            guard account == chatModel.account else { return .cancelled }
            guard !rows.contains(where: { if case .completed = $0 { return true }; return false }) else {
                showSendFailure(ChatSendFailure(message: "Your last reply is shown, but history couldn’t refresh. Try sending again when connected; your draft is kept."))
                isSending = false
                placeFailedDraft(submission, fromQueue: fromQueue)
                return nil
            }
        }

        // The reply must run on the model shown. A model change still saving
        // lands first ("Saving model…", which Stop or leaving cancels), and
        // the request names the model, so the server refuses it if a change
        // slipped in after all. A queued message keeps the model named when
        // it was queued or last confirmed.
        let result = await ChatSendFlow.run(
            store: chatModel,
            submittedModelPref: submission.modelPref,
            fromQueue: fromQueue,
            waiting: { savingModelBeforeSend = $0 }
        ) { expected in
            guard let expected, chatModel.confirmedOption?.id == expected.modelPref else { return .modelChanged }
            let attemptSubmission = ChatSubmission(draft: submission.draft, modelPref: expected.modelPref)
            let attempt = await sendAttempt(attemptSubmission, fromQueue: fromQueue, expectedModel: expected,
                                            account: account)
            // Still sending between the two tries: nothing drains or jumps in.
            if attempt == .modelChanged { isSending = true }
            return attempt
        }
        guard account == chatModel.account else { return .cancelled }
        switch result {
        case .sent:
            return result
        case .cancelled:
            break
        case .modelNotSaved:
            // No Retry on these: the flow already made its one resend, and the
            // message is back for the person to send on the model shown.
            showSendFailure(ChatSendFailure(message: ChatSendGate.modelNotSaved))
        case .modelChanged:
            showSendFailure(ChatSendFailure(message: ChatSendGate.modelChangedWhileSending, actions: [.refreshModel]))
        }
        // Not sent: the message goes back, with its photos, and the queue
        // pauses, so the person decides.
        isSending = false
        placeFailedDraft(submission, fromQueue: fromQueue)
        return result
    }

    /// One request for `draft`, through to its reply or error. Returns
    /// `.modelChanged` when the server refused it for naming a model it no
    /// longer has saved; nothing ran then, and the draft is left to the caller.
    @MainActor
    private func sendAttempt(_ submission: ChatSubmission, fromQueue: Bool,
                             expectedModel: CoachExpectedModel, account: Int) async -> ChatSendFlow.Attempt {
        guard account == chatModel.account else { return .stopped }
        let draft = submission.draft
        let selectedProvider = CoachModelProvider.allCases.first {
            expectedModel.modelPref.hasPrefix($0.preferencePrefix)
        }
        let trimmed = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        var attemptResult = ChatSendFlow.Attempt.sent
        isSending = true
        sendError = nil
        endRecovery()
        let baselineMessageId = latestPersistedMessageId
        let optimisticId = UUID()
        rows.append(
            .optimistic(
                id: optimisticId,
                content: trimmed,
                attachments: draft.images
            )
        )
        rows.append(.typing)
        // An explicit follow-up reveals the submitted turn, even if the user
        // was reading older messages. Background updates keep their place.
        jumpRequest += 1
        streamingAssistant = nil
        streamText = CoachStreamText()
        activeTools = []
        stoppableTurn = optimisticId
        turnGeneration &+= 1
        stopState.turnStarted(optimisticId, threadId: threadId, baselineMessageId: baselineMessageId)
        defer {
            streamFlushTask?.cancel()
            streamFlushTask = nil
            streamBuffer.pending = ""
            isSending = false
            activeTools = []
            streamingAssistant = nil
            streamText = CoachStreamText()
            stoppableTurn = nil
            stopState.turnEnded(optimisticId)
        }

        // Strong local handle to the app-scoped store (a class held by the
        // environment). The thread stays marked in-flight until a `done`/`error`
        // resolves it, so a backgrounded turn is recoverable on foreground.
        let inFlight = chatInFlight
        var markedThreadId: Int?
        var sawDone = false
        var sawError = false
        var thrown: Error?

        func markInFlight(_ id: Int) {
            markedThreadId = id
            inFlight.inFlight[id] = ChatInFlightTurn(
                baselineMessageId: baselineMessageId,
                pendingText: trimmed
            )
        }
        func clearInFlight() {
            if let id = markedThreadId {
                inFlight.inFlight.removeValue(forKey: id)
            }
        }

        do {
            let stream = ChatService(api: api).send(
                threadId: threadId,
                content: trimmed,
                images: draft.images,
                expectedModel: expectedModel
            )
            events: for try await delivered in stream {
                guard account == chatModel.account else { return .stopped }
                // After Stop nothing more applies, including an event the
                // stream had already delivered when Stop was pressed.
                guard let event = stopState.admit(delivered) else { continue }
                switch event {
                case .threadId(let id):
                    adoptThread(id)
                    markInFlight(id)

                case .textDelta(let delta):
                    appendStreamingDelta(delta)

                case .toolUseStart(let id, let name):
                    foldNarration()
                    activeTools.append(LiveToolActivity(id: id ?? UUID().uuidString, name: name, stage: nil))

                case .toolProgress(let id, let tool, let stage, let message):
                    if let idx = activeTools.lastIndex(where: { activity in id.map { activity.id == $0 } ?? (activity.name == tool && !activity.isComplete) }) {
                        activeTools[idx].stage = stage
                        activeTools[idx].message = message
                    }

                case .toolUseEnd(let id, let name, let status, let rows, _, let error):
                    if let idx = activeTools.lastIndex(where: { activity in
                        id.map { activity.id == $0 } ?? (activity.name == name && !activity.isComplete)
                    }) {
                        activeTools[idx].isComplete = true
                        activeTools[idx].stage = status == "error" ? "Failed" : "Complete"
                        activeTools[idx].error = error
                        activeTools[idx].rows = rows
                    }

                case .done(let reply, let workLog, let blocks):
                    sawDone = true
                    stoppableTurn = nil
                    NotificationCenter.default.post(name: .chatThreadListChanged, object: threadId)
                    // Any other view showing this thread (e.g. rebuilt by a
                    // layout change) reloads the finished turn; this view
                    // ignores it because it is still sending.
                    NotificationCenter.default.post(name: .chatThreadNeedsRefresh, object: threadId)
                    activeTools = []
                    commitAssistant(reply: reply, workLog: workLog, blocks: blocks)
                    if let idx = rows.firstIndex(where: { row in
                        if case .optimistic(let id, _, _) = row { return id == optimisticId }
                        return false
                    }) {
                        rows[idx] = .sent(id: optimisticId, content: trimmed, attachments: draft.images)
                    }
                    clearInFlight()
                    photoPickerItems = []

                case .error(let kind, let message, let origin, let reason, let provider, let status):
                    sawError = true
                    stoppableTurn = nil
                    activeTools = []
                    showSendFailure(ChatSendErrors.streamed(
                        kind: kind, message: message, reason: reason, origin: origin,
                        provider: provider, status: status, selected: selectedProvider))
                    rollbackOptimistic(optimisticId: optimisticId, restore: submission, fromQueue: fromQueue)
                    clearInFlight()
                    break events
                }
            }
        } catch {
            thrown = error
        }

        guard account == chatModel.account else { return .stopped }
        switch ChatTurnOutcome.classify(stopped: stopState.plan(for: optimisticId), thrown: thrown,
                                        sawDone: sawDone, sawError: sawError) {
        case .stopped(let plan):
            finishStoppedTurn(plan, optimisticId: optimisticId, submission: submission, content: trimmed,
                              fromQueue: fromQueue, clearInFlight: clearInFlight)
        case .done:
            // The completed turn already contains its full answer and blocks.
            // History refresh only reconciles server IDs and title metadata.
            await loadHistory()
        case .reportedError, .settled:
            break
        case .unauthorized:
            rollbackOptimistic(optimisticId: optimisticId, restore: submission, fromQueue: fromQueue)
            clearInFlight()
        case .serverError(let code):
            showSendFailure(ChatSendErrors.rejected(
                status: code, payload: nil, selected: selectedProvider))
            rollbackOptimistic(optimisticId: optimisticId, restore: submission, fromQueue: fromQueue)
            clearInFlight()
        case .rejected(let rejection):
            showSendFailure(ChatSendErrors.rejected(
                status: rejection.status, payload: rejection.payload,
                selected: selectedProvider))
            rollbackOptimistic(optimisticId: optimisticId, restore: submission, fromQueue: fromQueue)
            clearInFlight()
        case .modelChanged:
            // Nothing ran on the server. Take the message back off the
            // transcript; the caller resends it or hands it back.
            rows.removeAll { row in
                if case .typing = row { return true }
                if case .optimistic(let id, _, _) = row, id == optimisticId { return true }
                return false
            }
            clearInFlight()
            attemptResult = .modelChanged
        case .refusedAfterStop:
            // Stop was pressed as the server refused the turn: nothing ran or
            // was kept, so there is nothing to re-read. The message goes back
            // quietly (the caller restores it) and the queue stays paused.
            rows.removeAll { row in
                if case .typing = row { return true }
                if case .optimistic(let id, _, _) = row, id == optimisticId { return true }
                return false
            }
            clearInFlight()
            stopState.rereadsFinished(turn: optimisticId)
            attemptResult = .stopped
        case .cancelled:
            // View popped / task cancelled: silent drop. Keep the turn in-flight.
            rows.removeAll { if case .typing = $0 { return true }; return false }
        case .dropped:
            // The stream ended or broke without `done` or an SSE `error`.
            flushStreamingText()
            // Nothing is streaming to stop while the reply is recovered.
            stoppableTurn = nil
            activeTools = []
            rows.removeAll { if case .typing = $0 { return true }; return false }
            if let recoveryThreadId = threadId {
                // Existing threads remain recoverable even if the x-thread-id
                // header never arrived. A backgrounded app keeps the silent
                // app-scoped recovery; an active view self-heals here.
                markInFlight(recoveryThreadId)
                if scenePhase == .active {
                    await reconcileDroppedTurn(baselineMessageId: baselineMessageId)
                }
            } else {
                handleUnconfirmedThreadDrop(
                    optimisticId: optimisticId,
                    submission: submission,
                    fromQueue: fromQueue
                )
            }
        case .failed:
            // No event resolved the turn and the error is not a recognized
            // transport drop: the message was not sent. Say whether the server
            // was unreachable, and offer Retry.
            showSendFailure(ChatSendErrors.notSent(thrown ?? APIError.badResponse))
            rollbackOptimistic(optimisticId: optimisticId, restore: submission, fromQueue: fromQueue)
            clearInFlight()
        }
        return attemptResult
    }

    /// Seconds after a dropped stream at which the thread is re-read. A normal
    /// reply takes 10–30 s, so the probes run for a minute before the reply is
    /// called overdue; until then it looks like any other reply in progress.
    static let recoveryProbeOffsets = [0, 1, 2, 4, 7, 10, 14, 19, 25, 32, 40, 50, 60]

    private func setRecoveryTypingRow(_ visible: Bool) {
        let hasTyping = rows.contains { if case .typing = $0 { return true }; return false }
        if visible, !hasTyping {
            rows.append(.typing)
        } else if !visible, hasTyping {
            rows.removeAll { if case .typing = $0 { return true }; return false }
        }
    }

    /// Reconcile a foreground transport drop without making the user leave and
    /// reopen the thread. Bounded probes cover the server persisting the reply
    /// after the transport disappears.
    @MainActor
    private func reconcileDroppedTurn(baselineMessageId: Int?) async {
        guard let threadId else { return }
        recoveryGeneration += 1
        let generation = recoveryGeneration
        let ownsRecovery = { generation == recoveryGeneration }
        recoveryStatus = .checking
        setRecoveryTypingRow(true)
        defer {
            if ownsRecovery(), recoveryStatus != .checking { setRecoveryTypingRow(false) }
        }

        var previousOffset = 0
        for probeOffset in Self.recoveryProbeOffsets {
            let delaySeconds = probeOffset - previousOffset
            previousOffset = probeOffset
            if delaySeconds > 0 {
                do {
                    try await Task.sleep(nanoseconds: UInt64(delaySeconds) * 1_000_000_000)
                } catch {
                    if ownsRecovery() { recoveryStatus = nil }
                    return
                }
            }
            guard ownsRecovery() else { return }
            guard scenePhase == .active else {
                // CoachApp owns silent reconciliation after backgrounding.
                recoveryStatus = nil
                return
            }

            do {
                let detail = try await ChatService(api: api).threadDetail(id: threadId)
                guard ownsRecovery() else { return }
                if ChatRecovery.hasNewAssistantReply(
                    detail.messages,
                    afterMessageId: baselineMessageId
                ) {
                    rows = Self.historyRows(detail.messages, placeholders: stopState.placeholders(in: detail.messages))
                    chatInFlight.inFlight.removeValue(forKey: threadId)
                    recoveryStatus = nil
                    loadError = nil
                    // Canonical history was just applied, same as loadHistory().
                    needsHistoryRefresh = false
                    return
                }
            } catch {
                // Network may still be reconnecting. Continue the bounded probes
                // without replacing the conversation with an error screen.
            }
        }

        guard ownsRecovery() else { return }
        recoveryStatus = .waiting
    }

    /// Stops any running recovery and clears its status and typing row.
    @MainActor
    private func endRecovery() {
        recoveryGeneration += 1
        if recoveryStatus != nil {
            recoveryStatus = nil
            setRecoveryTypingRow(false)
        }
    }

    @MainActor
    private func abandonRecovery() {
        if let threadId {
            chatInFlight.inFlight.removeValue(forKey: threadId)
        }
        endRecovery()
        sendError = "Stopped checking. The reply may still appear in thread history."
        queue.halt()
    }

    @MainActor
    private func handleUnconfirmedThreadDrop(optimisticId: UUID, submission: ChatSubmission, fromQueue: Bool) {
        rollbackOptimistic(optimisticId: optimisticId, restore: submission, fromQueue: fromQueue)
        sendError = "Connection lost before the new thread could be confirmed. Check your threads before retrying."
    }

    private func appendStreamingDelta(_ delta: String) {
        streamBuffer.pending += delta
        guard streamFlushTask == nil else { return }
        // One render per 50 ms instead of one Markdown parse/layout per token.
        // This task is bounded to the active turn and cancelled on completion.
        streamFlushTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(50)) }
            catch { return }
            flushStreamingText()
        }
    }

    private func flushStreamingText() {
        streamFlushTask?.cancel()
        streamFlushTask = nil
        let delta = streamBuffer.pending
        streamBuffer.pending = ""
        guard !delta.isEmpty else { return }
        streamText.append(delta)
        // Indentation before an answer's first words draws nothing yet.
        guard streamText.hasVisibleText else { return }
        if var assistant = streamingAssistant {
            assistant.text = streamText.text
            streamingAssistant = assistant
            if let idx = rows.firstIndex(where: { row in
                if case .streaming(let id, _) = row { return id == assistant.id }
                return false
            }) {
                rows[idx] = .streaming(id: assistant.id, content: assistant.text)
            }
        } else {
            let assistant = StreamingAssistant(id: UUID(), text: streamText.text)
            streamingAssistant = assistant
            rows.append(.streaming(id: assistant.id, content: assistant.text))
        }
    }

    /// A tool started, so what streamed before it was narration ("Checking
    /// your runs."): it moves into the live work log's notes and the answer
    /// streams fresh after the tools, as on the web.
    private func foldNarration() {
        flushStreamingText()
        streamText.toolStarted()
        if let assistant = streamingAssistant {
            rows.removeAll { row in
                if case .streaming(let id, _) = row { return id == assistant.id }
                return false
            }
        }
        streamingAssistant = nil
    }

    /// The server named this conversation's thread.
    @MainActor
    private func adoptThread(_ id: Int) {
        if threadId == nil, let conversation {
            NotificationCenter.default.post(
                name: .chatThreadCreated,
                object: ChatThreadCreated(conversation: conversation, threadId: id)
            )
        }
        threadId = id
        NotificationCenter.default.post(name: .chatThreadListChanged, object: id)
    }

    /// The person stopped the reply, with the plan fixed when Stop was pressed.
    /// With a thread, the question and whatever answer had arrived stay on
    /// screen, marked stopped, with no error banner, and history replaces
    /// them once it has what the server kept (the question and any partial
    /// answer, stored as `aborted`).
    @MainActor
    private func finishStoppedTurn(_ plan: ChatStopState.Plan, optimisticId: UUID, submission: ChatSubmission,
                                   content: String, fromQueue: Bool, clearInFlight: () -> Void) {
        clearInFlight()
        switch plan {
        case .restoreDraft:
            activeTools = []
            rollbackOptimistic(optimisticId: optimisticId, restore: submission, fromQueue: fromQueue)
        case .reread(let threadId):
            flushStreamingText()
            rows = Self.stoppedRows(rows, optimisticId: optimisticId, content: content, images: submission.draft.images,
                                    partial: streamText.text, streamingId: streamingAssistant?.id)
            streamingAssistant = nil
            activeTools = []
            let generation = turnGeneration
            NotificationCenter.default.post(name: .chatThreadListChanged, object: threadId)
            // The send task is cancelled, so the re-read runs in its own task.
            // Counted now so the queue cannot start before it does.
            reloadsInFlight += 1
            Task { @MainActor in
                defer { reloadsInFlight -= 1 }
                await reconcileStoppedTurn(optimisticId, threadId: threadId, generation: generation)
            }
        }
    }

    /// Re-reads after a stop until history has the question; the server
    /// stores it when it sees the request end, a moment after this side
    /// cancels. Applies only while no newer turn has started.
    @MainActor
    private func reconcileStoppedTurn(_ turn: UUID, threadId: Int, generation: Int) async {
        let owns = { generation == turnGeneration && self.threadId == threadId && !isSending }
        defer { stopState.rereadsFinished(turn: turn) }
        for delay in Self.stopRereadDelays {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard owns() else { return }
            guard let detail = try? await ChatService(api: api).threadDetail(id: threadId) else { continue }
            guard owns() else { return }
            if stopState.resolve(turn: turn, history: detail.messages) {
                rows = Self.historyRows(detail.messages, placeholders: stopState.placeholders(in: detail.messages))
                currentTitle = detail.thread.title
                loadError = nil
                needsHistoryRefresh = false
                return
            }
        }
    }

    /// Seconds after a stop at which the server's copy is read.
    static let stopRereadDelays: [Double] = [0, 0.5, 1.5]

    /// History as transcript rows. A question in `placeholders` (a turn
    /// stopped here, matched by a re-read) with no visible answer after it
    /// gets a stopped placeholder with a negative id, so it is never taken
    /// for a server row. Nothing is inferred for other questions.
    nonisolated static func historyRows(_ messages: [ChatMessage], placeholders: Set<Int> = []) -> [ChatRow] {
        var result: [ChatRow] = []
        for (index, message) in messages.enumerated() {
            result.append(.persisted(message))
            guard message.role == .user, placeholders.contains(message.id) else { continue }
            let next = index + 1 < messages.count ? messages[index + 1] : nil
            if next == nil || next?.role == .user {
                result.append(.persisted(stoppedPlaceholder(after: message)))
            }
        }
        return result
    }

    nonisolated static func stoppedPlaceholder(after question: ChatMessage) -> ChatMessage {
        ChatMessage(id: -question.id, role: .assistant, content: "", createdAt: question.createdAt,
                    status: .aborted)
    }

    /// The local transcript of a stopped turn: the question as sent, and
    /// whatever answer had arrived, marked stopped.
    nonisolated static func stoppedRows(_ rows: [ChatRow], optimisticId: UUID, content: String, images: [PendingChatImage], partial: String,
                                        streamingId: UUID?) -> [ChatRow] {
        var result: [ChatRow] = rows.compactMap { row in
            switch row {
            case .typing: return nil
            case .streaming(let id, _) where id == streamingId: return nil
            case .optimistic(let id, _, _) where id == optimisticId:
                return .sent(id: optimisticId, content: content, attachments: images)
            default: return row
            }
        }
        result.append(.completed(id: UUID(), message: ChatMessage(
            id: 0, role: .assistant, content: partial, createdAt: .now, status: .aborted
        )))
        return result
    }

    private func commitAssistant(reply: String, workLog: CoachWorkLog?, blocks: [CoachPresentationBlock]) {
        streamFlushTask?.cancel()
        streamFlushTask = nil
        streamBuffer.pending = ""
        let assistantId = streamingAssistant?.id ?? UUID()
        rows.removeAll { row in
            if case .typing = row { return true }
            if case .streaming(let id, _) = row { return id == assistantId }
            return false
        }
        rows.append(.completed(id: assistantId, message: ChatMessage(
            id: 0, role: .assistant, content: reply, createdAt: .now,
            workLog: workLog, presentationBlocks: blocks
        )))
        streamingAssistant = nil
        streamText = CoachStreamText()
    }

    nonisolated static func isTransportDrop(_ error: Error) -> Bool {
        // A framing limit interrupts an already accepted response; preserve
        // reconciliation instead of restoring a draft that could be resent.
        if error is SSEFramingError { return true }
        if case APIError.network(let underlying) = error {
            if let urlError = underlying as? URLError {
                switch urlError.code {
                case .networkConnectionLost, .timedOut, .cancelled, .notConnectedToInternet:
                    return true
                default:
                    return false
                }
            }
            return underlying is CancellationError
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .networkConnectionLost, .timedOut, .cancelled, .notConnectedToInternet:
                return true
            default:
                return false
            }
        }
        return false
    }

    private func showSendFailure(_ failure: ChatSendFailure) {
        sendFailure = failure
        sendError = failure.message
        if failure.actions.contains(.refreshModel) { chatModel.requireRefresh() }
        if failure.actions.contains(.reconnectChatGPT) { chatModel.markChatGPTReconnect(account: chatModel.account) }
    }

    /// Retry on the send banner: a failed queued message waits at the front
    /// of the paused queue (resume it); otherwise the kept message is back in
    /// the composer (send it). Nil while a reply or recovery is running.
    private var bannerRetryTarget: ChatSendErrors.RetryTarget? {
        ChatSendErrors.retryTarget(isSending: isSending, isRecovering: recoveryStatus != nil,
                                   hasUnresolvedTurn: hasUnresolvedTurn, queueIsEmpty: queue.isEmpty,
                                   composerCanSubmit: canSend)
    }

    @MainActor
    private func retryFailedSend() async {
        guard let target = bannerRetryTarget else { return }
        sendError = nil
        sendFailure = nil
        switch target {
        case .resumeQueue: await resumeQueue()
        case .submitComposer: submit()
        }
    }

    /// Sends a stored failed turn's question again, with its photos, as a new
    /// turn. One at a time: every failed turn's Retry is disabled while one
    /// loads or any reply runs, so a double tap cannot send twice. What
    /// happens after the photos load is `FailedTurnRetryRun`'s decision: a
    /// Stop or failure meanwhile leaves the question in a paused queue.
    @MainActor
    private func retryFailedTurn(_ failedId: Int) {
        guard retryingFailedTurn == nil, !isSending, !isBusy, !hasUnresolvedTurn,
              let model = chatModel.visibleOption,
              let question = ChatFailedTurnRetry.question(forFailed: failedId, in: rows) else { return }
        let account = chatModel.account
        retryingFailedTurn = failedId
        let epochAtStart = queue.epoch
        Task { @MainActor in
            let outcome = await FailedTurnRetryRun.run(
                question: question,
                loadImages: {
                    var images: [PendingChatImage] = []
                    for attachment in question.attachments {
                        images.append(try ChatImageNormalizer.normalize(
                            try await attachmentCache.data(for: attachment, api: api)))
                    }
                    return images
                },
                interrupted: { queue.wasInterrupted(since: epochAtStart) },
                canSendNow: { !isBusy && !hasUnresolvedTurn && chatModel.visibleOption?.id == model.id },
                send: { draft in
                    guard account == chatModel.account else { return }
                    let submission = ChatSubmission(draft: draft, modelPref: model.id)
                    sendError = nil
                    sendFailure = nil
                    isSending = true
                    if queue.isEmpty { queue.resume() }
                    sendTask = Task {
                        let result = await send(submission, fromQueue: false, account: account)
                        // Stopped, refused or failed: the question went back
                        // to the composer or queue, so this turn keeps its
                        // Retry and nothing resends it by itself.
                        if !ChatFailedTurnRetry.sentAgain(result, sendError: sendError) {
                            retriedFailedTurns.remove(failedId)
                        }
                    }
                },
                enqueue: { draft, paused in
                    guard account == chatModel.account else { return }
                    queue.enqueue(ChatSubmission(draft: draft, modelPref: model.id))
                    if paused { queue.pause() }
                }
            )
            retryingFailedTurn = nil
            guard account == chatModel.account else { return }
            if outcome == .photosFailed {
                showSendFailure(ChatSendFailure(message: "Couldn’t load the photos from that question, so it wasn’t sent again. Try again."))
            } else {
                retriedFailedTurns.insert(failedId)
            }
        }
    }

    private func rollbackOptimistic(optimisticId: UUID, restore submission: ChatSubmission, fromQueue: Bool) {
        streamFlushTask?.cancel()
        streamFlushTask = nil
        streamBuffer.pending = ""
        let streamingId = streamingAssistant?.id
        rows.removeAll { row in
            if case .typing = row { return true }
            if case .optimistic(let id, _, _) = row, id == optimisticId { return true }
            if case .streaming(let id, _) = row, id == streamingId { return true }
            return false
        }
        streamingAssistant = nil
        streamText = CoachStreamText()
        placeFailedDraft(submission, fromQueue: fromQueue)
    }

    /// A failed message is never dropped. It goes back to an empty composer when
    /// nothing else is waiting; otherwise it returns to the front of the queue,
    /// and the queue pauses so nothing sends after the error.
    private func placeFailedDraft(_ submission: ChatSubmission, fromQueue: Bool) {
        if let draft = queue.restoreFailed(submission, fromQueue: fromQueue,
                                          composerIsEmpty: input.isEmpty && pendingImages.isEmpty) {
            input = draft.text
            pendingImages = draft.images
        }
    }
}

private struct ComposerFieldIdentity: Hashable {
    let width: Int
    let resets: Int
}

/// One turn: the question, what Coach read, and the answer, in three voices
/// and no bubbles. Beside the fold (landscape) and folded it is one column.
/// Held portrait a short finished answer is two columns, 24 apart: the
/// question and what Coach read on the left, the answer on the right, and any
/// chart across both. A longer answer (or one still arriving) stays one
/// editorial column on a 560 pt measure, so no column sits empty beside it.
private struct ChatTurnView: View {
    let rows: [ChatView.ChatRow]
    let portrait: Bool
    /// The question is still waiting on a reply that nothing else shows.
    var thinking = false
    let activeTools: [LiveToolActivity]
    var liveNotes: [String] = []
    let api: APIClient
    let cache: ChatAttachmentCache
    let onAttachmentTap: (ChatAttachment) -> Void

    private func bubble(_ row: ChatView.ChatRow, _ part: MessageBubble.Part, first: Bool = false) -> MessageBubble {
        MessageBubble(row: row, part: part, first: first,
                      measure: portrait ? ChatTurnLayout.portraitMeasure : nil,
                      activeTools: activeTools, liveNotes: liveNotes, api: api, cache: cache,
                      onAttachmentTap: onAttachmentTap)
    }

    var body: some View {
        if portrait && ChatTurnLayout.splitsColumns(rows) { twoColumns } else { oneColumn }
    }

    private var oneColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                bubble(row, .whole)
                    .padding(.top, index == 0 ? 0 : MessageBubble.gapBefore(row))
                    .id(row.id)
            }
            if thinking {
                Text("Thinking…")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .padding(.top, 6)
                    .accessibilityLabel("Coach is thinking")
            }
        }
    }

    private var twoColumns: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: PaneGeometry.columnGap) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        bubble(row, .margin, first: index == 0)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(rows) { row in bubble(row, .answer) }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            ForEach(rows) { row in bubble(row, .blocks) }
            // Where the transcript scrolls to for each row.
            ForEach(rows) { row in Color.clear.frame(height: 0).id(row.id) }
        }
    }
}

/// One row's pieces: the question is semibold 17, what Coach read is `ink2`
/// 15, the answer regular 17. Copy and Share live in the answer's long-press menu.
private struct MessageBubble: View {
    /// Which pieces of the row to draw.
    enum Part {
        /// Everything, in one column.
        case whole
        /// The question and what Coach read (the left column in portrait).
        case margin
        /// The answer's text (the right column).
        case answer
        /// Charts and tables across both columns.
        case blocks
    }

    let row: ChatView.ChatRow
    var part: Part = .whole
    /// The first piece of its column: no gap above it.
    var first = false
    /// The widest a line of words runs (560 held portrait); charts still
    /// take the whole column.
    var measure: CGFloat?
    let activeTools: [LiveToolActivity]
    var liveNotes: [String] = []
    let api: APIClient
    let cache: ChatAttachmentCache
    let onAttachmentTap: (ChatAttachment) -> Void

    /// 6 pt under the question when Coach read something, 12 when it answers directly.
    static func gapBefore(_ row: ChatView.ChatRow) -> CGFloat {
        switch row {
        case .typing: return 6
        case .persisted(let message), .completed(_, let message):
            return message.role == .assistant
                && CoachWorkLogView.sentence(for: message.workLog, stopped: message.status == .aborted) != nil ? 6 : 12
        default: return 12
        }
    }

    var body: some View {
        switch row {
        case .persisted(let message), .completed(_, let message):
            if message.role == .assistant && message.status == .error {
                if part == .whole || part == .answer { FailedTurnNotice(message: message) }
            } else {
                bubble(
                    role: message.role,
                    content: message.content,
                    attachments: message.attachments,
                    pendingAttachments: [],
                    workLog: message.workLog,
                    presentationBlocks: message.presentationBlocks,
                    stopped: message.status == .aborted
                )
            }
        // A question waiting on its reply reads as sent: the reply can take a
        // minute or two, and a grey question looked like a failed one.
        case .optimistic(_, let content, let attachments), .sent(_, let content, let attachments):
            bubble(
                role: .user, content: content, attachments: [],
                pendingAttachments: attachments, workLog: nil,
                presentationBlocks: []
            )
        case .streaming(_, let content):
            bubble(
                role: .assistant,
                content: content,
                attachments: [],
                pendingAttachments: [],
                workLog: nil,
                presentationBlocks: []
            )
        case .typing:
            if part == .whole || part == .margin { LiveCoachWorkView(tools: activeTools, notes: liveNotes) }
        }
    }

    @ViewBuilder
    private func bubble(
        role: ChatMessage.Role,
        content: String,
        attachments: [ChatAttachment],
        pendingAttachments: [PendingChatImage],
        workLog: CoachWorkLog?,
        presentationBlocks: [CoachPresentationBlock],
        stopped: Bool = false
    ) -> some View {
        if role == .user {
            if part == .whole || part == .margin {
                userMessage(
                    content: content,
                    attachments: attachments,
                    pendingAttachments: pendingAttachments
                )
            }
        } else {
            assistantMessage(content: content, workLog: workLog, presentationBlocks: presentationBlocks, stopped: stopped)
        }
    }

    private func userMessage(
        content: String,
        attachments: [ChatAttachment],
        pendingAttachments: [PendingChatImage]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !attachments.isEmpty || !pendingAttachments.isEmpty {
                HStack(spacing: 6) {
                    ForEach(attachments) { attachment in
                        Button {
                            onAttachmentTap(attachment)
                        } label: {
                            ChatAttachmentImage(
                                attachment: attachment,
                                api: api,
                                cache: cache,
                                contentMode: .fill
                            )
                            .frame(width: 76, height: 76)
                            .background(Theme.Palette.ground)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Open attached image")
                    }
                    ChatThumbnails(images: pendingAttachments)
                }
            }
            if !content.isEmpty {
                Text(content)
                    .typeRole(.heroCaption)
                    .fontWeight(.semibold)
                    .foregroundStyle(ChatRowStyle.questionInk(row))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: measure ?? .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func assistantMessage(
        content: String,
        workLog: CoachWorkLog?,
        presentationBlocks: [CoachPresentationBlock],
        stopped: Bool
    ) -> some View {
        let isStreaming: Bool = { if case .streaming = row { return true } else { return false } }()
        let readsSomething = !isStreaming && CoachWorkLogView.sentence(for: workLog, stopped: stopped) != nil
        let summary = ([content] + presentationBlocks.map(\.fallbackText))
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
        let log = Group {
            if readsSomething { CoachWorkLogView(workLog: workLog, stopped: stopped) }
        }
        let text = MarkdownView(content: content, style: .chat)
            .foregroundStyle(Theme.Palette.ink)
            .frame(maxWidth: part == .answer ? 640 : (measure ?? 640), alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .modifier(AnswerMenu(summary: summary, enabled: !isStreaming))
        let blocks = CoachPresentationBlocksView(blocks: presentationBlocks)
            .foregroundStyle(Theme.Palette.ink)
            .padding(.top, 4)
        switch part {
        case .whole:
            VStack(alignment: .leading, spacing: 0) {
                log
                text.padding(.top, readsSomething ? 12 : 0)
                if !presentationBlocks.isEmpty { blocks.padding(.top, 12) }
            }
        case .margin:
            if readsSomething { log.padding(.top, first ? 0 : 6) }
        case .answer:
            text
        case .blocks:
            if !presentationBlocks.isEmpty { blocks.padding(.top, 12) }
        }
    }
}

/// Copy and Share for a finished answer, on a long press.
private struct AnswerMenu: ViewModifier {
    let summary: String
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content
                .contextMenu {
                    Button {
                        UIPasteboard.general.string = summary
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                    .accessibilityIdentifier("coach-copy-answer")
                    ShareLink(item: summary) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                }
                .accessibilityAction(named: "Copy answer") { UIPasteboard.general.string = summary }
        } else {
            content
        }
    }
}

struct ChatPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

private struct ChatAttachmentImage: View {
    let attachment: ChatAttachment
    let api: APIClient
    let cache: ChatAttachmentCache
    let contentMode: ContentMode

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if failed {
                Image(systemName: "photo.badge.exclamationmark")
                    .foregroundStyle(Theme.Palette.fg3)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .task(id: attachment.id) {
            do {
                let data = try await cache.data(for: attachment, api: api)
                try Task.checkCancellation()
                guard let loaded = UIImage(data: data) else {
                    failed = true
                    return
                }
                image = loaded
            } catch is CancellationError {
                return
            } catch {
                failed = true
            }
        }
    }
}

private struct ChatAttachmentViewer: View {
    @Environment(\.dismiss) private var dismiss

    let attachment: ChatAttachment
    let api: APIClient
    let cache: ChatAttachmentCache

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                ChatAttachmentImage(
                    attachment: attachment,
                    api: api,
                    cache: cache,
                    contentMode: .fit
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            }
            .navigationTitle("Attached image")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

#Preview("New chat") {
    NavigationStack {
        ChatView(threadId: nil, initialTitle: nil)
    }
}

/// Holds scroll position outside ChatView's own state. Only JumpToLatestButton
/// reads it, so crossing the bottom never re-renders the message list. Keeping
/// it as ChatView @State caused a re-layout loop that pinned the main thread.
@Observable
final class ChatScrollState {
    private(set) var isAtBottom = true
    @ObservationIgnored private var positionedHistory = false
    @ObservationIgnored private var lastBottomEdge: CGFloat?
    /// Called when the transcript's end has moved above the viewport, which
    /// leaves nothing but canvas on screen.
    @ObservationIgnored var onPastEnd: (() -> Void)?
    @ObservationIgnored private var correctingPastEnd = false
    /// Scrolls to the transcript's end; set by the view that owns the proxy.
    @ObservationIgnored var onHoldBottom: (() -> Void)?
    @ObservationIgnored private var holdBottomUntil: Date?
    @ObservationIgnored var now: () -> Date = Date.init
    @ObservationIgnored var viewportHeight: CGFloat = 0 {
        didSet {
            // The keyboard, or a draft growing to more lines, shortens the
            // viewport from the bottom; a reader at the end stays on it.
            if oldValue > 0, viewportHeight < oldValue { holdBottomIfPinned(for: 0.6) }
            refreshPosition()
        }
    }

    /// Folding or unfolding rewraps every row, and lazy rows settle over
    /// several layouts. A reader at the end stays there for `interval`
    /// instead of being left wherever the first relayout put them; a reader
    /// of older messages is left alone. Returns whether it holds.
    @discardableResult
    func holdBottomIfPinned(for interval: TimeInterval = 1.2) -> Bool {
        guard isAtBottom else { return false }
        holdBottomUntil = now().addingTimeInterval(interval)
        return true
    }

    /// Within the window `holdBottomIfPinned` opened.
    var isHoldingBottom: Bool { holdBottomUntil.map { now() < $0 } ?? false }

    /// The reader took hold of the transcript: whatever it does next is
    /// theirs. Ends a hold (and the settle jumps waiting on it) and reports
    /// the real position.
    func userBeganScrolling() {
        guard holdBottomUntil != nil else { return }
        holdBottomUntil = nil
        refreshPosition()
    }

    /// Gaps between the re-jumps after a fold, about one split-view animation.
    static let settleDelaysMilliseconds = [120, 250, 400]

    /// A split-view reappearance during folding must not repeat the initial jump.
    func takeInitialPosition() -> Bool {
        guard !positionedHistory else { return false }
        positionedHistory = true
        return true
    }

    /// `bottomEdge` is the end-of-transcript marker's y in the scroll viewport.
    func update(bottomEdge: CGFloat) {
        lastBottomEdge = bottomEdge
        refreshPosition()
    }

    private func refreshPosition() {
        guard viewportHeight > 0, let bottomEdge = lastBottomEdge else { return }
        let atBottom = bottomEdge <= viewportHeight + 120
        if !atBottom, let until = holdBottomUntil, now() < until {
            // Rows are still rewrapping after a fold; stay on the end rather
            // than reporting a scroll the reader never made.
            onHoldBottom?()
            return
        }
        if atBottom != isAtBottom { isAtBottom = atBottom }
        if Self.isPastEnd(bottomEdge: bottomEdge) {
            // Once per excursion: the correction moves the marker back on screen.
            if !correctingPastEnd {
                correctingPastEnd = true
                onPastEnd?()
            }
        } else {
            correctingPastEnd = false
        }
    }

    /// The end-of-transcript marker is above the viewport's top: the viewport
    /// shows only space past the end. A scroll view can't get there by
    /// scrolling; it happens when estimated lazy rows shrink after a jump.
    static func isPastEnd(bottomEdge: CGFloat) -> Bool { bottomEdge < -1 }
}

private struct JumpToLatestButton: View {
    let scroll: ChatScrollState
    let hidden: Bool
    let action: () -> Void

    var body: some View {
        let visible = !scroll.isAtBottom && !hidden
        ZStack {
            if visible {
                button
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .animation(.snappy, value: visible)
    }

    private var button: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                Text("Latest reply")
                    .typeRole(.chartLabel)
            }
            .foregroundStyle(Theme.Palette.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .coachGlass(in: Capsule())
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Latest reply")
        .accessibilityHint("Scrolls to the newest message")
    }
}

/// How long the first load runs before the conversation says it is loading.
enum ChatLoadingCue {
    static let delayMilliseconds = 450
}

/// Calls `action` when the reader starts scrolling the transcript by hand
/// (a drag, or a fling still under the finger), never for a programmatic jump.
private struct UserScrollSignal: ViewModifier {
    let action: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, phase in
                if phase == .interacting || phase == .tracking { action() }
            }
        } else {
            content.simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in action() })
        }
    }
}

/// Opens a conversation at its end before the first frame (iOS 18), as well
/// as the explicit jump on appear, so lazily estimated rows can't put the
/// first frame anywhere else. Only the initial offset: later growth must not
/// move someone reading older messages.
private struct InitialBottomAnchor: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.defaultScrollAnchor(.bottom, for: .initialOffset)
        } else {
            content
        }
    }
}

/// Measures the transcript's scroll view: where its content starts (global y,
/// before any scrolling) and how much of it is visible. Beside the fold the
/// scroll indicator sits 12 pt in from the rail instead of on the pane edge.
private struct TranscriptViewport: ViewModifier {
    let pose: PaneGeometry.Pose?
    @Binding var top: CGFloat?
    @Binding var fill: CGFloat

    func body(content: Content) -> some View {
        content
            .contentMargins(.trailing, pose == .landscape ? ChatTurnLayout.landscapeIndicatorInset : 0,
                            for: .scrollIndicators)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.frame(in: .global).minY + proxy.safeAreaInsets.top
            } action: { top = $0 }
            .onGeometryChange(for: CGFloat.self) { proxy in
                max(0, proxy.size.height - proxy.safeAreaInsets.top - proxy.safeAreaInsets.bottom)
            } action: { fill = $0 }
    }
}

/// Where a new conversation's opening sits, in pane coordinates: the heading
/// at y 159 beside the fold (level with Today's and Activity's first row),
/// 180 on the upper page held portrait, and 100 folded. Held portrait the
/// questions start on the lower page, so the fold band stays empty.
struct ChatOpeningLayout {
    static let landscapeTop: CGFloat = 159
    static let portraitTop: CGFloat = 180
    static let foldedTop: CGFloat = 100
    /// Before the pane is measured.
    static let fallbackTop: CGFloat = 28
    static let minimumTop: CGFloat = 16
    /// Between the heading and the questions.
    static let pause: CGFloat = 24

    let pane: PaneGeometry?
    /// Where the scroll content starts, in pane coordinates.
    let contentTop: CGFloat?

    var headingY: CGFloat? {
        switch pane?.pose {
        case .landscape: return Self.landscapeTop
        case .portrait: return Self.portraitTop
        case .folded: return Self.foldedTop
        case nil: return nil
        }
    }

    /// Space above the heading inside the scroll content.
    var headingPadding: CGFloat {
        guard let headingY, let contentTop else { return Self.fallbackTop }
        return max(Self.minimumTop, headingY - contentTop)
    }

    /// Space between the heading block and the questions: 24 pt, or held
    /// portrait whatever takes the questions to the lower page's top.
    func startersGap(headerHeight: CGFloat) -> CGFloat {
        guard pane?.pose == .portrait, let lower = pane?.lowerPageTop, let contentTop, headerHeight > 0 else {
            return Self.pause
        }
        let headerBottom = contentTop + headingPadding + headerHeight
        return max(Self.pause, lower - headerBottom)
    }
}

/// When the transcript offers follow-ups or a "Thinking…" cue.
enum ChatFollowUpRules {
    /// A conversation of one finished turn offers two follow-ups above the
    /// composer, unless something is running, queued or being typed.
    static func showsFollowUps(rows: [ChatView.ChatRow], busy: Bool, hasQueue: Bool, composerEmpty: Bool) -> Bool {
        guard !busy, !hasQueue, composerEmpty else { return false }
        let turns = ChatView.turns(rows)
        guard turns.count == 1, let last = turns[0].rows.last else { return false }
        switch last {
        case .persisted(let message), .completed(_, let message):
            return message.role == .assistant && message.status != .error
        default:
            return false
        }
    }

    /// Smallest space between a conversation and its follow-ups.
    static let minimumGap: CGFloat = 36

    /// The gap that ends the follow-ups at the bottom of the visible
    /// transcript. `chrome` is the content's own padding and markers.
    static func gap(viewport: CGFloat, transcript: CGFloat, followUps: CGFloat, chrome: CGFloat) -> CGFloat {
        guard viewport > 0 else { return minimumGap }
        return max(minimumGap, viewport - chrome - transcript - followUps)
    }

    /// The last row is a question and a reply is owed, with no live work row
    /// on screen to say so.
    static func needsThinkingCue(rows: [ChatView.ChatRow], awaitingReply: Bool) -> Bool {
        guard awaitingReply, let last = rows.last else { return false }
        return last.startsTurn
    }
}

/// How a question is inked. One waiting on its reply reads exactly like one
/// that was answered: the reply can take a minute or two, and the grey it
/// used to have read as a failed send.
enum ChatRowStyle {
    static func questionInk(_ row: ChatView.ChatRow) -> Color { Theme.Palette.ink }
}

/// How a turn is laid out held portrait.
enum ChatTurnLayout {
    /// The widest line of words in portrait's single column.
    static let portraitMeasure: CGFloat = 560
    /// A short answer may sit in the right column beside its question.
    static let shortAnswerCharacters = 220
    static let shortAnswerLines = 4
    /// Beside the fold the transcript's scroll indicator sits this far in from the rail.
    static let landscapeIndicatorInset: CGFloat = 12

    /// Two columns only for a finished, short answer; a long one, or one still
    /// arriving, is one column so the left column never sits empty beside it.
    static func splitsColumns(_ rows: [ChatView.ChatRow]) -> Bool {
        var answered = false
        for row in rows {
            switch row {
            case .typing, .streaming:
                return false
            case .persisted(let message), .completed(_, let message):
                guard message.role == .assistant else { continue }
                guard isShort(message.content) else { return false }
                answered = true
            case .optimistic, .sent:
                continue
            }
        }
        return answered
    }

    static func isShort(_ content: String) -> Bool {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = trimmed.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard lines.count <= shortAnswerLines else { return false }
        let hasStructure = lines.contains { line in
            let s = line.trimmingCharacters(in: .whitespaces)
            return s.hasPrefix("- ") || s.hasPrefix("* ") || s.hasPrefix("|") || s.hasPrefix("#")
        }
        return !hasStructure && MarkdownView.plain(trimmed).count <= shortAnswerCharacters
    }
}
