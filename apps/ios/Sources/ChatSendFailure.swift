import SwiftUI

/// The JSON body of a refused chat request, or the data of an SSE `error`
/// event. Every field is optional: older servers send fewer of them, and an
/// image error carries `code` instead of `reason`.
struct ChatErrorPayload: Decodable, Equatable {
    var error: String?
    var message: String?
    var kind: String?
    var reason: String?
    var origin: String?
    var provider: String?
    var code: String?

    static func decode(_ data: Data) -> ChatErrorPayload? {
        try? JSONDecoder().decode(ChatErrorPayload.self, from: data)
    }
}

/// The server refused a chat request before streaming anything: nothing was
/// stored, so the message was not sent. Carries the body so the banner can
/// say why.
struct ChatRequestRejected: Error, Equatable {
    let status: Int
    let payload: ChatErrorPayload?
}

/// What the banner under the transcript says after a send fails, and what it
/// offers to do about it.
struct ChatSendFailure: Equatable {
    enum Action: Equatable {
        /// Send the kept message again. Only for failures that can pass.
        case retry
        /// Open Provider keys, where a missing or rejected key is fixed.
        case providerKeys
        case viewUsage(URL)
        case refreshModel
        case reconnectChatGPT
    }

    let message: String
    var actions: [Action] = []
}

/// Turns what the server or the network said into words that name what went
/// wrong and which provider it was. Pure, so every phrasing is testable.
///
/// The model picker (the maker's mark inside the message box) sits right
/// under the banner, which is why "pick another model below" is a real
/// instruction rather than a trip to Settings.
enum ChatSendErrors {
    static let kept = "Your message is kept."

    /// "Cursor" or "Anthropic": the provider the server named, else the one
    /// selected in this app, else nil.
    static func providerName(_ raw: String?, selected: CoachModelProvider?) -> String? {
        switch raw?.lowercased() {
        case "cursor": return CoachModelProvider.cursor.rawValue
        case "anthropic": return CoachModelProvider.anthropic.rawValue
        case "chatgpt": return CoachModelProvider.chatGPT.rawValue
        default: return selected?.rawValue
        }
    }

    /// A request refused before streaming (HTTP status and JSON body).
    static func rejected(status: Int, payload: ChatErrorPayload?,
                         selected: CoachModelProvider? = nil) -> ChatSendFailure {
        let provider = providerName(payload?.provider, selected: selected)
        if let failure = forReason(payload?.reason, status: status, origin: payload?.origin,
                                   provider: provider, kind: payload?.kind, message: payload?.message ?? payload?.error) {
            return failure
        }
        switch status {
        case 400:
            return ChatSendFailure(message: "The message or image fields were invalid. Check the draft and try again.")
        case 413:
            return ChatSendFailure(message: "The selected images exceed Coach’s upload limits.")
        case 415:
            return ChatSendFailure(message: "One of the selected images uses an unsupported format.")
        case 422:
            return ChatSendFailure(message: "One of the selected images could not be read.")
        case 402:
            return quota(provider: provider, origin: payload?.origin)
        case 429:
            return busy(provider: provider)
        case 404:
            return ChatSendFailure(message: "This conversation wasn’t found on the server, so your message wasn’t sent. Start a new chat. \(kept)")
        case 502:
            return ChatSendFailure(message: "\(provider ?? "The model provider") returned an error, so your message wasn’t answered. Try again. \(kept)",
                                   actions: [.retry])
        case 503 where payload?.code == "attachment_storage_unavailable":
            return ChatSendFailure(message: "Photos can’t be stored securely right now, so your message wasn’t sent. Try again shortly, or send it without photos. \(kept)",
                                   actions: [.retry])
        case 503:
            return ChatSendFailure(message: "Coach is temporarily unavailable, so your message wasn’t sent. Try again shortly. \(kept)",
                                   actions: [.retry])
        case 504:
            return timeout(provider: provider)
        case 500:
            return ChatSendFailure(message: "Coach hit a server error, so your message wasn’t answered. Try again. \(kept)",
                                   actions: [.retry])
        default:
            return ChatSendFailure(message: "Server error (\(status)). Try again. \(kept)", actions: [.retry])
        }
    }

