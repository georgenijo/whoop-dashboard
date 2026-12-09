import SwiftUI

/// The maker's mark for a model, read from its name: Claude, OpenAI,
/// Antigravity (Google's mark, for Gemini models), Grok, or Cursor's own
/// (Auto, Composer). A model with no known maker gets none and keeps its name
/// as text.
///
/// Marks from LobeHub's icon set (MIT). Antigravity's is blurred gradients,
/// which iOS can't draw from SVG, so it ships as PNGs rendered from that SVG.
/// One-colour marks (OpenAI, Grok, Cursor) are templates drawn in ink, so they
/// follow dark mode; Claude and Antigravity keep their colours.
enum ModelLogo: String, CaseIterable {
    case claude = "ModelLogoClaude"
    case openAI = "ModelLogoOpenAI"
    case antigravity = "ModelLogoAntigravity"
    case grok = "ModelLogoGrok"
    case cursor = "ModelLogoCursor"

    init?(_ option: CoachModelOption) {
        let name = (option.label + " " + option.id).lowercased()
        if name.contains("gpt") || name.contains("openai") || name.contains("codex") {
            self = .openAI
        } else if name.contains("gemini") {
            self = .antigravity
        } else if name.contains("grok") {
            self = .grok
        } else if ["claude", "opus", "sonnet", "haiku", "fable"].contains(where: name.contains) {
            self = .claude
        } else if option.provider == .cursor, name.contains("composer") || name.contains("auto") {
            self = .cursor
        } else {
            return nil
        }
    }

    func image(size: CGFloat) -> some View {
        Image(rawValue)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(Theme.Palette.ink)
            .accessibilityHidden(true)
    }
}

/// Newest model of each family first; older versions folded away.
enum ModelFamilies {
    /// A model's family is its name without the version: "Claude Opus 4.8"
    /// and "Claude Opus 5.5" are one family, "Gemini 4 Neon" is "Gemini Neon".
    static func family(_ label: String) -> String {
        label.split(separator: " ").filter { !$0.contains(where: \.isNumber) }.joined(separator: " ")
    }

    /// Splits a catalog (listed newest first) into the first of each family
    /// and the rest. The selected model always stays visible.
    static func split(_ options: [CoachModelOption], selected: String) -> (latest: [CoachModelOption], older: [CoachModelOption]) {
        var seen = Set<String>()
        var latest: [CoachModelOption] = [], older: [CoachModelOption] = []
        for option in options {
            if seen.insert(family(option.label)).inserted || option.id == selected {
                latest.append(option)
            } else {
                older.append(option)
            }
        }
        return (latest, older)
    }
}
