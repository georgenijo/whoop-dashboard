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
    @Environment(\.horizontalSizeClass) private var sizeClass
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
    @State private var queue = ChatSendQueue<ChatDraft>()
    @State private var loadError: String?
    @State private var sendError: String?
    @State private var didLoadInitial = false
    @State private var streamingAssistant: StreamingAssistant?
    @State private var streamBuffer = ChatStreamBuffer()
    @State private var streamFlushTask: Task<Void, Never>?
    @State private var activeTools: [LiveToolActivity] = []
    @State private var recoveryStatus: RecoveryStatus?
    @State private var showAbandonRecoveryConfirmation = false
    @State private var photoPickerItems: [PhotosPickerItem] = []
    @State private var pendingImages: [PendingChatImage] = []
    @State private var isPreparingImages = false
    @State private var selectedAttachment: ChatAttachment?
    @State private var attachmentCache = ChatAttachmentCache()
    @State private var scrollState = ChatScrollState()
    @State private var jumpRequest = 0
    @FocusState private var isComposerFocused: Bool

    /// `initialDraft` only pre-fills the composer; nothing is sent until the user taps send.
    /// `conversation` identifies a new chat to its container (CoachView), which
    /// is told the thread id once the server assigns one.
    /// Fixed transcript for previews and rendering tests; skips the network.
    struct Seed {
        var messages: [ChatMessage] = []
        var sending = false
        var tools: [LiveToolActivity] = []
    }

    init(threadId: Int?, initialTitle: String?, initialDraft: String? = nil, conversation: UUID? = nil,
         seed: Seed? = nil, onComposerInteraction: (() -> Void)? = nil) {
        self.initialTitle = initialTitle
        self.conversation = conversation
        self.onComposerInteraction = onComposerInteraction
        self._threadId = State(initialValue: threadId)
        self._input = State(initialValue: initialDraft ?? "")
        if let seed {
            var seeded = seed.messages.map { ChatRow.persisted($0) }
            if seed.sending { seeded.append(.typing) }
            self._rows = State(initialValue: seeded)
            self._isSending = State(initialValue: seed.sending)
            self._activeTools = State(initialValue: seed.tools)
            self._didLoadInitial = State(initialValue: true)
        }
    }

    /// Each starter names the data Coach reads for it.
    static let starterPrompts: [(prompt: String, reads: String)] = [
        ("Why is my recovery where it is today?", "Recovery · HRV · Sleep"),
        ("What should I train today?", "Plans · Strain"),
        ("How did I sleep this week?", "Sleep · 7 nights"),
        ("Compare this week to last week", "All metrics")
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

    var body: some View {
        messagesList
            .onChange(of: isComposerFocused) { _, focused in
                if focused { onComposerInteraction?() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                    if queuePaused && !queue.isEmpty {
                        queuePausedBar
                    }
                    composer
                }
                .background(Theme.Palette.bg0.ignoresSafeArea())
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
        .navigationTitle(currentTitle ?? initialTitle ?? "New chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.Palette.bg0, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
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
            if !didLoadInitial {
                await loadHistory()
                // The split view can re-host this view as it collapses or
                // expands, cancelling the first appearance's task while the
                // next appearance's task is already running. Only a load that
                // ran to completion counts, so the surviving task still loads.
                if Task.isCancelled { return }
                didLoadInitial = true
                // recoveryStatus is view-local @State, so it doesn't survive leaving and
                // reopening this thread; re-arm the bar/send-block from the shared store.
                if let threadId, chatInFlight.inFlight[threadId] != nil {
                    await reconcileDroppedTurn(baselineMessageId: recoveryBaselineMessageId)
                }
            }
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
        .onChange(of: drainReady) { _, ready in
            if ready { Task { await sendNextQueued() } }
        }
        .onChange(of: photoPickerItems) { _, items in
            guard !items.isEmpty else { return }
            onComposerInteraction?()
            Task { await prepareSelectedPhotos(items) }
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

    private func recoveryBar(_ status: RecoveryStatus) -> some View {
        HStack(spacing: 8) {
            if status == .checking {
                ProgressView()
                    .controlSize(.mini)
                    .tint(Theme.Palette.accent)
            } else {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.Palette.accent)
            }
            Text(status == .checking ? "Checking for reply…" : "Reply is still running…")
                .font(Theme.FontStyle.sans(11.5))
                .foregroundStyle(Theme.Palette.fg2)
            Spacer()
            if status == .waiting {
                Button("Check now") {
                    Task {
                        await reconcileDroppedTurn(
                            baselineMessageId: recoveryBaselineMessageId
                        )
                    }
                }
                .font(Theme.FontStyle.sans(11.5, weight: .medium))
                .foregroundStyle(Theme.Palette.accent)
                Button("Stop waiting") {
                    showAbandonRecoveryConfirmation = true
                }
                .font(Theme.FontStyle.sans(11.5, weight: .medium))
                .foregroundStyle(Theme.Palette.fg3)
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, 7)
        .background(Theme.Palette.accent.opacity(0.06))
    }

    private var queuePausedBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "pause.circle")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.Palette.accent)
            Text("Queued messages paused")
                .font(Theme.FontStyle.sans(11.5))
                .foregroundStyle(Theme.Palette.fg2)
            Spacer()
            Button("Resume") { Task { await resumeQueue() } }
                .font(Theme.FontStyle.sans(11.5, weight: .medium))
                .foregroundStyle(Theme.Palette.accent)
            Button("Clear") { queue.clear() }
                .font(Theme.FontStyle.sans(11.5, weight: .medium))
                .foregroundStyle(Theme.Palette.fg3)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, 7)
        .background(Theme.Palette.accent.opacity(0.06))
    }

    private func sendErrorBanner(_ text: String, onDismiss: (() -> Void)? = nil) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.Palette.danger)
                .font(.system(size: 14, weight: .semibold))
                .padding(.top, 1)
            Text(text)
                .font(Theme.FontStyle.sans(12.5))
                .foregroundStyle(Theme.Palette.fg0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                if let onDismiss { onDismiss() } else { sendError = nil }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.Palette.fg2)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Dismiss error")
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, 10)
        .background(Theme.Palette.danger.opacity(0.12))
        .overlay(
            Rectangle()
                .fill(Theme.Palette.danger.opacity(0.4))
                .frame(height: 1),
            alignment: .top
        )
    }

    private static let bottomAnchorId = "chat-bottom"
    private static let scrollSpace = "chat-scroll"


    private func loadErrorCard(_ loadError: String) -> some View {
            VStack(alignment: .leading, spacing: 12) {
                Label("Couldn’t load this conversation", systemImage: "exclamationmark.bubble")
                    .font(Theme.FontStyle.sans(15, weight: .semibold))
                    .foregroundStyle(Theme.Palette.fg0)
                Text(loadError)
                    .font(Theme.FontStyle.sans(13))
                    .foregroundStyle(Theme.Palette.fg2)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Task { await loadHistory() }
                } label: {
                    Text("Retry")
                        .font(Theme.FontStyle.sans(14, weight: .semibold))
                        .foregroundStyle(Theme.Palette.bg0)
                        .padding(.horizontal, 20)
                        .frame(minHeight: 40)
                        .background(Theme.Palette.fg0, in: Capsule())
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
            .padding(Theme.Spacing.md)
    }

    @ViewBuilder
    private var messagesList: some View {
        if rows.isEmpty, queue.isEmpty, let loadError {
            loadErrorCard(loadError)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if rows.isEmpty && queue.isEmpty && threadId != nil {
            ChatLoadingPlaceholder()
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.top, Theme.Spacing.lg)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if rows.isEmpty && queue.isEmpty {
            ScrollView {
                emptyAsk
            }
            .scrollDismissesKeyboard(.interactively)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    let dayLabels = Self.dayLabels(for: rows)
                    LazyVStack(spacing: 14) {
                        if rows.isEmpty, let loadError {
                            loadErrorCard(loadError)
                        }
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            VStack(alignment: .leading, spacing: 0) {
                                if let day = dayLabels[index] {
                                    ChatDayDivider(text: day)
                                        .padding(.top, index == 0 ? 0 : 14)
                                        .padding(.bottom, 16)
                                }
                                MessageBubble(
                                    row: row,
                                    activeTools: activeTools,
                                    api: api,
                                    cache: attachmentCache,
                                    onAttachmentTap: { selectedAttachment = $0 }
                                )
                            }
                            .padding(.top, index > 0 && row.startsTurn ? 18 : 0)
                            .id(row.id)
                            .transition(
                                .asymmetric(
                                    insertion: .opacity.combined(with: .offset(y: 14)),
                                    removal: .opacity
                                )
                            )
                        }
                        ForEach(queue.items) { item in
                            QueuedMessageBubble(
                                draft: item.payload,
                                isPaused: queuePaused,
                                onRemove: { queue.remove(item.id) }
                            )
                            .id("q-\(item.id.uuidString)")
                            .padding(.top, 18)
                        }
                        Color.clear
                            .frame(height: 1)
                            .id(Self.bottomAnchorId)
                            .background {
                                GeometryReader { geometry in
                                    Color.clear.onChange(
                                        of: geometry.frame(in: .named(Self.scrollSpace)).minY,
                                        initial: true
                                    ) { _, minY in
                                        scrollState.update(bottomEdge: minY)
                                    }
                                }
                            }
                    }
                    .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: rows.count)
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.top, Theme.Spacing.md)
                    .padding(.bottom, Theme.Spacing.sm)
                    .frame(maxWidth: ChatLayoutRules.readingColumn)
                    .frame(maxWidth: .infinity)
                }
                .scrollContentBackground(.hidden)
                .coordinateSpace(name: Self.scrollSpace)
                .background {
                    GeometryReader { geometry in
                        Color.clear.onChange(of: geometry.size.height, initial: true) { _, height in
                            scrollState.viewportHeight = height
                        }
                    }
                }
                .onAppear {
                    guard scrollState.takeInitialPosition() else { return }
                    proxy.scrollTo(Self.bottomAnchorId, anchor: .bottom)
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
            }
        }
    }

    /// A day caption before the first message of each calendar day. Computed
    /// once per render in a single forward pass — the old per-row lookup
    /// rescanned the whole preceding transcript for every row, which is
    /// quadratic over a long thread.
    static func dayLabels(for rows: [ChatRow]) -> [Int: String] {
        let calendar = Calendar.current
        var result: [Int: String] = [:]
        var previousDate: Date?
        for (index, row) in rows.enumerated() {
            guard case .persisted(let message) = row else { continue }
            if let priorDate = previousDate, calendar.isDate(priorDate, inSameDayAs: message.createdAt) {
                previousDate = message.createdAt
                continue
            }
            result[index] = dayText(message.createdAt)
            previousDate = message.createdAt
        }
        return result
    }

    static func dayText(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        let sameYear = calendar.isDate(date, equalTo: .now, toGranularity: .year)
        return sameYear
            ? date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
            : date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    private var emptyAsk: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Understand your day")
                    .font(Theme.FontStyle.sans(24, weight: .medium))
                    .foregroundStyle(Theme.Palette.fg0)
                    .accessibilityAddTraits(.isHeader)
                Text("Coach reads your recovery, sleep and training before it answers.")
                    .font(Theme.FontStyle.sans(15))
                    .foregroundStyle(Theme.Palette.fg2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if ChatComposerRules.showsStarters(text: input, imageCount: pendingImages.count) {
            VStack(spacing: 0) {
                ForEach(Array(Self.starterPrompts.enumerated()), id: \.offset) { index, starter in
                    Button {
                        input = starter.prompt
                        isComposerFocused = true
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(starter.prompt)
                                    .font(Theme.FontStyle.sans(15))
                                    .foregroundStyle(Theme.Palette.fg0)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(starter.reads)
                                    .font(Theme.FontStyle.sans(11))
                                    .foregroundStyle(Theme.Palette.fg3)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.Palette.fg3)
                        }
                        .padding(.vertical, 12)
                        .padding(.horizontal, Theme.Spacing.sm)
                        .frame(minHeight: 52)
                        .contentShape(Rectangle())
                        .overlay(alignment: .top) {
                            if index > 0 { Rectangle().fill(CoachLedger.rule).frame(height: 1) }
                        }
                    }
                    .buttonStyle(ChatPressStyle())
                    .accessibilityLabel("\(starter.prompt). Reads \(starter.reads).")
                    .accessibilityHint("Fills the message field")
                }
            }
            .coachLedgerOutline()
            }
        }
        .padding(.horizontal, Theme.Spacing.lg)
        .padding(.top, Theme.Spacing.xl)
        .padding(.bottom, Theme.Spacing.md)
        .frame(maxWidth: ChatLayoutRules.readingColumn, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !pendingImages.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(pendingImages) { image in
                                ZStack(alignment: .topTrailing) {
                                    if let thumbnail = image.image {
                                        Image(uiImage: thumbnail)
                                            .resizable()
                                            .aspectRatio(contentMode: .fill)
                                            .frame(width: 54, height: 54)
                                            .clipShape(RoundedRectangle(cornerRadius: 9))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 9)
                                                    .strokeBorder(Theme.Palette.borderDefault)
                                            )
                                    }
                                    Button {
                                        removePendingImage(image.id)
                                    } label: {
                                        ZStack {
                                            Circle()
                                                .fill(Color.black.opacity(0.82))
                                                .frame(width: 18, height: 18)
                                                .overlay(
                                                    Circle()
                                                        .strokeBorder(Color.white.opacity(0.25))
                                                )
                                            Image(systemName: "xmark")
                                                .font(.system(size: 8, weight: .bold))
                                                .foregroundStyle(Color.white)
                                        }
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
                    }
                }
                .padding(.horizontal, 2)
            }

            if isPreparingImages {
                HStack(spacing: 7) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Preparing images…")
                        .font(Theme.FontStyle.sans(11))
                        .foregroundStyle(Theme.Palette.fg2)
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                TextField("Message Coach", text: $input,
                          prompt: Text(rows.isEmpty ? "Ask about recovery, sleep, strain…" : "Ask a follow-up…")
                              .foregroundColor(Theme.Palette.fg2),
                          axis: .vertical)
                    .font(Theme.FontStyle.sans(15))
                    .foregroundStyle(Theme.Palette.fg0)
                    .tint(Theme.Palette.accent)
                    .lineLimit(1...6)
                    .textFieldStyle(.plain)
                    .focused($isComposerFocused)
                    .id(ComposerFieldIdentity(width: Int(composerFieldWidth.rounded()), resets: composerResetCount))
                    .padding(.horizontal, 4)
                    .accessibilityIdentifier("chat-message-input")

                HStack(spacing: 2) {
                    PhotosPicker(
                        selection: $photoPickerItems,
                        maxSelectionCount: max(1, 3 - pendingImages.count),
                        matching: .images
                    ) {
                        Image(systemName: "plus")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.Palette.fg1)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(isPreparingImages || pendingImages.count >= 3)
                    .opacity(pendingImages.count >= 3 ? 0.4 : 1)
                    .accessibilityLabel("Attach photos")
                    .accessibilityValue("\(pendingImages.count) of 3 selected")

                    Spacer(minLength: 4)

                    CoachModelPicker(disabled: isSending)

                    Button {
                        submit()
                    } label: {
                        ZStack {
                            Circle()
                                .fill(canSend ? Theme.Palette.accent : Theme.Palette.bg3)
                            Image(systemName: isBusy ? "text.append" : "arrow.up")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(canSend ? Theme.Palette.bg0 : Theme.Palette.fg3)
                        }
                        .frame(width: 34, height: 34)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(ChatPressStyle())
                    .disabled(!canSend)
                    .accessibilityLabel(isBusy ? "Queue message" : "Send message")
                    .sensoryFeedback(.impact(weight: .light), trigger: isSending) { _, sending in sending }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            // Replacing the field drops focus; give it back if it had it.
            let hadFocus = isComposerFocused
            composerFieldWidth = width
            if hadFocus { Task { @MainActor in isComposerFocused = true } }
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .background(Theme.Palette.composerSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    isComposerFocused ? Theme.Palette.accent : Theme.Palette.borderDefault,
                    lineWidth: 1
                )
        )
        .padding(.horizontal, Theme.Spacing.sm)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .frame(maxWidth: ChatLayoutRules.readingColumn)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat-composer")
    }

    private var canSend: Bool {
        ChatComposerRules.canSubmit(
            text: input,
            imageCount: pendingImages.count,
            isPreparingImages: isPreparingImages
        )
    }

    private var queuePaused: Bool {
        queue.isHalted || needsHistoryRefresh
    }

    /// Resuming after a failed reload re-runs it first; the queue stays paused
    /// (with the history error shown) unless the transcript was applied.
    @MainActor
    private func resumeQueue() async {
        let epoch = queue.epoch
        if needsHistoryRefresh {
            guard await loadHistory() else { return }
        }
        // Cleared or halted again while the reload ran: that is a different
        // queue now, and it needs its own Resume.
        guard queue.epoch == epoch else { return }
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
        !hasUnresolvedTurn && reloadsInFlight == 0 && !needsHistoryRefresh && queue.shouldDrain(
            isSending: isSending,
            isRecovering: recoveryStatus != nil,
            isPreparingImages: isPreparingImages
        )
    }

    /// Sends now when idle; otherwise the message waits in the queue and the
    /// composer is freed for the next one.
    @MainActor
    private func submit() {
        guard canSend else { return }
        let draft = ChatDraft(text: input, images: pendingImages)
        input = ""
        pendingImages = []
        // A vertical TextField can keep showing text it has not finalised
        // (dictation, an inline prediction) after its binding is cleared, so the
        // sent message stays visible in the composer. A fresh field starts empty.
        let hadFocus = isComposerFocused
        composerResetCount &+= 1
        if hadFocus { Task { @MainActor in isComposerFocused = true } }
        if isBusy {
            queue.enqueue(draft)
        } else {
            sendError = nil
            isSending = true
            Task { await send(draft, fromQueue: false) }
        }
    }

    @MainActor
    private func sendNextQueued() async {
        guard drainReady, let next = queue.popNext() else { return }
        await send(next.payload, fromQueue: true)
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
            sendError = (error as? LocalizedError)?.errorDescription
                ?? "That photo could not be prepared."
        }
    }

    private func removePendingImage(_ id: UUID) {
        pendingImages.removeAll { $0.id == id }
        sendError = nil
    }

    private var latestPersistedMessageId: Int? {
        rows.reversed().compactMap { row -> Int? in
            if case .persisted(let message) = row { return message.id }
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
            let detail = try await ChatService(api: api).threadDetail(id: threadId)
            rows = detail.messages.map { .persisted($0) }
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

    @MainActor
    private func send(_ draft: ChatDraft, fromQueue: Bool) async {
        let trimmed = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A previous done event can be complete locally while its history
        // reconciliation failed. Establish fresh server IDs before another
        // turn so dropped-stream recovery cannot mistake that older reply for
        // the new turn's response.
        isSending = true
        if rows.contains(where: { if case .completed = $0 { return true }; return false }) {
            await loadHistory()
            guard !rows.contains(where: { if case .completed = $0 { return true }; return false }) else {
                sendError = "Your last reply is shown, but history couldn’t refresh. Try sending again when connected; your draft is kept."
                isSending = false
                placeFailedDraft(draft, fromQueue: fromQueue)
                return
            }
        }

        sendError = nil
        endRecovery()
        let sentDraft = draft
        let baselineMessageId = latestPersistedMessageId
        let optimisticId = UUID()
        rows.append(
            .optimistic(
                id: optimisticId,
                content: trimmed,
                attachments: sentDraft.images
            )
        )
        rows.append(.typing)
        // An explicit follow-up reveals the submitted turn, even if the user
        // was reading older messages. Background updates keep their place.
        jumpRequest += 1
        streamingAssistant = nil
        activeTools = []
        defer {
            streamFlushTask?.cancel()
            streamFlushTask = nil
            streamBuffer.pending = ""
            isSending = false
            activeTools = []
            streamingAssistant = nil
        }

        // Strong local handle to the app-scoped store (a class held by the
        // environment). The thread stays marked in-flight until a `done`/`error`
        // resolves it, so a backgrounded turn is recoverable on foreground.
        let inFlight = chatInFlight
        var markedThreadId: Int?
        var sawDone = false
        var sawError = false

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
                images: sentDraft.images
            )
            for try await event in stream {
                switch event {
                case .threadId(let id):
                    if threadId == nil, let conversation {
                        NotificationCenter.default.post(
                            name: .chatThreadCreated,
                            object: ChatThreadCreated(conversation: conversation, threadId: id)
                        )
                    }
                    threadId = id
                    NotificationCenter.default.post(name: .chatThreadListChanged, object: id)
                    markInFlight(id)

                case .textDelta(let delta):
                    appendStreamingDelta(delta)

                case .toolUseStart(let id, let name):
                    activeTools.append(LiveToolActivity(id: id ?? UUID().uuidString, name: name, stage: nil))

                case .toolProgress(let id, let tool, let stage, let message):
                    if let idx = activeTools.lastIndex(where: { activity in id.map { activity.id == $0 } ?? (activity.name == tool && !activity.isComplete) }) {
                        activeTools[idx].stage = stage
                        activeTools[idx].message = message
                    }

                case .toolUseEnd(let id, let name, let status, _, _, let error):
                    if let idx = activeTools.lastIndex(where: { activity in
                        id.map { activity.id == $0 } ?? (activity.name == name && !activity.isComplete)
                    }) {
                        activeTools[idx].isComplete = true
                        activeTools[idx].stage = status == "error" ? "Failed" : "Complete"
                        activeTools[idx].error = error
                    }

                case .done(let reply, let workLog, let blocks):
                    sawDone = true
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
                        rows[idx] = .sent(id: optimisticId, content: trimmed, attachments: sentDraft.images)
                    }
                    clearInFlight()
                    photoPickerItems = []

                case .error(_, let message, _):
                    sawError = true
                    activeTools = []
                    sendError = message
                    rollbackOptimistic(optimisticId: optimisticId, restore: sentDraft, fromQueue: fromQueue)
                    clearInFlight()
                }
            }
            if sawDone {
                // The completed turn already contains its full answer and blocks.
                // History refresh only reconciles server IDs and title metadata.
                await loadHistory()
            } else if !sawError {
                flushStreamingText()
                // Stream ended without `done` or an SSE `error`: a transport drop.
                activeTools = []
                rows.removeAll { if case .typing = $0 { return true }; return false }
                if let recoveryThreadId = threadId {
                    // Existing threads remain recoverable even if the
                    // x-thread-id response header never arrived.
                    markInFlight(recoveryThreadId)
                    if scenePhase == .active {
                        await reconcileDroppedTurn(baselineMessageId: baselineMessageId)
                    }
                } else {
                    handleUnconfirmedThreadDrop(
                        optimisticId: optimisticId,
                        draft: sentDraft,
                        fromQueue: fromQueue
                    )
                }
            }
        } catch APIError.unauthorized {
            rollbackOptimistic(optimisticId: optimisticId, restore: sentDraft, fromQueue: fromQueue)
            clearInFlight()
        } catch APIError.serverError(let code) {
            sendError = ChatView.friendlySendError(forStatus: code)
            rollbackOptimistic(optimisticId: optimisticId, restore: sentDraft, fromQueue: fromQueue)
            clearInFlight()
        } catch is CancellationError {
            // View popped / task cancelled: silent drop. Keep the turn in-flight.
            rows.removeAll { if case .typing = $0 { return true }; return false }
        } catch {
            if Self.isTransportDrop(error) {
                flushStreamingText()
                activeTools = []
                rows.removeAll { if case .typing = $0 { return true }; return false }
                // Preserve the existing silent app-scoped recovery when the app
                // backgrounds. If the ChatView remains active, self-heal here.
                if let recoveryThreadId = threadId {
                    markInFlight(recoveryThreadId)
                    if scenePhase == .active {
                        await reconcileDroppedTurn(baselineMessageId: baselineMessageId)
                    }
                } else {
                    handleUnconfirmedThreadDrop(
                        optimisticId: optimisticId,
                        draft: sentDraft,
                        fromQueue: fromQueue
                    )
                }
            } else if !sawDone && !sawError {
                // Open succeeded but no event resolved the turn and the error is
                // not a recognized transport drop: surface a generic banner.
                sendError = "Could not send. Please try again."
                rollbackOptimistic(optimisticId: optimisticId, restore: sentDraft, fromQueue: fromQueue)
                clearInFlight()
            }
        }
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
                    rows = detail.messages.map { .persisted($0) }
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
    private func handleUnconfirmedThreadDrop(optimisticId: UUID, draft: ChatDraft, fromQueue: Bool) {
        rollbackOptimistic(optimisticId: optimisticId, restore: draft, fromQueue: fromQueue)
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
        if var assistant = streamingAssistant {
            assistant.text += delta
            streamingAssistant = assistant
            if let idx = rows.firstIndex(where: { row in
                if case .streaming(let id, _) = row { return id == assistant.id }
                return false
            }) {
                rows[idx] = .streaming(id: assistant.id, content: assistant.text)
            }
        } else {
            let assistant = StreamingAssistant(id: UUID(), text: delta)
            streamingAssistant = assistant
            rows.append(.streaming(id: assistant.id, content: assistant.text))
        }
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

    private static func friendlySendError(forStatus code: Int) -> String {
        switch code {
        case 400:
            return "The message or image fields were invalid. Check the draft and try again."
        case 413:
            return "The selected images exceed Coach’s upload limits."
        case 415:
            return "One of the selected images uses an unsupported format."
        case 422:
            return "One of the selected images could not be read."
        case 402:
            return "Anthropic credits exhausted. Top up your Anthropic account, or add a personal key in Settings."
        case 429:
            return "Rate limited by Anthropic. Try again in a moment."
        case 503:
            return "Coach or secure attachment storage is temporarily unavailable. Try again shortly."
        case 502:
            return "Anthropic returned an error. Try again."
        case 500:
            return "Coach call failed. Please try again."
        default:
            return "Server error (\(code)). Try again."
        }
    }

    private func rollbackOptimistic(optimisticId: UUID, restore draft: ChatDraft, fromQueue: Bool) {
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
        placeFailedDraft(draft, fromQueue: fromQueue)
    }

    /// A failed message is never dropped. It goes back to an empty composer when
    /// nothing else is waiting; otherwise it returns to the front of the queue,
    /// and the queue pauses so nothing sends after the error.
    private func placeFailedDraft(_ draft: ChatDraft, fromQueue: Bool) {
        let composerIsEmpty = input.isEmpty && pendingImages.isEmpty
        switch queue.failurePlacement(fromQueue: fromQueue, composerIsEmpty: composerIsEmpty) {
        case .composer:
            input = draft.text
            pendingImages = draft.images
        case .queueFront:
            queue.requeueFront(.init(id: UUID(), payload: draft))
        }
        queue.halt()
    }
}

