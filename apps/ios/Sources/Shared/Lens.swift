import SwiftUI

/// A small symbol drawn after a lens word, with the words VoiceOver says for it.
struct LensMark {
    let symbol: String
    let color: Color
    let accessibilityText: String
}

/// Filter and range as one row of words under the title. The selected word is
/// semibold `ink`; the others are regular `ink2`. No container, no underline.
/// Replaces `RangePicker` and segmented controls inside content. A word can
/// carry a small `mark` after it and an accessibility `identifier`.
struct Lens<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String
    var mark: (Option) -> LensMark? = { _ in nil }
    var identifier: (Option) -> String? = { _ in nil }

    var body: some View {
        HStack(spacing: 20) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                let mark = mark(option)
                Button { selection = option } label: {
                    HStack(spacing: 5) {
                        Text(title(option))
                            .font(.system(size: 17, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Theme.Palette.ink : Theme.Palette.ink2)
                        if let mark {
                            Image(systemName: mark.symbol)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(mark.color)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(mark?.accessibilityText ?? "")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier(identifier(option) ?? "")
            }
        }
        .accessibilityElement(children: .contain)
    }
}
