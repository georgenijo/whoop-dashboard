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
    @Environment(\.foldGeometry) private var fold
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
    /// Where the system bars are. A conversation opens with what the one
    /// before it measured, so its first frame is already laid out for the
    /// rail and the page header and its transcript opens at rest.
    @State private var chrome = ChatChrome.last
    private var hasSideRail: Bool { chrome.hasSideRail }
    /// No bar runs along the top, so the page draws the conversation's name.
    private var namesItsOwnPage: Bool { chrome.namesItsOwnPage }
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
    /// The transcript that was on screen when this conversation opened with
    /// nothing of its own to draw yet; see `ChatHandoff`.
    @State private var heldTranscript: ChatHandoff.Held?
    /// The transcript has been seen resting at its end once. Until then it
    /// is laid out but not drawn, so a first frame that sits off its end is
    /// never on screen.
    @State private var transcriptAtRest = false
    /// A request already made ("Review with Coach"), shown as its question
    /// from the first frame and waiting for a model; see `ChatOpeningSend`.
    @State private var openingQuestion: ChatOpeningSend.Question?
    /// The question row an opening request drew before it was sent, for the
    /// send to take over instead of adding its own.
    @State private var placedQuestion: UUID?
    @State private var streamingAssistant: StreamingAssistant?
    /// The model the turn being sent here runs on, until its reply is stored
    /// with its own; see `ChatModelHandoff`.
    @State private var liveModelPref: String?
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
    /// With `paneTop` it keeps the greeting and inline charts off the
    /// portrait fold.
    @State private var contentTopGlobal: CGFloat?
    /// The width this conversation was given: the column beside the list, or
    /// the whole pane when the list is hidden.
    private var columnWidth: CGFloat { column.width }
    /// Both read in one measurement, and begun from what the conversation
    /// before this one measured, so the first frame is laid out in place.
    @State private var column = ChatColumn.last
    /// The conversation's height, composer included.
    @State private var paneHeight: CGFloat = 0
    /// Where this conversation starts in the window. The fold is a fact of
    /// the window, so it is found from here, not from this view's own zero.
    private var columnMinX: CGFloat { column.minX }
    /// Width of the model button in the one-row composer.
    @State private var modelButtonWidth: CGFloat = ChatComposerRules.controlHeight
    /// A message is waiting for a model change to finish saving.
    @State private var savingModelBeforeSend = false
    @FocusState private var isComposerFocused: Bool
    /// How far the text-size setting has grown body text. Attach, the model
    /// and Send grow with it (up to a limit), so they are not left small
    /// beside a draft set in accessibility type.
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1

    private struct QueuedModelConfirmation {
        let id: UUID
        let epoch: Int
        let model: CoachModelOption
    }

    /// `initialDraft` only pre-fills the composer; nothing is sent until the user taps send,
    /// unless the button that opened the chat already asked (`ChatOpeningSend`).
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
        /// The status line the server is holding back from the answer.
        var status: String?
        /// Answer text streaming now.
        var streaming: String?
    }

    init(threadId: Int?, initialTitle: String?, initialDraft: String? = nil, conversation: UUID? = nil,
         seed: Seed? = nil, cached: ChatThreadDetail? = nil, onComposerInteraction: (() -> Void)? = nil) {
        self.initialTitle = initialTitle
        self.conversation = conversation
        self.onComposerInteraction = onComposerInteraction
        self._threadId = State(initialValue: threadId)
        let opening = seed == nil
            ? ChatOpeningSend.question(requested: ChatOpeningSend.requested, conversation: conversation,
                                       threadId: threadId, draft: initialDraft)
            : nil
        self._input = State(initialValue: ChatOpeningSend.composerDraft(initialDraft, threadId: threadId,
                                                                        opening: opening))
        if let opening {
            // The question is on the page in the chat's first frame, and
            // the composer never lays the draft out.
            self._rows = State(initialValue: [.optimistic(id: opening.id, content: opening.text, attachments: []),
                                              .typing])
            self._openingQuestion = State(initialValue: opening)
            self._placedQuestion = State(initialValue: opening.id)
        }
        if seed == nil, let cached {
            // A transcript opened before: shown in the first frame, then
            // refreshed by the usual history load.
            self._rows = State(initialValue: Self.historyRows(cached.messages))
            self._currentTitle = State(initialValue: cached.thread.title)
            self._openedFromCache = State(initialValue: true)
        }
        if seed == nil, threadId != nil {
            // Cached or not, a transcript's first frames can sit off its
            // end; the one being left covers them.
            self._heldTranscript = State(initialValue: ChatHandoff.shared.held())
        } else {
            // A conversation that starts here grows from its first
            // question: there is no history to come to rest.
            self._transcriptAtRest = State(initialValue: true)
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
            if let status = seed.status { text.setStatus(status) }
            self._streamText = State(initialValue: text)
            self._didLoadInitial = State(initialValue: true)
        }
    }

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

    /// Where the column starts in the width this view was given: after the
    /// hinge when the list is hidden and the conversation has the whole pane.
    private var columnStart: CGFloat {
        ChatLayoutRules.columnStart(hinge: fold.hinge, minX: columnMinX, width: columnWidth)
    }

    /// The conversation's name, once it has one.
    private var visibleTitle: String? {
        ChatTitleRules.visible(current: currentTitle, initial: initialTitle)
    }

    /// The name on screen. While the transcript being left is still held it
    /// is that transcript's name, so the name and the words change together.
    private var shownTitle: String? {
        if let heldTranscript, heldRows != nil { return heldTranscript.title }
        return visibleTitle
    }

    /// Beside the side rail the page carries its own header. A conversation
    /// keeps the header's line from its first question, before the server
    /// has named it, so the name arriving never moves the transcript.
    private var showsPageHeader: Bool {
        ChatTitleRules.pageHeader(namesItsOwnPage: namesItsOwnPage, title: shownTitle,
                                  isBlank: rows.isEmpty && queue.isEmpty && heldRows == nil)
    }

    /// Something to say above the composer.
    private var hasNotice: Bool {
        recoveryStatus == .waiting || (loadError != nil && !rows.isEmpty) || sendError != nil
            || savingModelBeforeSend || (queuePaused && !queue.isEmpty)
    }

    var body: some View {
        messagesList
            .environment(\.failedTurnRetry, FailedTurnRetryContext(
                retried: retriedFailedTurns,
                retrying: retryingFailedTurn,
                busy: isBusy || hasUnresolvedTurn || isPreparingImages,
                latest: ChatFailedTurnRetry.latestFailed(in: rows),
                perform: { retryFailedTurn($0) }
            ))
            .onChange(of: isComposerFocused) { _, focused in
                if focused { onComposerInteraction?() }
            }
            .onChange(of: rows, initial: true) { _, rows in
                ChatHandoff.shared.show(rows, title: visibleTitle, owner: api, scroll: scrollState)
            }
            .onChange(of: visibleTitle) { _, title in
                ChatHandoff.shared.show(rows, title: title, owner: api, scroll: scrollState)
            }
            .trackScreen("coach.chat", tab: "coach")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .canvasBackground()
            // On the transcript, whose frame ends where the composer's bar
            // begins. Drawn from the bar it would sit outside the bar's own
            // frame, where a bar takes no touches.
            .overlay(alignment: .bottom) {
                JumpToLatestButton(scroll: scrollState, hidden: rows.isEmpty && queue.isEmpty) {
                    jumpRequest += 1
                }
                .padding(.bottom, JumpToLatestButton.gap)
                // Centered on the column.
                .padding(.leading, columnStart)
            }
            // Beside the side rail there is no bar along the top to name the
            // conversation, so the page does, on the transcript's text edge.
            .modifier(ConversationHeader(shown: showsPageHeader, title: shownTitle,
                                         insets: insets, columnStart: columnStart))
            .modifier(ComposerBar(width: columnWidth) {
                VStack(spacing: 0) {
                    if hasNotice {
                        // The transcript shows through the bar, so what the
                        // bar says sits on glass of its own, on the
                        // composer's edges.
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
                                notice("Saving model…", hasActions: false) { EmptyView() }
                                    .accessibilityIdentifier("chat-saving-model")
                            }
                            if queuePaused && !queue.isEmpty {
                                queuePausedBar
                            }
                        }
                        .coachGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .padding(.leading, insets.leading)
                        .padding(.trailing, insets.trailing)
                        .frame(maxWidth: ChatLayoutRules.readingColumn)
                        .frame(maxWidth: .infinity)
                        .transition(.opacity.combined(with: .offset(y: 8)))
                    }
                    composer
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: hasNotice)
                .padding(.leading, columnStart)
            })
            // Measured outside the bar and from the width offered, never from
            // the bar's own: the bar is given this width, so measuring it
            // back would hold the column wide after the pane narrows.
            .frame(minWidth: 0, maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { paneHeight = $0 }
            // Only a display with a fold needs to know where the view sits,
            // so a pushed screen sliding in elsewhere never redraws for it.
            // The width and the place are read together: one without the
            // other would put the fold inside the column for a frame.
            .onGeometryChange(for: ChatColumn.self) { [hasHinge = fold.hinge != nil] proxy in
                ChatColumn(minX: hasHinge ? proxy.frame(in: .global).minX.rounded() : 0, width: proxy.size.width)
            } action: { measured in
                column = measured
                ChatColumn.last = measured
            }
        // iPhone Duo draws its system bars on a side rail on both displays, so
        // the bottom inset holds no home indicator and only leaves a gap under
        // the composer. Ordinary iPhones keep it. Keyboard avoidance is kept.
        .ignoresSafeArea(.container, edges: hasSideRail ? .bottom : [])
        // Where the name goes is read apart from the bottom inset, which the
        // keyboard raises: focusing the composer must not move the name.
        .onGeometryChange(for: ChatChrome.self) { proxy in
            ChatChrome.measured(
                insets: proxy.safeAreaInsets,
                regularWidth: sizeClass == .regular,
                isPad: UIDevice.current.userInterfaceIdiom == .pad
            )
        } action: { measured in
            chrome = measured
            ChatChrome.last = measured
        }
        // A phone's bar names the conversation between Threads and New chat.
        // Beside the side rail the bar draws nothing (the page's own header
        // does), and a new chat has no name to show.
        .modifier(ConversationBarTitle(title: shownTitle, inBar: !namesItsOwnPage))
        .modifier(TranscriptUnderBar(hasSideRail: namesItsOwnPage, underHeader: showsPageHeader))
        .toolbar {
            // A navigation-bar item (not `.keyboard`, which floats over the composer),
            // so iPhone Duo's cover display puts it on the side rail with Back/New chat.
            // A phone's bar keeps its two buttons, so the conversation's name
            // stays centred while typing: there the transcript puts the
            // keyboard away on a scroll, and VoiceOver's escape does too.
            if ChatKeyboardRules.showsHideButton(focused: isComposerFocused, besideRail: namesItsOwnPage) {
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
                    await uncoverWhenSettled()
                    // recoveryStatus is view-local @State, so it doesn't survive leaving and
                    // reopening this thread; re-arm the bar/send-block from the shared store.
                    if let threadId, chatInFlight.inFlight[threadId] != nil {
                        await reconcileDroppedTurn(baselineMessageId: recoveryBaselineMessageId)
                    }
                }
            }
            // A quick load never flashes the cue.
            try? await Task.sleep(for: .milliseconds(ChatLoadingCue.delayMilliseconds))
            if !Task.isCancelled, !didLoadInitial {
                // A wait this long says so, on a clear page.
                heldTranscript = nil
                showsLoadingCue = true
            }
        }
        .task {
            guard openingQuestion != nil else { return }
            // Claimed: no other chat sends it.
            if ChatOpeningSend.requested == conversation { ChatOpeningSend.requested = nil }
            // No model in time (offline, no provider): the question comes
            // off the page and waits in the composer for the person to
            // send, and never goes out later.
            try? await Task.sleep(for: .seconds(ChatOpeningSend.patienceSeconds))
            guard !Task.isCancelled, let unsent = openingQuestion else { return }
            openingQuestion = nil
            withdrawPlacedQuestion()
            if input.isEmpty { input = unsent.text }
        }
        .onChange(of: openingQuestion != nil && chatModel.visibleOption != nil, initial: true) { _, ready in
            if ready { sendOpeningQuestion() }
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

    /// One sentence and ink text buttons, on the bar's glass above the composer.
    private func notice<Actions: View>(_ text: String, hasActions: Bool = true,
                                       @ViewBuilder actions: () -> Actions) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ChatNoticeText(text: text, pane: paneHeight)
            // Actions that do not fit on one line go onto the next, each
            // title whole on a line of its own.
            // Large text fills each title's 44 pt, so the lines get air.
            ChatNoticeActionsLayout(lineSpacing: dynamicTypeSize.isAccessibilitySize ? 6 : 0) { actions() }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.vertical, hasActions && dynamicTypeSize.isAccessibilitySize ? 6 : 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 12)
        // Text buttons are 44 pt tall and bring their own space.
        .padding(.bottom, hasActions ? 0 : 12)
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

    /// The conversation's states (loading, failed, new, transcript), each
    /// kept to the column.
    @ViewBuilder
    private var messagesList: some View {
        if rows.isEmpty, queue.isEmpty, let loadError {
            loadErrorCard(loadError)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.leading, columnStart)
        } else if rows.isEmpty && queue.isEmpty && threadId != nil && !didLoadInitial {
            if let held = heldRows {
                heldPage(held)
            } else {
                loadingCue.padding(.leading, columnStart)
            }
        } else if rows.isEmpty && queue.isEmpty {
            // A new conversation is a blank page: Coach's mark and one line,
            // centered between the bar and the composer and inside the text
            // edges. It shares the composer's column, so the line always
            // sits directly above the field it invites typing into.
            ChatGreetingView(band: greetingBand)
                .padding(.leading, insets.leading)
                .padding(.trailing, insets.trailing)
                .frame(maxWidth: ChatLayoutRules.readingColumn)
                .frame(maxWidth: .infinity)
                .padding(.leading, columnStart)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { contentTopGlobal = $0 }
                .contentShape(Rectangle())
                .onTapGesture { isComposerFocused = false }
        } else {
            transcript
                // Lazy rows are measured as they draw, so a transcript's
                // first frames can sit short of its end or past it. They
                // are not drawn, and the one being left covers them until
                // this one has come to rest.
                .opacity(transcriptAtRest ? 1 : 0)
                .task { await uncoverWhenSettled() }
                .overlay {
                    if let held = heldRows {
                        heldPage(held).background(Theme.Palette.canvas)
                    }
                }
        }
    }

    /// Shows the transcript, and takes the held one away, once this one
    /// rests at its end.
    @MainActor
    private func uncoverWhenSettled() async {
        guard !rows.isEmpty else {
            heldTranscript = nil
            return
        }
        guard heldTranscript != nil || !transcriptAtRest else { return }
        // Watched a frame at a time. Lazy rows are measured as they draw,
        // and for a few frames the end moves about under the scroll view;
        // one left resting above the foot is sent back to it.
        var settle = ChatSettle()
        watching: for _ in 0 ..< ChatHandoff.settleChecks {
            try? await Task.sleep(for: .milliseconds(ChatHandoff.frameMilliseconds))
            switch settle.step(end: scrollState.endEdge, viewport: scrollState.viewportHeight) {
            case .atRest: break watching
            case .goToEnd: scrollState.onHoldBottom?()
            case .wait: break
            }
        }
        transcriptAtRest = true
        heldTranscript = nil
        // The switch ends for the person when the transcript is drawn, not
        // when it was laid out under the one being left.
        ThreadSwitchTrace.transcriptAppeared(thread: threadId, cached: openedFromCache)
    }

    /// History is on its way: the canvas and the composer, and after a moment
    /// one quiet line saying so, nothing shaped like text.
    private var loadingCue: some View {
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
    }

    /// The transcript being left, while this conversation's own loads and
    /// comes to rest.
    private var heldRows: [ChatRow]? {
        guard #available(iOS 18.0, *), let heldTranscript, heldTranscript.belongs(to: api) else { return nil }
        return heldTranscript.rows
    }

    /// The previous conversation exactly as it stood, at its end: something
    /// to look at, nothing to touch.
    private func heldPage(_ held: [ChatRow]) -> some View {
        ScrollView {
            transcriptColumn(VStack(spacing: 0) {
                LazyVStack(spacing: 0) {
                    let handoffs = ChatModelHandoff.changes(Self.turns(held).map(\.rows), live: nil)
                    ForEach(Array(Self.turns(held).enumerated()), id: \.element.id) { index, turn in
                        handoffDivider(handoffs[index])
                        ChatTurnView(
                            rows: turn.rows,
                            portrait: pane?.pose == .portrait,
                            activeTools: [],
                            api: api,
                            cache: attachmentCache,
                            onAttachmentTap: { _ in }
                        )
                        .padding(.top, Self.gapAbove(turn: index, handoff: handoffs[index] != nil))
                    }
                }
                Color.clear
                    .frame(height: 1)
                    .padding(.top, Self.endClearance)
            })
        }
        .scrollContentBackground(.hidden)
        .modifier(InitialBottomAnchor())
        .scrollDisabled(true)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        // Drawn as it was: the same failed turn in full, nothing to retry.
        .environment(\.failedTurnRetry, FailedTurnRetryContext(
            busy: true, latest: ChatFailedTurnRetry.latestFailed(in: held)))
    }

    /// The transcript's column: its text edges, its measure and its place
    /// beside the fold.
    private func transcriptColumn(_ content: some View) -> some View {
        content
            .padding(.leading, insets.leading)
            .padding(.trailing, insets.trailing)
            .padding(.top, showsPageHeader ? Self.transcriptTopUnderHeader : Self.transcriptTop)
            .coordinateSpace(name: FoldClearanceSpace.contentSpace)
            .environment(\.coachInsets, insets)
            .environment(\.foldClearance, foldClearance)
            .frame(maxWidth: ChatLayoutRules.readingColumn)
            .frame(maxWidth: .infinity)
            .padding(.leading, columnStart)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                transcriptColumn(VStack(spacing: 0) {
                    LazyVStack(spacing: 0) {
                        if rows.isEmpty, let loadError {
                            loadErrorCard(loadError)
                        }
                        let handoffs = ChatModelHandoff.changes(Self.turns(rows).map(\.rows), live: liveModelPref)
                        ForEach(Array(Self.turns(rows).enumerated()), id: \.element.id) { index, turn in
                            handoffDivider(handoffs[index])
                            ChatTurnView(
                                rows: turn.rows,
                                portrait: pane?.pose == .portrait,
                                thinking: index == lastTurnIndex && showsThinkingCue,
                                activeTools: activeTools,
                                liveNotes: streamText.notes,
                                liveStatus: streamText.status,
                                api: api,
                                cache: attachmentCache,
                                onAttachmentTap: { selectedAttachment = $0 }
                            )
                            .padding(.top, Self.gapAbove(turn: index, handoff: handoffs[index] != nil))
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
                            .padding(.top, Self.turnGap)
                        }
                    }
                    .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: rows.count)
                    .onAppear { ThreadSwitchTrace.mark("transcript laid out", thread: threadId) }
                    // The end marker sits under the clearance, so going to
                    // the end rests the last line clear of the composer.
                    Color.clear
                        .frame(height: 1)
                        .padding(.top, Self.endClearance)
                        .id(Self.bottomAnchorId)
                        // Any frame change, including a split-view
                        // relayout, reports where the end now is.
                        .onGeometryChange(for: CGFloat.self) { proxy in
                            proxy.frame(in: .named(Self.scrollSpace)).maxY
                        } action: { maxY in
                            scrollState.update(bottomEdge: maxY)
                        }
                })
            }
            .scrollContentBackground(.hidden)
            .coordinateSpace(name: Self.scrollSpace)
            .modifier(TranscriptViewport(pose: pane?.pose, top: $contentTopGlobal))
            .background {
                GeometryReader { geometry in
                    // The scroll view's own frame ends where the composer's
                    // bar begins; only its content runs on beneath.
                    Color.clear
                        .onChange(of: geometry.size.height, initial: true) { _, height in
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
            // A scroll puts the keyboard away in one motion. Interactive dismissal
            // tracked the finger and, on the open Duo's split keyboard, could be
            // left resting partway when the drag ended (George, 2026-12-10).
            .scrollDismissesKeyboard(.immediately)
            .onChange(of: rows.last?.id) { _, newLastId in
                // To the end marker, not the row: the "Thinking…" line and
                // the live work row are drawn under the last row.
                if newLastId != nil, scrollState.isAtBottom {
                    withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom) }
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
    /// The same, under the page's own header: clear of the fade beneath it.
    static let transcriptTopUnderHeader: CGFloat = 24
    /// Space between one turn's answer and the next question.
    static let turnGap: CGFloat = 30
    /// Space under the last line at rest, on top of the composer's own
    /// margin. Nothing is drawn between the transcript and the composer, so
    /// this is only air: enough that the newest line belongs to the page
    /// and not to the field, and more than `ChatScrollState.endSlack`, so
    /// the latest-reply arrow shows before that line is under the glass.
    static let endClearance: CGFloat = 14

    /// Where the scroll content starts in pane coordinates, once measured.
    private var contentTop: CGFloat? { contentTopGlobal.map { $0 - paneTop } }

    private var lastTurnIndex: Int { Self.turns(rows).count - 1 }

    /// Space above a turn: none for the first, the turn gap otherwise, and
    /// a shorter one under a model handoff divider, which takes the gap above.
    nonisolated static func gapAbove(turn index: Int, handoff: Bool) -> CGFloat {
        if handoff { return handoffGap }
        return index > 0 ? turnGap : 0
    }

    static let handoffGap: CGFloat = 18

    @ViewBuilder
    private func handoffDivider(_ change: ChatModelHandoff.Change?) -> some View {
        if let change {
            let options = chatModel.selection.options
            ModelHandoffDivider(from: ChatModelHandoff.option(change.from, in: options),
                                to: ChatModelHandoff.option(change.to, in: options))
                .padding(.top, Self.turnGap)
        }
    }

    /// The reply to the last question is still owed but nothing on screen says
    /// so (no live work row): a quiet "Thinking…" under the question.
    private var showsThinkingCue: Bool {
        ChatThinkingCue.isNeeded(
            rows: rows, awaitingReply: isSending || hasUnresolvedTurn || recoveryStatus != nil)
    }

    /// Held portrait, inline charts are pushed below the fold band rather
    /// than drawn across it.
    private var foldClearance: FoldClearanceSpace? {
        guard pane?.pose == .portrait, let band = pane?.band, let contentTop else { return nil }
        return FoldClearanceSpace(originY: contentTop, band: band)
    }

    /// The portrait fold band in the greeting's own coordinates, so the
    /// greeting keeps to one page.
    private var greetingBand: ClosedRange<CGFloat>? {
        guard pane?.pose == .portrait, let band = pane?.band, let contentTop else { return nil }
        return (band.lowerBound - contentTop) ... (band.upperBound - contentTop)
    }

    /// One glass field. A short draft shares a center line with Attach, the
    /// model and Send; a longer one sits above them. Send is ink only when
    /// there is something to send.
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

                // One row while the draft fits on a line beside the controls;
                // a longer draft, or large text, takes the whole width and
                // the controls move to a row beneath it. The same four views
                // either way, so the field keeps its focus and its caret.
                ChatComposerLayout(stacked: composerStacks) {
                    PhotosPicker(
                        selection: $photoPickerItems,
                        maxSelectionCount: max(1, 3 - pendingImages.count),
                        matching: .images
                    ) {
                        Image(systemName: "plus")
                            .font(.system(size: composerGlyph(17), weight: .medium))
                            .foregroundStyle(Theme.Palette.ink)
                            .frame(width: composerControlDiameter, height: composerControlDiameter)
                            .background(Theme.Palette.ground, in: Circle())
                            .frame(width: composerControlWidth, height: composerControlHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ChatPressStyle())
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
                        .accessibilityAction(.escape) { isComposerFocused = false }
                        .id(ComposerFieldIdentity(width: Int(composerFieldWidth.rounded()), resets: composerResetCount,
                                                  textSize: dynamicTypeSize))
                        .padding(.leading, composerStacks ? ChatComposerRules.stackedFieldInset : 8)
                        .padding(.trailing, composerStacks ? ChatComposerRules.stackedFieldInset : 4)
                        .padding(.top, composerStacks ? ChatComposerRules.stackedFieldTop : ChatComposerRules.fieldPadding)
                        .padding(.bottom, composerStacks ? 2 : ChatComposerRules.fieldPadding)
                        .frame(minHeight: composerStacks ? nil : composerRowHeight)
                        .accessibilityIdentifier("chat-message-input")

                    // The model, as its maker's mark, beside Send.
                    // Compact only where it shares the row with a draft.
                    CoachModelPicker(disabled: isSending, compact: modelButtonIsCompact, height: composerControlHeight,
                                     scale: composerControlDiameter / ChatComposerRules.controlDiameter,
                                     store: chatModel, presenting: $showModelPicker)
                        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: modelButtonIsCompact)
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                            if modelButtonIsCompact { modelButtonWidth = width }
                        }

                    composerAction
                        .sensoryFeedback(.impact(weight: .light), trigger: isSending) { _, sending in sending }
                }
                .padding(.horizontal, ChatComposerRules.glassInset)
                .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: composerStacks)
            }
            .padding(.top, pendingImages.isEmpty && !isPreparingImages ? 3 : 8)
            .padding(.bottom, 3)
            .coachGlass(in: RoundedRectangle(cornerRadius: composerCornerRadius, style: .continuous))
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
                        .font(.system(size: composerGlyph(13), weight: .bold))
                        .foregroundStyle(Theme.Palette.buttonInk)
                }
                .frame(width: composerControlDiameter, height: composerControlDiameter)
                .frame(width: composerControlWidth, height: composerControlHeight)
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
                        .font(.system(size: composerGlyph(15), weight: .bold))
                        .foregroundStyle(canSend ? Theme.Palette.buttonInk : Theme.Palette.ink3)
                }
                .frame(width: composerControlDiameter, height: composerControlDiameter)
                .frame(width: composerControlWidth, height: composerControlHeight)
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

    /// Height of the composer's one-line row at the current text size.
    private var composerRowHeight: CGFloat {
        let role = Theme.TypeRole.heroCaption
        return ChatComposerRules.rowHeight(
            lineHeight: role.uiFont(pointSize: role.scaledSize(dynamicTypeSize)).lineHeight)
    }

    /// Whether the draft has the composer's width to itself, with the
    /// controls on a row beneath it.
    private var composerStacks: Bool {
        let role = Theme.TypeRole.heroCaption
        let font = role.uiFont(pointSize: role.scaledSize(dynamicTypeSize))
        return ChatComposerRules.stacks(
            text: input,
            lineWidth: (input as NSString).size(withAttributes: [.font: font]).width,
            available: ChatComposerRules.fieldWidth(composer: composerFieldWidth, modelButton: modelButtonWidth),
            accessibilitySize: dynamicTypeSize.isAccessibilitySize)
    }

    private var modelButtonIsCompact: Bool { !input.isEmpty && !composerStacks }

    /// Attach, the model and Send: as tall as the one-line row they share
    /// with the draft, or their own target height on a row of their own.
    private var composerControlHeight: CGFloat {
        composerStacks ? ChatComposerRules.controlTarget(diameter: composerControlDiameter) : composerRowHeight
    }

    /// The round controls' size at this text size. Beside the draft they
    /// stay inside the row; on a row of their own they grow with the type.
    private var composerControlDiameter: CGFloat {
        ChatComposerRules.controlDiameter(textScale: textScale, row: composerStacks ? nil : composerRowHeight)
    }

    private var composerControlWidth: CGFloat {
        ChatComposerRules.controlTarget(diameter: composerControlDiameter)
    }

    /// A control's glyph, grown in step with its circle.
    private func composerGlyph(_ size: CGFloat) -> CGFloat {
        (size * composerControlDiameter / ChatComposerRules.controlDiameter).rounded()
    }

    /// A capsule around one row; the same corners once the box is taller.
    private var composerCornerRadius: CGFloat {
        composerStacks
            ? ChatComposerRules.stackedCornerRadius + (composerControlHeight - ChatComposerRules.controlHeight) / 2
            : (composerRowHeight + 2 * ChatComposerRules.glassInset) / 2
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

    /// Sends the request the chat opened with. It never passes through the
    /// composer: its question is already on the page.
    @MainActor
    private func sendOpeningQuestion() {
        guard let question = openingQuestion, let model = chatModel.visibleOption, !isSending else { return }
        openingQuestion = nil
        let submission = ChatSubmission(draft: ChatDraft(text: question.text, images: []), modelPref: model.id)
        sendError = nil
        isSending = true
        let account = chatModel.account
        sendTask = Task { _ = await send(submission, fromQueue: false, account: account) }
    }

    /// Takes an opening question that was drawn but never sent back off the
    /// page.
    @MainActor
    private func withdrawPlacedQuestion() {
        guard let placed = placedQuestion else { return }
        placedQuestion = nil
        rows.removeAll { row in
            if case .typing = row { return true }
            if case .optimistic(let id, _, _) = row, id == placed { return true }
            return false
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
        withdrawPlacedQuestion()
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
        liveModelPref = expectedModel.modelPref
        sendError = nil
        endRecovery()
        let baselineMessageId = latestPersistedMessageId
        let optimisticId: UUID
        if let placed = placedQuestion {
            // An opening request drew its question and "Thinking…" already.
            placedQuestion = nil
            optimisticId = placed
        } else {
            optimisticId = UUID()
            rows.append(
                .optimistic(
                    id: optimisticId,
                    content: trimmed,
                    attachments: draft.images
                )
            )
            rows.append(.typing)
        }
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

                case .status(let line):
                    streamText.setStatus(line)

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
            workLog: workLog, presentationBlocks: blocks, model: liveModelPref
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
    /// A text field keeps the height it measured at the old text size.
    let textSize: DynamicTypeSize
}

/// One turn: the question in its bubble, then what Coach read and the answer
/// set straight on the page. Beside the fold (landscape) and folded it is one column.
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
    var liveStatus: String?
    let api: APIClient
    let cache: ChatAttachmentCache
    let onAttachmentTap: (ChatAttachment) -> Void

    /// The answer's first words have arrived.
    private var answering: Bool {
        rows.contains { if case .streaming = $0 { return true }; return false }
    }

    private func bubble(_ row: ChatView.ChatRow, _ part: MessageBubble.Part, first: Bool = false) -> MessageBubble {
        MessageBubble(row: row, part: part, first: first,
                      measure: portrait ? ChatTurnLayout.portraitMeasure : nil,
                      activeTools: activeTools, liveNotes: liveNotes, liveStatus: liveStatus,
                      answering: answering, api: api, cache: cache,
                      onAttachmentTap: onAttachmentTap)
    }

    var body: some View {
        if portrait && ChatTurnLayout.splitsColumns(rows) {
            twoColumns
        } else {
            oneColumn
        }
    }

    private var oneColumn: some View {
        let rows = ChatThinkingCue.withoutIdleWorkRow(rows, hasTools: !activeTools.isEmpty)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                bubble(row, .whole)
                    .padding(.top, index == 0 ? 0 : MessageBubble.gapBefore(row))
                    .id(row.id)
                    // "Thinking…" goes the moment the answer's first words
                    // take its place, so the two are never drawn together.
                    .transition(ChatThinkingCue.isIdleWorkRow(row) ? .identity : .opacity)
            }
            if thinking { thinkingCue }
        }
    }

    private var thinkingCue: some View {
        CoachWorkingLine(text: "Thinking…")
            .padding(.top, 10)
            .accessibilityLabel("Coach is thinking")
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

/// One row's pieces: the question is in its bubble, what Coach read is `ink2`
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
    /// The one line that says what Coach is doing while it works.
    var liveStatus: String?
    /// The answer has started streaming under this turn's work row.
    var answering = false
    let api: APIClient
    let cache: ChatAttachmentCache
    let onAttachmentTap: (ChatAttachment) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 10 pt under the question when Coach read something, 16 when it answers directly.
    static func gapBefore(_ row: ChatView.ChatRow) -> CGFloat {
        switch row {
        case .typing: return 10
        case .persisted(let message), .completed(_, let message):
            return message.role == .assistant
                && CoachWorkLogView.sentence(for: message.workLog, stopped: message.status == .aborted) != nil ? 10 : 16
        default: return 16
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
            if part == .whole || part == .margin {
                LiveCoachWorkView(tools: activeTools, notes: liveNotes, status: liveStatus, answering: answering)
            }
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
        // The reader's own words sit on a raised surface against the trailing
        // edge, so a question is never mistaken for one of Coach's headings.
        // Beside its answer (portrait's two columns) it keeps the leading edge.
        let alignment: HorizontalAlignment = part == .margin ? .leading : .trailing
        return VStack(alignment: alignment, spacing: 8) {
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
                ChatQuestionBubble(text: content, ink: ChatRowStyle.questionInk(row))
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = content
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                    }
            }
        }
        .padding(.leading, part == .margin ? 0 : ChatQuestionBubble.gutter(dynamicTypeSize))
        .frame(maxWidth: measure ?? ChatLayoutRules.readingMeasure, alignment: Alignment(horizontal: alignment, vertical: .top))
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
            .frame(maxWidth: part == .answer ? ChatLayoutRules.readingMeasure : (measure ?? ChatLayoutRules.readingMeasure),
                   alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .modifier(AnswerMenu(summary: summary, markdown: content.isEmpty ? summary : content,
                                 enabled: !isStreaming))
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

/// Copy and Share for a finished answer, on a long press. The menu's
/// preview is the answer's opening at reading size: the system's own preview
/// is the whole view scaled to fit, which turns a long answer into a column
/// of unreadable specks.
private struct AnswerMenu: ViewModifier {
    let summary: String
    /// The answer as written, for the preview.
    let markdown: String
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
                } preview: {
                    AnswerPreview(markdown: markdown)
                }
                .accessibilityAction(named: "Copy answer") { UIPasteboard.general.string = summary }
        } else {
            content
        }
    }
}