private struct ComposerFieldIdentity: Hashable {
    let width: Int
    let resets: Int
}

private struct MessageBubble: View {
    let row: ChatView.ChatRow
    let activeTools: [LiveToolActivity]
    let api: APIClient
    let cache: ChatAttachmentCache
    let onAttachmentTap: (ChatAttachment) -> Void
    @State private var copied = false

    var body: some View {
        switch row {
        case .persisted(let message), .completed(_, let message):
            if message.role == .assistant && message.status == .error {
                failedTurnNotice(message.content)
            } else {
            bubble(
                role: message.role,
                content: message.content,
                attachments: message.attachments,
                pendingAttachments: [],
                workLog: message.workLog,
                presentationBlocks: message.presentationBlocks,
                dimmed: false,
                createdAt: message.createdAt
            )
            }
        case .optimistic(_, let content, let attachments):
            bubble(
                role: .user,
                content: content,
                attachments: [],
                pendingAttachments: attachments,
                workLog: nil,
                presentationBlocks: [],
                dimmed: true
            )
        case .sent(_, let content, let attachments):
            bubble(
                role: .user, content: content, attachments: [],
                pendingAttachments: attachments, workLog: nil,
                presentationBlocks: [], dimmed: false
            )
        case .streaming(_, let content):
            bubble(
                role: .assistant,
                content: content,
                attachments: [],
                pendingAttachments: [],
                workLog: nil,
                presentationBlocks: [],
                dimmed: false
            )
        case .typing:
            LiveCoachWorkView(tools: activeTools)
        }
    }

