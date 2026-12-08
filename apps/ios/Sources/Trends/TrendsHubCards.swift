import SwiftUI

struct TrendsChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Theme.Palette.fg3)
            .accessibilityHidden(true)
    }
}
