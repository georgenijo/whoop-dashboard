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
    /// after a tool, so leading whitespace is dropped until the answer has
    /// visible text.
    mutating func append(_ delta: String) {
        if text.isEmpty {
            text = String(delta.drop(while: { $0.isWhitespace || $0.isNewline }))
        } else {
            text += delta
        }
    }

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