    /// A stored failed-turn notice: the server's explanation, not a Coach answer.
    private func failedTurnNotice(_ content: String) -> some View {
        Label {
            Text(content)
                .font(Theme.FontStyle.sans(14))
                .foregroundStyle(Theme.Palette.fg2)
        } icon: {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(Theme.Palette.fg3)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func bubble(
        role: ChatMessage.Role,
        content: String,
        attachments: [ChatAttachment],
        pendingAttachments: [PendingChatImage],
        workLog: CoachWorkLog?,
        presentationBlocks: [CoachPresentationBlock],
        dimmed: Bool,
        createdAt: Date? = nil
    ) -> some View {
        Group {
            if role == .user {
                userMessage(
                    content: content,
                    attachments: attachments,
                    pendingAttachments: pendingAttachments,
                    dimmed: dimmed
                )
            } else {
                bubbleContent(
                    role: role,
                    content: content,
                    attachments: attachments,
                    pendingAttachments: pendingAttachments,
                    workLog: workLog,
                    presentationBlocks: presentationBlocks,
                    createdAt: createdAt
                )
                    .foregroundStyle(Theme.Palette.fg1)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func userMessage(
        content: String,
        attachments: [ChatAttachment],
        pendingAttachments: [PendingChatImage],
        dimmed: Bool
    ) -> some View {
        VStack(alignment: .trailing, spacing: 7) {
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
                            .background(Color.black.opacity(0.2))
                            .clipShape(RoundedRectangle(cornerRadius: 11))
                            .overlay(
                                RoundedRectangle(cornerRadius: 11)
                                    .strokeBorder(Theme.Palette.borderDefault)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Open attached image")
                    }
                    ForEach(pendingAttachments) { attachment in
                        if let image = attachment.image {
                            Image(uiImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 76, height: 76)
                                .clipShape(RoundedRectangle(cornerRadius: 11))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11)
                                        .strokeBorder(Theme.Palette.borderDefault)
                                )
                                .accessibilityLabel("Pending attached image")
                        }
                    }
                }
                .opacity(dimmed ? 0.72 : 1)
            }
            if !content.isEmpty {
                Text(content)
                    .font(Theme.FontStyle.sans(15))
                    .foregroundStyle(Theme.Palette.fg0.opacity(dimmed ? 0.7 : 1))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Theme.Palette.bg3.opacity(dimmed ? 0.6 : 1))
                    .overlay(bubbleBorder(role: .user))
                    .clipShape(bubbleShape(role: .user))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, 48)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    @ViewBuilder
    private func bubbleContent(
        role: ChatMessage.Role,
        content: String,
        attachments: [ChatAttachment],
        pendingAttachments: [PendingChatImage],
        workLog: CoachWorkLog?,
        presentationBlocks: [CoachPresentationBlock],
        createdAt: Date? = nil
    ) -> some View {
        if role == .assistant {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Coach")
                        .font(Theme.FontStyle.sans(13, weight: .medium))
                        .foregroundStyle(Theme.Palette.fg2)
                    if let createdAt {
                        Text(createdAt.formatted(.dateTime.hour().minute()))
                            .font(Theme.FontStyle.sans(11))
                            .foregroundStyle(Theme.Palette.fg3)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                MarkdownView(content: content, style: .chat)
                if !presentationBlocks.isEmpty {
                    CoachPresentationBlocksView(blocks: presentationBlocks)
                        .padding(.top, 2)
                }
                if case .streaming = row {
                    // Partial answers are not yet saved or ready to share.
                } else {
                    let summary = ([content] + presentationBlocks.map(\.fallbackText))
                        .filter { !$0.isEmpty }.joined(separator: "\n\n")
                    HStack(spacing: 20) {
                        Button {
                            UIPasteboard.general.string = summary
                            copied = true
                        } label: {
                            Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityIdentifier("coach-copy-answer")
                        ShareLink(item: summary) {
                            Label("Share", systemImage: "square.and.arrow.up")
                                .frame(minWidth: 44, minHeight: 44)
                        }
                    }
                    .font(Theme.FontStyle.sans(12, weight: .medium))
                    .foregroundStyle(Theme.Palette.fg2)
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
                    if let workLog {
                        CoachWorkLogView(workLog: workLog)
                    }
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if !attachments.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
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
                                    .frame(width: 92, height: 92)
                                    .background(Color.black.opacity(0.2))
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Open attached image")
                            }
                        }
                    }
                }
                if !pendingAttachments.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(pendingAttachments) { attachment in
                                if let image = attachment.image {
                                    Image(uiImage: image)
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                        .frame(width: 92, height: 92)
                                        .clipShape(RoundedRectangle(cornerRadius: 9))
                                        .accessibilityLabel("Pending attached image")
                                }
                            }
                        }
                    }
                }
                if !content.isEmpty {
                    Text(content)
                        .font(Theme.FontStyle.sans(13))
                }
            }
        }
    }

    private func bubbleBackground(role: ChatMessage.Role, dimmed: Bool) -> some View {
        Group {
            if role == .user {
                Theme.Palette.bg3.opacity(dimmed ? 0.6 : 1)
            } else {
                Color.clear
            }
        }
    }

    private func bubbleBorder(role: ChatMessage.Role) -> some View {
        bubbleShape(role: role)
            .strokeBorder(role == .user ? Theme.Palette.borderDefault : .clear, lineWidth: 1)
    }

    private func bubbleShape(role: ChatMessage.Role) -> UnevenRoundedRectangle {
        if role == .user {
            UnevenRoundedRectangle(cornerRadii: .init(topLeading: 6, bottomLeading: 6, bottomTrailing: 6, topTrailing: 6), style: .continuous)
        } else {
            UnevenRoundedRectangle(cornerRadii: .init(topLeading: 14, bottomLeading: 4, bottomTrailing: 14, topTrailing: 14))
        }
    }
}