/// The opening of an answer, as the long-press menu shows it.
enum AnswerExcerpt {
    /// About a dozen lines at the default text size.
    static let limit = 520

    /// The answer's first paragraphs, up to `limit` characters, and whether
    /// anything was left out. Whole paragraphs where they fit; a first
    /// paragraph longer than the limit is cut at a word.
    static func opening(_ markdown: String, limit: Int = limit) -> (text: String, isCut: Bool) {
        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return (trimmed, false) }
        var kept: [Substring] = []
        var length = 0
        for paragraph in trimmed.split(separator: "\n\n", omittingEmptySubsequences: true) {
            guard length + paragraph.count <= limit else { break }
            kept.append(paragraph)
            length += paragraph.count + 2
        }
        if !kept.isEmpty { return (kept.joined(separator: "\n\n"), true) }
        let head = trimmed.prefix(limit)
        let cut = head.lastIndex(where: \.isWhitespace).map { head[..<$0] } ?? head
        return (String(cut), true)
    }
}

/// What lifts off the page when an answer is long-pressed: its opening lines
/// at the size they are read, fading out where the answer runs on.
private struct AnswerPreview: View {
    let markdown: String

    @State private var height: CGFloat = 0

    private static let width: CGFloat = 340
    private static let maximumHeight: CGFloat = 232
    private static let fade: CGFloat = 48

