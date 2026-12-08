import SwiftUI

/// A failed load with a Retry button. Moved here from the retired Progress page;
/// Plans still uses it.
struct InlineErrorCard: View {
    let title: String
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.Palette.warning)
                Text(title)
                    .font(Theme.FontStyle.sans(17, weight: .semibold))
                    .foregroundStyle(Theme.Palette.fg0)
            }
            Text(message)
                .font(Theme.FontStyle.sans(15))
                .foregroundStyle(Theme.Palette.fg2)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: retry) {
                Text("Retry")
                    .font(Theme.FontStyle.sans(15, weight: .semibold))
                    .foregroundStyle(Theme.Palette.fg0)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Rectangle().fill(Theme.Palette.bg3))
                    .overlay(Rectangle().strokeBorder(Theme.Palette.borderStrong, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
    }
}