    /// An SSE `error` event: the turn started, then failed. The server's
    /// own sentence is kept when no reason gives a better one. `status` is the
    /// HTTP status the same failure gets outside a stream (503 for a model
    /// catalog outage, 422 for a model that is really unavailable).
    static func streamed(kind: String, message: String, reason: String?, origin: String?,
                         provider rawProvider: String?, status: Int? = nil,
                         selected: CoachModelProvider? = nil) -> ChatSendFailure {
        let provider = providerName(rawProvider, selected: selected)
        if let failure = forReason(reason, status: status, origin: origin, provider: provider, kind: kind, message: message) {
            return failure
        }
        let text = message.isEmpty ? "Coach couldn’t answer." : message
        switch kind {
        case "quota_exceeded": return quota(provider: provider, origin: origin)
        case "rate_limited", "overloaded": return busy(provider: provider)
        case "bad_api_key": return rejectedKey(provider: provider, origin: origin)
        default: return ChatSendFailure(message: "\(text) \(kept)", actions: [.retry])
        }
    }

    /// The request never got an answer from the server: it is down, or the
    /// phone is offline. Nothing was stored.
    static func notSent(_ error: Error) -> ChatSendFailure {
        if isUnreachable(error) {
            return ChatSendFailure(
                message: "Message not sent. Coach can’t reach the server; check your connection. \(kept)",
                actions: [.retry])
        }
        return ChatSendFailure(
            message: "Message not sent. Something went wrong before Coach could answer. \(kept)",
            actions: [.retry])
    }

    /// What the banner's Retry does now, or nil when it must wait (a reply
    /// or a recovery is running). A failed queued message waits at the front
    /// of the paused queue, so resuming the queue comes first; a waiting
    /// queue alone never blocks Retry.
    enum RetryTarget: Equatable {
        case resumeQueue
        case submitComposer
    }

    static func retryTarget(isSending: Bool, isRecovering: Bool, hasUnresolvedTurn: Bool,
                            queueIsEmpty: Bool, composerCanSubmit: Bool) -> RetryTarget? {
        guard !isSending, !isRecovering, !hasUnresolvedTurn else { return nil }
        if !queueIsEmpty { return .resumeQueue }
        return composerCanSubmit ? .submitComposer : nil
    }

    static func isUnreachable(_ error: Error) -> Bool {
        let urlError: URLError?
        if case APIError.network(let underlying) = error {
            urlError = underlying as? URLError
        } else {
            urlError = error as? URLError
        }
        guard let code = urlError?.code else { return false }
        switch code {
        case .cannotConnectToHost, .cannotFindHost, .notConnectedToInternet, .dnsLookupFailed,
             .networkConnectionLost, .timedOut, .internationalRoamingOff, .dataNotAllowed,
             .secureConnectionFailed:
            return true
        default:
            return false
        }
    }

    // MARK: By reason