    var body: some View {
        let excerpt = AnswerExcerpt.opening(markdown)
        let shown = height > 0 ? min(height, Self.maximumHeight) : Self.maximumHeight
        let runsOn = excerpt.isCut || height > Self.maximumHeight
        MarkdownView(content: excerpt.text, style: .chat)
            .foregroundStyle(Theme.Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .frame(width: Self.width - 2 * SheetSurface.margin, height: shown, alignment: .topLeading)
            .clipped()
            .mask {
                LinearGradient(
                    stops: [.init(color: .black, location: 0),
                            .init(color: .black, location: runsOn ? 1 - Self.fade / max(shown, Self.fade) : 1),
                            .init(color: runsOn ? .clear : .black, location: 1)],
                    startPoint: .top, endPoint: .bottom)
            }
            .padding(SheetSurface.margin)
            .background(SheetSurface.color)
    }
}

/// A question as the reader sent it: their words on the `ground` surface.
/// Regular weight, so it reads as a message and not as a heading. Shared by
/// sent questions and ones still queued.
struct ChatQuestionBubble: View {
    /// Space kept clear on the bubble's far side, so a long question still
    /// reads as set against one edge. Less at accessibility text sizes,
    /// where a narrow column holds only a few words to the line.
    static func gutter(_ size: DynamicTypeSize) -> CGFloat {
        size.isAccessibilitySize ? 20 : 44
    }
    static let cornerRadius: CGFloat = 20

