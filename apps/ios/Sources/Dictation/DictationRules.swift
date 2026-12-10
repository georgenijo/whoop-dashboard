import Foundation

/// The draft as dictation found it. `revision` counts edits, so a draft
/// typed away and back to the same words still counts as changed.
struct DictationDraftSnapshot: Equatable {
    var text: String
    var revision: Int
}

enum DictationRules {
    /// A clip is at most five minutes; the recorder stops itself there.
    static let recordingLimit: TimeInterval = 5 * 60
    /// Samples the waveform keeps, newest last.
    static let sampleCount = 64
    static let meteringInterval: Duration = .milliseconds(80)
    static let noiseFloorDecibels: Double = -60

    static var silence: [Double] { Array(repeating: 0, count: sampleCount) }

    /// A meter reading in dBFS as 0...1: amplitude above a -60 dB floor, on a
    /// square-root curve so quiet speech still moves the bars.
    static func level(decibels: Double?) -> Double {
        guard let decibels, decibels.isFinite else { return 0 }
        if decibels <= noiseFloorDecibels { return 0 }
        if decibels >= 0 { return 1 }
        let floor = pow(10, noiseFloorDecibels / 20)
        let amplitude = pow(10, decibels / 20)
        return min(1, max(0, ((amplitude - floor) / (1 - floor)).squareRoot()))
    }

    /// The ring buffer after one more sample: the oldest falls off the front.
    static func appending(_ level: Double, to levels: [Double]) -> [Double] {
        var next = levels.count == sampleCount ? levels : silence
        next.removeFirst()
        next.append(level)
        return next
    }

    static func elapsedLabel(seconds: Int) -> String {
        let clamped = max(0, seconds)
        return "\(clamped / 60):" + String(format: "%02d", clamped % 60)
    }

    enum Commit: Equatable {
        case commit(String)
        /// The draft changed while recording; the transcript is dropped
        /// rather than written over what the person typed.
        case stale
        case empty
    }

    /// Where a transcript goes: after the draft, with a space between them
    /// when the language spaces its words and the draft does not end in one.
    static func commit(transcript: String, captured: DictationDraftSnapshot,
                       current: DictationDraftSnapshot, locale: Locale) -> Commit {
        guard current == captured else { return .stale }
        let words = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return .empty }
        return .commit(appending(words, to: captured.text, locale: locale))
    }

    static func appending(_ words: String, to draft: String, locale: Locale) -> String {
        guard let last = draft.last else { return words }
        let spacesWords = (locale.language.languageCode?.identifier ?? "en") == "en"
        guard spacesWords, !last.isWhitespace,
              last.isLetter || last.isNumber || ".!?,:;)]}'\"".contains(last) else {
            return draft + words
        }
        return draft + " " + words
    }
}
