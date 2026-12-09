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

    /// Adds a `text_delta`. The server starts a new paragraph ("\n\n…") when a
    /// segment follows a finished sentence, including the first answer delta
    /// after a tool, so line breaks before the answer's first character are
    /// dropped. Spaces and tabs are kept: they can be an indented code block.
    mutating func append(_ delta: String) {
        if text.isEmpty {
            text = String(delta.drop(while: { $0.isNewline }))
        } else {
            text += delta
        }
    }

    /// The answer has something to draw (not just indentation so far).
    var hasVisibleText: Bool { text.contains { !$0.isWhitespace } }

    /// A tool started: whatever was said so far was narration.
    mutating func toolStarted() {
        notes += Self.paragraphs(text)
        text = ""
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
/// Those are separated only where nothing else could be meant: a sentence
/// end directly after a lowercase word of two or more letters, directly
/// followed by a capitalised word and then more lowercase letters. So "6.2",
/// "U.S.", "e.g.", "…" and "Theme.Palette.ink" are never split.
enum CoachNarration {
    /// Common short forms a sentence can end in mid-sentence.
    private static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "st", "vs", "etc", "approx", "min", "max", "sec", "hr", "hrs", "no", "inc", "jr", "sr",
    ]

    static func paragraphs(_ notes: [String]) -> [String] {
        notes.flatMap { note in
            CoachStreamText.paragraphs(note).flatMap(splitGlued)
        }
    }

    /// One paragraph, split at glued sentence ends.
    static func splitGlued(_ text: String) -> [String] {
        let chars = Array(text)
        var pieces: [String] = []
        var start = 0
        var index = 1
        while index < chars.count - 2 {
            if ".!?".contains(chars[index]), isBoundary(chars, at: index) {
                pieces.append(String(chars[start...index]).trimmingCharacters(in: .whitespaces))
                start = index + 1
            }
            index += 1
        }
        pieces.append(String(chars[start...]).trimmingCharacters(in: .whitespaces))
        return pieces.filter { !$0.isEmpty }
    }

    private static func isBoundary(_ chars: [Character], at index: Int) -> Bool {
        // The word before: at least two lowercase letters, not an abbreviation,
        // and not part of a dotted name ("e.g", "Theme.palette").
        var wordStart = index
        while wordStart > 0, chars[wordStart - 1].isLetter { wordStart -= 1 }
        let word = String(chars[wordStart..<index])
        guard word.count >= 2, word.allSatisfy({ $0.isLowercase }),
              !abbreviations.contains(word),
              wordStart == 0 || chars[wordStart - 1] != "." else { return false }
        // The word after: a capital, then lowercase letters up to a space or the end.
        let next = index + 1
        guard chars[next].isUppercase, chars[next].isLetter, chars[next + 1].isLowercase else { return false }
        var end = next + 1
        while end < chars.count, chars[end].isLetter { end += 1 }
        let afterWord = end < chars.count ? chars[end] : " "
        return afterWord.isWhitespace || ",;:!?".contains(afterWord)
    }
}