    let text: String
    var ink: Color = Theme.Palette.ink

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        Text(text)
            .typeRole(.heroCaption)
            .foregroundStyle(ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 15)
            .padding(.top, 9)
            .padding(.bottom, 10)
            .background(Theme.Palette.ground, in: shape)
            .contentShape(.contextMenuPreview, shape)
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
    /// Height of the transcript that can be read: down to the composer's bar.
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

    /// Where the transcript's end marker was last measured in the viewport.
    var endEdge: CGFloat? { lastBottomEdge }

    /// A split-view reappearance during folding must not repeat the initial jump.
    func takeInitialPosition() -> Bool {
        guard !positionedHistory else { return false }
        positionedHistory = true
        return true
    }

    /// How far the end may sit under the composer and still count as the
    /// end: a bounce, or a rounding of a point or two. Past it the newest
    /// line is going out of sight and "Latest reply" shows.
    static let endSlack: CGFloat = 12

    /// `bottomEdge` is the end-of-transcript marker's y in the scroll viewport.
    func update(bottomEdge: CGFloat) {
        lastBottomEdge = bottomEdge
        refreshPosition()
    }

    private func refreshPosition() {
        guard viewportHeight > 0, let bottomEdge = lastBottomEdge else { return }
        let atBottom = bottomEdge <= viewportHeight + Self.endSlack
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

/// Decides when a transcript that has just opened has come to rest, from one
/// reading a frame of where its end is.
struct ChatSettle {
    enum Step: Equatable {
        /// Not there yet; look again next frame.
        case wait
        /// The end is off the viewport's foot: scroll to it, then look again.
        case goToEnd
        case atRest
    }

    private var lastEnd: CGFloat?
    private var onFoot = 0
    private var unmoved = 0

    /// Frames the end must hold to count as rest. The first layout puts the
    /// end on the foot before the lazy rows above it are measured, so one
    /// frame there proves nothing.
    static let stillFrames = 2

    static func isOnFoot(end: CGFloat, viewport: CGFloat) -> Bool {
        viewport > 0 && abs(end - viewport) <= ChatScrollState.endSlack
    }

    /// At rest once the end has stayed on the viewport's foot. Off the foot
    /// (rows shrank and left canvas under the last line, or grew and pushed
    /// it below) the transcript is sent to its end. One that will not move
    /// is at rest where it is: a transcript shorter than the viewport never
    /// reaches the foot.
    mutating func step(end: CGFloat?, viewport: CGFloat) -> Step {
        guard viewport > 0, let end else { return .wait }
        defer { lastEnd = end }
        if Self.isOnFoot(end: end, viewport: viewport) {
            unmoved = 0
            onFoot += 1
            return onFoot >= Self.stillFrames ? .atRest : .wait
        }
        onFoot = 0
        unmoved = end == lastEnd ? unmoved + 1 : 0
        return unmoved >= Self.stillFrames ? .atRest : .goToEnd
    }
}

/// A notice's sentence. A long one, or one at a large text size, scrolls in
/// its share of the conversation's height, so the card never takes the
/// transcript's place and its actions stay on screen beneath.
private struct ChatNoticeText: View {
    let text: String
    let pane: CGFloat

    @State private var height: CGFloat = 0

    private static let fade: CGFloat = 24
    private var shown: CGFloat { ChatLayoutRules.noticeTextHeight(content: height, pane: pane) }

    var body: some View {
        ScrollView {
            Text(text)
                .typeRole(.rowNote)
                .foregroundStyle(Theme.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicatorsFlash(onAppear: true)
        .frame(height: shown)
        // A sentence that runs on fades out, so a cut line reads as more
        // to scroll to and not as the end.
        .mask {
            LinearGradient(
                stops: [.init(color: .black, location: 0),
                        .init(color: .black, location: height > shown ? 1 - Self.fade / max(shown, Self.fade) : 1),
                        .init(color: height > shown ? .clear : .black, location: 1)],
                startPoint: .top, endPoint: .bottom)
        }
    }
}

/// Floats over the transcript's end, centered above the composer, whenever
/// the newest message is out of view.
private struct JumpToLatestButton: View {
    /// Space between the button and the composer.
    static let gap: CGFloat = 12

    let scroll: ChatScrollState
    let hidden: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var taps = 0

    var body: some View {
        let visible = !scroll.isAtBottom && !hidden
        ZStack {
            if visible {
                button
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.8)).combined(with: .offset(y: 8)))
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.25), value: visible)
        .sensoryFeedback(.selection, trigger: taps)
    }

    private var button: some View {
        Button {
            taps += 1
            action()
        } label: {
            Image(systemName: "arrow.down")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.Palette.ink)
                .frame(width: 40, height: 40)
                .coachGlass(in: Circle(), interactive: true)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Latest reply")
        .accessibilityHint("Scrolls to the newest message")
        .accessibilityIdentifier("chat-jump-to-latest")
    }
}

/// The composer and its notices as a bar over the transcript's end. The
/// transcript scrolls under it untouched, as it does under a floating
/// composer in a desktop chat app: on iOS 26 only the composer's own glass
/// frosts what passes beneath, with no blurred or tinted band across the
/// screen's foot. A band stopped short at the side rail, leaving content
/// beside it sharp, and read as a slab. Before iOS 26 the lines fade into
/// the canvas instead.
private struct ComposerBar<Bar: View>: ViewModifier {
    /// The conversation's width. A bar is offered no width of its own, and
    /// would shrink to the composer's narrowest.
    let width: CGFloat
    @ViewBuilder let bar: () -> Bar

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .safeAreaBar(edge: .bottom, spacing: 0) {
                    bar()
                        .frame(width: width > 0 ? width : nil)
                }
                .scrollEdgeEffectHidden(true, for: .bottom)
        } else {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                bar().background {
                    LinearGradient(
                        stops: [
                            .init(color: Theme.Palette.canvas.opacity(0), location: 0),
                            .init(color: Theme.Palette.canvas.opacity(0.9), location: 0.5),
                            .init(color: Theme.Palette.canvas, location: 1)
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                    .padding(.top, -24)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                }
            }
        }
    }
}

/// A conversation opened by a button that already asked the question
/// ("Review with Coach") sends it once, without a second tap. The question
/// is on the page from the chat's first frame and goes out when a model is
/// ready; it is never a draft in the composer unless no model comes.
enum ChatOpeningSend {
    /// The question a chat opens with.
    struct Question: Equatable {
        let id = UUID()
        let text: String
    }