    private static func forReason(_ reason: String?, status: Int?, origin: String?,
                                  provider: String?, kind: String?, message: String?) -> ChatSendFailure? {
        switch reason {
        case "provider_reauthorization_required":
            return ChatSendFailure(message: "Reconnect ChatGPT in Settings to use your plan in Coach.",
                                   actions: [.reconnectChatGPT])
        case "chatgpt_usage_limit":
            return ChatSendFailure(message: message ?? "You’ve reached your ChatGPT plan usage limit.",
                                   actions: [.viewUsage(URL(string: "https://chatgpt.com/settings/usage")!)])
        case "model_changed":
            return ChatSendFailure(message: message ?? ChatSendGate.modelChangedWhileSending,
                                   actions: [.refreshModel])
        case "missing_key":
            guard let provider else {
                return ChatSendFailure(
                    message: "No API key is set up for this model, so your message wasn’t sent. Add one in Provider keys, or pick another model below. \(kept)",
                    actions: [.providerKeys])
            }
            return ChatSendFailure(
                message: "\(provider) isn’t connected, so your message wasn’t sent. Add a \(provider) key in Provider keys, or pick another model below. \(kept)",
                actions: [.providerKeys])
        case "invalid_key":
            return rejectedKey(provider: provider, origin: origin)
        case "quota":
            return quota(provider: provider, origin: origin)
        case "model_unavailable":
            if status == 503 {
                let models = provider.map { "\($0) models" } ?? "models"
                return ChatSendFailure(
                    message: "Coach couldn’t check which \(models) are available. Try again shortly. \(kept)",
                    actions: [.retry])
            }
            return ChatSendFailure(message: "That model isn’t available right now. Pick another model below. \(kept)")
        case "overloaded":
            return busy(provider: provider)
        case "timeout":
            return timeout(provider: provider)
        case "network":
            return ChatSendFailure(
                message: "The server couldn’t reach \(provider ?? "the model provider"). Try again in a moment. \(kept)",
                actions: [.retry])
        case "out_of_memory":
            return ChatSendFailure(
                message: "The server is low on memory, so the Cursor model didn’t start. Pick a Claude model below, or try again in a few minutes. \(kept)",
                actions: [.retry])
        default:
            return nil
        }
    }

    private static func rejectedKey(provider: String?, origin: String?) -> ChatSendFailure {
        let name = provider ?? "provider"
        let message = origin == "env"
            ? "The shared \(name) key was rejected. Add your own in Provider keys, or pick another model below. \(kept)"
            : "Your \(name) key was rejected. Update it in Provider keys, or pick another model below. \(kept)"
        return ChatSendFailure(message: message, actions: [.providerKeys])
    }

    private static func quota(provider: String?, origin: String?) -> ChatSendFailure {
        switch provider {
        case CoachModelProvider.cursor.rawValue:
            if origin == "env" {
                return ChatSendFailure(
                    message: "The shared Cursor plan is out of usage. Add your own Cursor key in Provider keys, or pick another model below. \(kept)",
                    actions: [.providerKeys])
            }
            return ChatSendFailure(
                message: "Your Cursor plan is out of usage. Pick another model below, or wait for the plan to reset. \(kept)",
                actions: [.providerKeys])
        case CoachModelProvider.anthropic.rawValue:
            return ChatSendFailure(
                message: "Anthropic credits are used up. Top up the Anthropic account, add your own key in Provider keys, or pick another model below. \(kept)",
                actions: [.providerKeys])
        default:
            return ChatSendFailure(
                message: "This model’s plan is out of usage. Pick another model below, or add your own key in Provider keys. \(kept)",
                actions: [.providerKeys])
        }
    }

    private static func busy(provider: String?) -> ChatSendFailure {
        ChatSendFailure(message: "\(provider ?? "The model provider") is busy right now. Wait a moment and try again. \(kept)",
                        actions: [.retry])
    }

    private static func timeout(provider: String?) -> ChatSendFailure {
        ChatSendFailure(message: "\(provider ?? "The model") took too long to answer. Try again. \(kept)",
                        actions: [.retry])
    }
}

/// The part of a failed turn's Retry that runs after its photos load, which
/// can take seconds. Whatever happened to the queue meanwhile wins: a Stop
/// (which pauses the queue) or a failed send (which halts it) that still
/// stands leaves the question waiting in a paused queue for Resume, instead
/// of sending by itself. A Resume pressed after that Stop or failure
/// supersedes it, so the question then joins the running queue and the queue
/// is not paused again. Otherwise it sends now, or queues behind a reply that
/// started meanwhile.
enum FailedTurnRetryRun {
    enum Outcome: Equatable {
        case sent
        case queued
        /// Queued and paused: the queue was stopped or failed while loading.
        case queuedPaused
        case photosFailed
    }

