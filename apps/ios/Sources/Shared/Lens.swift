import SwiftUI

/// Filter and range as one row of words under the title. The selected word is
/// semibold `ink`; the others are regular `ink2`. No container, no underline.
/// Replaces `RangePicker` and segmented controls inside content.
struct Lens<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String

    var body: some View {
        HStack(spacing: 20) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button { selection = option } label: {
                    Text(title(option))
                        .font(.system(size: 17, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Theme.Palette.ink : Theme.Palette.ink2)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
    }
}