    /// How long the question waits for a model before it is handed to the
    /// composer as a draft.
    static let patienceSeconds: Double = 6

    /// The compose request whose chat sends as it opens, until that chat
    /// claims it. Read while the chat is being built, before it has an
    /// environment to ask.
    @MainActor static var requested: UUID?

    /// The question to send, when this conversation is the one the request
    /// was made for and is still the new chat it opened as.
    static func question(requested: UUID?, conversation: UUID?, threadId: Int?, draft: String?) -> Question? {
        guard let requested, requested == conversation, threadId == nil else { return nil }
        let text = (draft ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : Question(text: text)
    }

    /// What the composer starts with: nothing when the draft is already on
    /// the page as a question, or when the chat it was written for has
    /// since been sent (a chat rebuilt after its first message has a thread).
    static func composerDraft(_ draft: String?, threadId: Int?, opening: Question?) -> String {
        guard opening == nil, threadId == nil else { return "" }
        return draft ?? ""
    }
}

/// Which name a conversation shows.
enum ChatTitleRules {
    /// The thread's own title, or the one it was opened with while it loads.
    /// Nil for a conversation that has none yet (a new chat): nothing is
    /// drawn rather than a placeholder.
    static func visible(current: String?, initial: String?) -> String? {
        for candidate in [current, initial] {
            if let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }

    /// Whether the page draws its own header line: only where no bar runs
    /// along the top, and never on a blank new chat. A conversation without
    /// a name yet keeps the line's height, so the name arriving after the
    /// first reply moves nothing.
    static func pageHeader(namesItsOwnPage: Bool, title: String?, isBlank: Bool) -> Bool {
        namesItsOwnPage && (title != nil || !isBlank)
    }
}

/// The conversation's name in a phone's top bar. The bar always carries the
/// name for the system (accessibility, the app switcher); it is drawn only
/// where the bar runs along the top and the conversation has a name.
private struct ConversationBarTitle: ViewModifier {
    let title: String?
    let inBar: Bool