    @MainActor
    static func run(
        question: ChatMessage,
        loadImages: () async throws -> [PendingChatImage],
        /// True when a Stop or failed send since the Retry began still stands.
        interrupted: () -> Bool,
        canSendNow: () -> Bool,
        send: (ChatDraft) -> Void,
        enqueue: (ChatDraft, _ paused: Bool) -> Void
    ) async -> Outcome {
        let images: [PendingChatImage]
        do {
            images = try await loadImages()
        } catch {
            return .photosFailed
        }
        let draft = ChatDraft(text: question.content, images: images)
        if interrupted() {
            enqueue(draft, true)
            return .queuedPaused
        }
        guard canSendNow() else {
            enqueue(draft, false)
            return .queued
        }
        send(draft)
        return .sent
    }
}

/// A stored failed turn ("This reply didn't finish…") and the Retry that
/// sends its question again. Pure, so the payload and the button's state are
/// testable without a view.
enum ChatFailedTurnRetry {
    /// What the failed turn's Retry shows.
    enum State: Equatable {
        /// Retry is offered; disabled while another reply runs.
        case available(enabled: Bool)
        /// Its question is being sent again now.
        case retrying
        /// Sent again in this session; the new turn is below.
        case retried
    }

    /// Whether a failed turn's question really went out again. Only a send
    /// the flow completed with no error counts. Not one stopped before it ran
    /// or refused as Stop was pressed (`refusedAfterStop`), not one whose
    /// model changed under both tries (the flow's single resend already
    /// happened), and not one that ended in an error. Each of those put the
    /// question back, so the turn keeps its Retry for the person to press.
    static func sentAgain(_ result: ChatSendFlow.Result?, sendError: String?) -> Bool {
        result == .sent && sendError == nil
    }

    /// The question a failed answer belongs to: the nearest user message
    /// before it. Nil when there is none (nothing to resend).
    static func question(forFailed failedId: Int, in rows: [ChatView.ChatRow]) -> ChatMessage? {
        guard let index = rows.firstIndex(where: { row in
            if case .persisted(let message) = row { return message.id == failedId && message.status == .error }
            return false
        }) else { return nil }
        for row in rows[..<index].reversed() {
            if case .persisted(let message) = row, message.role == .user {
                let hasContent = !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                return hasContent || !message.attachments.isEmpty ? message : nil
            }
        }
        return nil
    }

    /// The failed turn that keeps its reason and its Retry: the last reply
    /// in the transcript, when it failed. Once a later question has been
    /// answered the failure is history, and Retry would re-ask an old
    /// question at the end of the thread. Earlier failures shrink to one
    /// line, so a run of them is not a stack of identical notices.
    static func latestFailed(in rows: [ChatView.ChatRow]) -> Int? {
        for row in rows.reversed() {
            switch row {
            case .persisted(let message), .completed(_, let message):
                guard message.role == .assistant else { continue }
                return message.status == .error ? message.id : nil
            case .optimistic, .sent, .streaming, .typing:
                continue
            }
        }
        return nil
    }

    static func state(for failedId: Int, retried: Set<Int>, retrying: Int?, busy: Bool) -> State {
        if retrying == failedId { return .retrying }
        if retried.contains(failedId) { return .retried }
        return .available(enabled: !busy && retrying == nil)
    }

    /// The server's reason without what the notice already says: its opening
    /// "This reply didn't finish." (the heading) and its closing "Send your
    /// message again to retry." (the Retry button). Anything else is kept.
    static func displayText(_ content: String) -> String {
        var text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let instruction = "Send your message again to retry."
        if text.hasSuffix(instruction) {
            let rest = text.dropLast(instruction.count).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { text = rest }
        }
        for opening in ["This reply didn't finish.", "This reply didn’t finish."] where text.hasPrefix(opening) {
            let rest = text.dropFirst(opening.count).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { text = rest }
        }
        return text
    }

    /// An earlier failure's reason in one short clause: the first sentence of
    /// `displayText`, so "You've reached a ChatGPT plan usage limit." survives
    /// and the instructions after it (meant for the latest failure) do not.
    /// Nil when nothing is left to say.
    static func briefReason(_ content: String) -> String? {
        let text = displayText(content)
        guard !text.isEmpty, !text.hasPrefix("This reply didn") else { return nil }
        guard let end = text.range(of: ". ") else { return text }
        return String(text[..<end.lowerBound]) + "."
    }
}