struct ChatPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

private struct ChatDayDivider: View {
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            line
            Text(text)
                .font(Theme.FontStyle.mono(11))
                .foregroundStyle(Theme.Palette.fg3)
                .fixedSize()
            line
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isHeader)
    }

    private var line: some View {
        Rectangle()
            .fill(Theme.Palette.borderSubtle)
            .frame(height: 1)
    }
}

/// Shaped stand-in for a thread while its history loads.
private struct ChatLoadingPlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Spacer(minLength: 80)
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.white.opacity(0.07))
                    .frame(width: 200, height: 40)
            }
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.white.opacity(0.05))
                .frame(width: 120, height: 12)
            VStack(alignment: .leading, spacing: 10) {
                ForEach([1.0, 0.94, 0.98, 0.6], id: \.self) { fraction in
                    GeometryReader { proxy in
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.white.opacity(0.06))
                            .frame(width: proxy.size.width * fraction)
                    }
                    .frame(height: 13)
                }
            }
        }
        .phaseAnimator([0.55, 1.0]) { content, phase in
            content.opacity(phase)
        } animation: { _ in .easeInOut(duration: 0.9) }
        .accessibilityLabel("Loading conversation")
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
    .preferredColorScheme(.dark)
}

#Preview("Loading + day divider") {
    VStack(spacing: 24) {
        ChatDayDivider(text: "Saturday, Sep 26")
        ChatLoadingPlaceholder()
    }
    .padding()
    .frame(maxHeight: .infinity, alignment: .top)
    .background(Color.black)
    .preferredColorScheme(.dark)
}

/// Holds scroll position outside ChatView's own state. Only JumpToLatestButton
/// reads it, so crossing the bottom never re-renders the message list. Keeping
/// it as ChatView @State caused a re-layout loop that pinned the main thread.
@Observable
final class ChatScrollState {
    private(set) var isAtBottom = true
    @ObservationIgnored private var positionedHistory = false
    @ObservationIgnored private var lastBottomEdge: CGFloat?
    @ObservationIgnored var viewportHeight: CGFloat = 0 {
        didSet { refreshPosition() }
    }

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
        if atBottom != isAtBottom { isAtBottom = atBottom }
    }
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
                    .font(Theme.FontStyle.sans(13, weight: .medium))
            }
            .foregroundStyle(Theme.Palette.fg0)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(Theme.Palette.bg3, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.Palette.borderDefault))
            .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Latest reply")
        .accessibilityHint("Scrolls to the newest message")
    }
}
