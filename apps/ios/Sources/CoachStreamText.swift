import Foundation

/// The text of a reply while it streams, split the way the web client splits
/// it: what the model says before a tool runs ("Checking your recent runs.")
/// is narration, so when the tool starts it moves into the work log's notes
/// and the answer starts fresh after the tools.
///
/// Pure, so the folding is testable without a stream or a view.
struct CoachStreamText: Equatable {
    /// The answer as it should show now.
    private(set) var text = ""
    /// Narration folded out of the answer, one paragraph per note, in order.
    private(set) var notes: [String] = []
    /// The status line the server is holding back from the answer (`status`
    /// events): shown on its own line while Coach works, replaced by the next
    /// one, and never part of the answer.
    private(set) var status: String?

    /// Adds a `text_delta`. The server starts a new paragraph ("\n\n…") when a
    /// segment follows a finished sentence, including the first answer delta
    /// after a tool, so line breaks before the answer's first character are
    /// dropped. Spaces and tabs are kept: they can be an indented code block.
    mutating func append(_ delta: String) {
        // The answer's words take the status line's place.
        status = nil
        if text.isEmpty {
            text = String(delta.drop(while: { $0.isNewline }))
        } else {
            text += delta
        }
    }

    /// The answer has something to draw (not just indentation so far).
    var hasVisibleText: Bool { text.contains { !$0.isWhitespace } }

    /// A `status` event: the line so far, replacing the last.
    mutating func setStatus(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        status = trimmed.isEmpty ? nil : trimmed
    }

    /// A tool started: whatever was said so far was narration, streamed as
    /// text (older servers, or a long note) or held as the status line.
    mutating func toolStarted() {
        notes += Self.paragraphs(text)
        if let status { notes += Self.paragraphs(status) }
        text = ""
        status = nil
    }