/// What a stored failed turn's Retry needs from the conversation, handed down
/// through the environment so the transcript's layout code is untouched.
struct FailedTurnRetryContext {
    var retried: Set<Int> = []
    var retrying: Int?
    var busy = false
    /// The one failed turn drawn in full, with Retry; see `latestFailed`.
    var latest: Int?
    var perform: (Int) -> Void = { _ in }

    /// A failure that is history: a later one carries the Retry, or the
    /// conversation went on to an answer. One being sent again, or already
    /// sent again from here, keeps saying so.
    func isQuiet(_ failedId: Int) -> Bool {
        guard latest != failedId else { return false }
        return retrying != failedId && !retried.contains(failedId)
    }
}

private struct FailedTurnRetryKey: EnvironmentKey {
    static let defaultValue: FailedTurnRetryContext? = nil
}

extension EnvironmentValues {
    var failedTurnRetry: FailedTurnRetryContext? {
        get { self[FailedTurnRetryKey.self] }
        set { self[FailedTurnRetryKey.self] = newValue }
    }
}

/// A stored failed turn. The latest one is a clear "didn't finish" line in
/// ink, the server's reason in `ink2`, and Retry, which sends the question
/// again. Earlier ones are one `ink2` line. Not a Coach answer, so it never
/// looks like gray narration.
struct FailedTurnNotice: View {
    let message: ChatMessage
    @Environment(\.failedTurnRetry) private var retry

    private var state: ChatFailedTurnRetry.State? {
        guard let retry else { return nil }
        return ChatFailedTurnRetry.state(for: message.id, retried: retry.retried,
                                         retrying: retry.retrying, busy: retry.busy)
    }

    private var reason: String {
        state == nil ? message.content : ChatFailedTurnRetry.displayText(message.content)
    }

    var body: some View {
        if retry?.isQuiet(message.id) == true {
            quietLine
        } else {
            notice
        }
    }

    /// An earlier failure: what happened, and nothing to act on.
    private var quietLine: some View {
        Label {
            Group {
                if let brief = ChatFailedTurnRetry.briefReason(message.content) {
                    Text("Reply didn’t finish: \(brief)")
                } else {
                    Text("Reply didn’t finish")
                }
            }
            .typeRole(.rowNote)
            .lineLimit(2)
        } icon: {
            Image(systemName: "exclamationmark.circle")
                .accessibilityHidden(true)
        }
        .labelStyle(.titleAndIcon)
        .foregroundStyle(Theme.Palette.ink2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reply didn’t finish. \(reason)")
        .accessibilityIdentifier("coach-failed-turn-earlier")
    }

    private var notice: some View {
        VStack(alignment: .leading, spacing: 2) {
            VStack(alignment: .leading, spacing: 2) {
                Label {
                    Text("Reply didn’t finish")
                        .typeRole(.rowLabel)
                        .foregroundStyle(Theme.Palette.ink)
                } icon: {
                    Image(systemName: "exclamationmark.circle")
                        .foregroundStyle(Theme.Palette.ink)
                        .accessibilityHidden(true)
                }
                .labelStyle(.titleAndIcon)
                Text(reason)
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("coach-failed-turn")
            switch state {
            case .available(let enabled):
                InkTextButton("Retry") { retry?.perform(message.id) }
                    .disabled(!enabled)
                    .accessibilityLabel("Retry this question")
                    .accessibilityHint(enabled ? "Sends the question again" : "Available when the current reply finishes")
                    .accessibilityIdentifier("coach-failed-turn-retry")
            case .retrying:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Sending again…").typeRole(.rowNote).foregroundStyle(Theme.Palette.ink2)
                }
                .frame(minHeight: 44, alignment: .leading)
                .accessibilityElement(children: .combine)
            case .retried:
                Text("Sent again below.")
                    .typeRole(.rowNote)
                    .foregroundStyle(Theme.Palette.ink2)
                    .frame(minHeight: 44, alignment: .leading)
            case nil:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