    private var draws: Bool { inBar && title != nil }

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .navigationTitle(title ?? "New chat")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(removing: draws ? nil : .title)
        } else {
            content
                .navigationTitle(title ?? "New chat")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        if draws, let title {
                            Text(title).font(.headline).lineLimit(1)
                        } else {
                            Color.clear.frame(width: 1, height: 1)
                        }
                    }
                }
        }
    }
}

/// The conversation's name at the top of its page, where the system bars are
/// on the side rail: one quiet line on the transcript's text edge, in a band
/// of canvas of its own, as a bar would hold it. It stays put while the
/// transcript scrolls. Nothing of the transcript shows inside the band, so no
/// passing line is read against the name; below the band lines fade out of
/// the canvas over about one line.
private struct ConversationHeader: ViewModifier {
    let shown: Bool
    let title: String?
    let insets: CoachInsets
    let columnStart: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How far below the band the transcript fades in: about one line of the
    /// transcript, at any text size.
    @ScaledMetric(relativeTo: .body) private var fade: CGFloat = ChatHeaderRules.fade

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.safeAreaBar(edge: .top, spacing: 0) { header }
        } else {
            content.safeAreaInset(edge: .top, spacing: 0) { header }
        }
    }

    @ViewBuilder
    private var header: some View {
        if shown {
            // A space keeps the line's height before the name arrives.
            Text(title ?? " ")
                .typeRole(.sectionLabel)
                .foregroundStyle(Theme.Palette.ink2)
                .lineLimit(1)
                .truncationMode(.tail)
                // Capped as a system bar's title is; the full name at the
                // largest sizes is in the large content viewer.
                .dynamicTypeSize(...ChatHeaderRules.largestTextSize)
                .accessibilityShowsLargeContentViewer {
                    Text(title ?? "")
                }
                .id(title)
                .transition(.opacity)
                // The transcript's own column, so the name starts on
                // the edge its lines do.
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, insets.leading)
                .padding(.trailing, insets.trailing)
                .frame(maxWidth: ChatLayoutRules.readingColumn)
                .frame(maxWidth: .infinity)
                .padding(.leading, columnStart)
                .padding(.top, ChatHeaderRules.above)
                .padding(.bottom, ChatHeaderRules.below)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: title)
                .background(alignment: .top) {
                    // Canvas the whole height of the band, then the fade
                    // hanging below it over the transcript.
                    GeometryReader { band in
                        VStack(spacing: 0) {
                            Theme.Palette.canvas
                                .frame(height: band.size.height)
                            LinearGradient(
                                stops: ChatHeaderRules.fadeStops.map {
                                    .init(color: Theme.Palette.canvas.opacity($0.opacity), location: $0.location)
                                },
                                startPoint: .top, endPoint: .bottom
                            )
                            .frame(height: fade)
                        }
                        .frame(height: band.size.height, alignment: .top)
                    }
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
                }
                .accessibilityHidden(title == nil)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("chat-title")
        }
    }
}

