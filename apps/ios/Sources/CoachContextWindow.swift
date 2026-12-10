import Foundation

/// How much of the model's context window a conversation's latest turn used.
/// Recorded by the server after each completed turn (`chat_threads.context_tokens`)
/// and returned with the thread; nil until a turn reports it.
struct ChatThreadContext: Decodable, Equatable {
    /// Prompt size of the conversation's latest model call.
    let tokens: Int
    /// The provider reports one cumulative figure per turn (Cursor): about, not exact.
    let approximate: Bool

    init(tokens: Int, approximate: Bool = false) {
        self.tokens = tokens
        self.approximate = approximate
    }

    enum CodingKeys: String, CodingKey { case tokens, approximate }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tokens = try c.decode(Int.self, forKey: .tokens)
        approximate = (try? c.decodeIfPresent(Bool.self, forKey: .approximate)) ?? false
    }
}

/// The model sheet's context figure, the same numbers and marks as the web's
/// meter beside the model picker (`apps/web/src/lib/coach/context-window.ts`):
/// the catalog's window when it has one, else a family table, else 200k;
/// "filling up" from 75%, "nearly full" from 90%; "850", "4.2k", "42k", "1.2M".
enum CoachContextWindow {
    static let defaultWindow = 200_000
    static let warnRatio = 0.75
    static let dangerRatio = 0.9

    /// Matched against the bare model id, first hit wins. A too-small window
    /// only warns early; a too-large one would hide a nearly full conversation.
    private static let table: [(pattern: String, window: Int)] = [
        (#"\[1m\]|-1m(?:$|-)"#, 1_000_000),
        (#"^(?:claude-)?(?:opus|sonnet|haiku)|^claude-"#, 200_000),
        (#"^gemini-"#, 1_048_576),
        (#"^gpt-5"#, 272_000),
        (#"^gpt-4\.1"#, 1_047_576),
    ]

    static func window(modelPref: String, catalogMaxInputTokens: Int?) -> Int {
        if let catalogMaxInputTokens, catalogMaxInputTokens > 0 { return catalogMaxInputTokens }
        let id = modelPref.replacingOccurrences(of: #"^(anthropic|cursor):"#, with: "", options: .regularExpression)
        for entry in table where id.range(of: entry.pattern, options: [.regularExpression, .caseInsensitive]) != nil {
            return entry.window
        }
        return defaultWindow
    }

    enum Level: Equatable { case ok, warn, danger }

    static func level(tokens: Int, window: Int) -> Level {
        let ratio = window > 0 ? Double(tokens) / Double(window) : 1
        if ratio >= dangerRatio { return .danger }
        if ratio >= warnRatio { return .warn }
        return .ok
    }

    /// Compact token count: 850, 4.2k, 42k, 1.2M.
    static func format(_ tokens: Int) -> String {
        let n = max(0, tokens)
        if n < 1000 { return String(n) }
        let k = Double(n) / 1000
        if k < 10 { return "\(oneDecimal(k))k" }
        if k.rounded() < 1000 { return "\(Int(k.rounded()))k" }
        return "\(oneDecimal(Double(n) / 1_000_000))M"
    }

    /// One decimal, without a trailing ".0" ("4.2", "10").
    private static func oneDecimal(_ value: Double) -> String {
        let tenths = (value * 10).rounded()
        return tenths.truncatingRemainder(dividingBy: 10) == 0 ? String(Int(tenths / 10)) : String(tenths / 10)
    }

    /// What the sheet shows for a conversation's figure under the chosen model.
    struct Reading: Equatable {
        let level: Level
        /// How far along the bar is filled, 0 to 1.
        let fraction: Double
        /// "This conversation uses 42k of Claude Sonnet 5.5’s 200k tokens."
        let caption: String
        /// The exact figure, read out: "Context is filling up. About 152,400 of 200,000 tokens, 76%".
        let spoken: String
    }

    static func reading(_ context: ChatThreadContext, window: Int, model: String) -> Reading {
        let level = level(tokens: context.tokens, window: window)
        let fraction = min(1, max(0, window > 0 ? Double(context.tokens) / Double(window) : 1))
        let used = (context.approximate ? "about " : "") + format(context.tokens)
        let lead: String
        switch level {
        case .ok: lead = "This conversation uses"
        case .warn: lead = "Filling up: this conversation uses"
        case .danger: lead = "Nearly full: this conversation uses"
        }
        let caption = "\(lead) \(used) of \(model)’s \(format(window)) tokens."
        let numbers = NumberFormatter()
        numbers.numberStyle = .decimal
        numbers.locale = Locale(identifier: "en_US")
        let exact = (context.approximate ? "About " : "")
            + "\(numbers.string(from: NSNumber(value: context.tokens)) ?? String(context.tokens)) of "
            + "\(numbers.string(from: NSNumber(value: window)) ?? String(window)) tokens"
        let state: String
        switch level {
        case .ok: state = ""
        case .warn: state = "Context is filling up. "
        case .danger: state = "Context is nearly full. "
        }
        return Reading(level: level, fraction: fraction, caption: caption,
                       spoken: "\(state)\(exact), \(Int((fraction * 100).rounded()))%")
    }
}
