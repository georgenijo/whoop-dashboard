import SwiftUI

/// The one field a secret key is pasted into (Garmin, Anthropic, Cursor): a
/// secure field with the system's Paste beside it, on a group's surface. The
/// group's title is the field's visible label; `label` is what VoiceOver
/// calls it. The prompt is `ink2`, so it reads on the surface.
struct KeyField: View {
    /// Shown in the empty field.
    static let prompt = "Paste your key"

    let label: String
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    var submitLabel: SubmitLabel = .done
    /// The field is `<identifier>-field` and Paste `<identifier>-paste`.
    let identifier: String
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            SecureField(label, text: $text, prompt: Text(Self.prompt).foregroundStyle(Theme.Palette.ink2))
                .textContentType(.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .typeRole(.value)
                .foregroundStyle(Theme.Palette.ink)
                .focused(focused)
                .submitLabel(submitLabel)
                .onSubmit(onSubmit)
                .frame(minHeight: 52)
                .accessibilityIdentifier("\(identifier)-field")
            PasteButton(payloadType: String.self) { pasted in
                guard let key = Self.pasted(pasted) else { return }
                text = key
            }
            .labelStyle(.titleOnly)
            .buttonBorderShape(.capsule)
            .tint(Theme.Palette.pasteFill)
            .accessibilityIdentifier("\(identifier)-paste")
        }
        .padding(.leading, InsetGroupMetrics.rowInset)
        .padding(.trailing, 10)
    }

    /// The key in what was pasted: the first item that isn't blank, without
    /// the spaces and line breaks a copy often carries. Nil when there is none.
    static func pasted(_ items: [String]) -> String? {
        items.lazy
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }
}

/// What came of the key, under its field. A failure carries the warning
/// glyph in the danger color, as a failed sync does on its row.
struct KeyFieldNote: View {
    let text: String
    var failed = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if failed {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(Theme.FontStyle.sans(11, weight: .semibold))
                    .accessibilityHidden(true)
            }
            Text(text)
                .typeRole(.rowNote)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(failed ? Theme.Palette.danger : Theme.Palette.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, InsetGroupMetrics.rowInset)
    }
}