/// The page header's band and the fade under it.
enum ChatHeaderRules {
    /// Space above the name.
    static let above: CGFloat = 6
    /// Canvas kept below the name before any of the transcript shows: more
    /// than a line's descent, so no passing line touches the name.
    static let below: CGFloat = 12
    /// Height of the fade under the band at the default text size.
    static let fade: CGFloat = 24
    /// The canvas's strength down the fade. It holds nearly full for the
    /// first part, so a line resting just under the band stays well below
    /// the name's own contrast, then lets go.
    static let fadeStops: [(opacity: Double, location: Double)] = [
        (1, 0), (0.92, 0.35), (0.5, 0.7), (0, 1)
    ]
    /// The name grows with the text size this far, as a bar's title does.
    static let largestTextSize: DynamicTypeSize = .accessibility1
}

/// When the bar offers "Hide keyboard".
enum ChatKeyboardRules {
    /// Only beside the side rail, where the button joins the rail and the
    /// bar draws no name. Along a phone's top bar it would push the
    /// conversation's name off centre every time the composer is focused.
    static func showsHideButton(focused: Bool, besideRail: Bool) -> Bool {
        focused && besideRail
    }
}

/// The top of the transcript. On iOS 26 lines pass under the bar's glass
/// buttons through the system's soft scroll edge, as they do under the
/// composer. Beside the side rail the bar holds nothing over the
/// conversation (Back and New chat are on the rail), so there is no edge to
/// soften and the lines run clean to the top. Earlier systems keep a canvas
/// bar, except beside the rail, where it would only be a blank band.
private struct TranscriptUnderBar: ViewModifier {
    let hasSideRail: Bool
    /// The page draws its own header, which the transcript scrolls under.
    var underHeader = false