    /// Trimmed, non-empty paragraphs separated by blank lines.
    static func paragraphs(_ text: String) -> [String] {
        text.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

/// Work-log narration as paragraphs. New turns store each status sentence as
/// its own paragraph (the server breaks between streamed segments), but turns
/// stored before that read "…data now.Loading your workout query tools.Pulling…".
///
/// Those are split only where nothing else could be meant, and when unsure
/// they are left whole. Every glued end needs:
/// - a word of three or more lowercase letters before the stop, not a known
///   abbreviation ("fig", "approx") and not part of a dotted name ("e.g",
///   "Theme.palette");
/// - a capitalised word right after it, followed by a space or punctuation,
///   with at least two words in the sentence after;
/// - no URL, path, address or domain around it ("https://…/notes.Loading",
///   "github.Com").
///
/// Then one of:
/// - the word after is a status lead-in ("Loading", "Pulling", "Checking"…),
///   which is how stored narration notes begin, so even a short note before
///   it splits ("Loading tools.Pulling your recent workouts.");
/// - otherwise the word before has five or more letters with a vowel and the
///   sentence before has at least three words. Short words are left alone
///   because unlisted abbreviations look the same ("the attached chap.One").
///
/// So decimals ("6.2"), "U.S.", "e.g.", ellipses and code are never split.
/// Known limit: a short sentence that ends in a short word and is followed by
/// something other than a lead-in stays glued ("We ran.Then rested.").
enum CoachNarration {
    /// Short forms a sentence can contain mid-sentence. Lowercase only:
    /// capitalised ones ("Dr", "Fig") already fail the lowercase rule.
    private static let abbreviations: Set<String> = [
        "abbr", "abbrev", "approx", "apr", "assoc", "aug", "avg", "cal", "cf", "cont", "dec", "dept", "eds",
        "eq", "eqs", "esp", "est", "etc", "excl", "feb", "fig", "figs", "hrs", "incl", "jan", "jun", "jul",
        "kcal", "lbs", "max", "min", "mins", "misc", "mon", "nov", "oct", "pct", "prelim", "pts", "ref",
        "refs", "sat", "sec", "secs", "sept", "sun", "tbsp", "thu", "thurs", "tsp", "tue", "tues", "vol",
        "vols", "wed", "wks", "yrs",
    ]

    /// How stored narration notes begin. Capitalised, as they appear.
    private static let leadIns: Set<String> = [
        "Analysing", "Analyzing", "Building", "Calculating", "Checking", "Comparing", "Computing",
        "Drafting", "Fetching", "Gathering", "Getting", "Loading", "Looking", "Opening", "Pulling",
        "Querying", "Reading", "Reviewing", "Saving", "Scanning", "Searching", "Summarising", "Summarizing",
    ]

    /// Top-level domains a "name.tld" token can end in. Matched lowercased,
    /// since hostnames are case-insensitive ("github.Com"). TLDs that are
    /// also common sentence openers ("It", "In", "So", "To", "Me", "Us",
    /// "Run", "Health") are left out so real sentences still split.
    private static let topLevelDomains: Set<String> = [
        "ai", "app", "au", "biz", "ca", "cc", "ch", "cloud", "co", "com", "de", "dev", "edu", "es", "eu",
        "fr", "gg", "gov", "info", "io", "jp", "ly", "net", "nl", "nz", "org", "sh", "tv", "uk", "xyz",
    ]

    static func paragraphs(_ notes: [String]) -> [String] {
        notes.flatMap { note in
            CoachStreamText.paragraphs(note).flatMap(splitGlued)
        }
    }

    /// One paragraph, split at glued sentence ends.
    static func splitGlued(_ text: String) -> [String] {
        let chars = Array(text)
        guard chars.count > 3 else { return [text] }
        var pieces: [String] = []
        var start = 0
        var index = 1
        while index < chars.count - 2 {
            if ".!?".contains(chars[index]), isBoundary(chars, at: index, pieceStart: start) {
                pieces.append(String(chars[start...index]).trimmingCharacters(in: .whitespaces))
                start = index + 1
            }
            index += 1
        }
        pieces.append(String(chars[start...]).trimmingCharacters(in: .whitespaces))
        return pieces.filter { !$0.isEmpty }
    }

    private static func isBoundary(_ chars: [Character], at index: Int, pieceStart: Int) -> Bool {
        // The word before: three or more lowercase letters, not an
        // abbreviation, not part of a dotted name.
        var wordStart = index
        while wordStart > 0, chars[wordStart - 1].isLetter { wordStart -= 1 }
        let word = String(chars[wordStart..<index])
        guard word.count >= 3, word.allSatisfy({ $0.isLowercase }),
              !abbreviations.contains(word),
              wordStart == 0 || chars[wordStart - 1].isWhitespace else { return false }
        // The word after: a capital, then lowercase letters up to a space or punctuation.
        let next = index + 1
        guard chars[next].isUppercase, chars[next].isLetter, chars[next + 1].isLowercase else { return false }
        var end = next + 1
        while end < chars.count, chars[end].isLetter { end += 1 }
        let afterWord = end < chars.count ? chars[end] : " "
        guard afterWord.isWhitespace || ",;:!?".contains(afterWord) else { return false }
        let following = String(chars[next..<end])
        // Never inside a URL, path, address or domain.
        guard !isInsideLink(chars, at: index),
              !topLevelDomains.contains(following.lowercased()) else { return false }
        // A real sentence after it.
        let before = String(chars[pieceStart..<index]).split(whereSeparator: \.isWhitespace)
        let after = String(chars[next...]).split(whereSeparator: \.isWhitespace)
        guard after.count >= 2 else { return false }
        if leadIns.contains(following) { return true }
        // Anything else needs a long, word-like stop and a real sentence before.
        return word.count >= 5 && word.contains(where: { "aeiouy".contains($0) }) && before.count >= 3
    }

    /// The whitespace-delimited token around `index` looks like a link: a
    /// scheme, a path, an address or a "www." host.
    private static func isInsideLink(_ chars: [Character], at index: Int) -> Bool {
        var start = index
        while start > 0, !chars[start - 1].isWhitespace { start -= 1 }
        var end = index
        while end < chars.count, !chars[end].isWhitespace { end += 1 }
        let token = String(chars[start..<end]).lowercased()
        return token.contains("://") || token.contains("/") || token.contains("@")
            || token.contains("\\") || token.hasPrefix("www.")
    }
}