    /// How far below the bar the transcript fades out.
    private static let fade: CGFloat = 20

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                // The soft edge alone leaves lines readable behind the
                // conversation's name, in the same ink. They fade into the
                // canvas as they reach the bar instead.
                .overlay(alignment: .top) {
                    if !hasSideRail {
                        VStack(spacing: 0) {
                            Theme.Palette.canvas
                                .ignoresSafeArea(.container, edges: .top)
                                .frame(height: 1)
                            LinearGradient(
                                colors: [Theme.Palette.canvas, Theme.Palette.canvas.opacity(0)],
                                startPoint: .top, endPoint: .bottom
                            )
                            .frame(height: Self.fade)
                        }
                        .allowsHitTesting(false)
                    }
                }
                .toolbarBackground(.hidden, for: .navigationBar)
                .scrollEdgeEffectStyle(.soft, for: .top)
                .scrollEdgeEffectHidden(hasSideRail && !underHeader, for: .top)
        } else {
            content
                .toolbarBackground(Theme.Palette.canvas, for: .navigationBar)
                .toolbarBackground(hasSideRail ? .hidden : .visible, for: .navigationBar)
        }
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

/// Measures where the transcript's content starts (global y, before any
/// scrolling). Beside the fold the scroll indicator sits 12 pt in from the
/// rail instead of on the pane edge.
private struct TranscriptViewport: ViewModifier {
    let pose: PaneGeometry.Pose?
    @Binding var top: CGFloat?

    func body(content: Content) -> some View {
        content
            .contentMargins(.trailing, pose == .landscape ? ChatTurnLayout.landscapeIndicatorInset : 0,
                            for: .scrollIndicators)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.frame(in: .global).minY + proxy.safeAreaInsets.top
            } action: { top = $0 }
    }
}

/// When the transcript shows a "Thinking…" cue.
enum ChatThinkingCue {
    /// The last row is a question and a reply is owed, with no live work row
    /// on screen to say so.
    static func isNeeded(rows: [ChatView.ChatRow], awaitingReply: Bool) -> Bool {
        guard awaitingReply, let last = rows.last else { return false }
        return last.startsTurn
    }

    /// The rows to draw while a reply runs. The work row says "Thinking…"
    /// until there is something to show; once the answer's words are
    /// arriving they say it, and the line would only sit above them. A row
    /// with tools to report stays.
    static func isIdleWorkRow(_ row: ChatView.ChatRow) -> Bool {
        if case .typing = row { return true }
        return false
    }

    static func withoutIdleWorkRow(_ rows: [ChatView.ChatRow], hasTools: Bool) -> [ChatView.ChatRow] {
        guard !hasTools, rows.contains(where: { if case .streaming = $0 { return true }; return false }) else {
            return rows
        }
        return rows.filter { !isIdleWorkRow($0) }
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
