import SwiftUI

/// The hero figure of a screen: a big rounded number with its unit at 42% of
/// the size in `ink2`, on the first baseline. The glyphs are never scaled to
/// fit; the frame is one em tall for layout only, and the digits overflow it
/// into the room the page leaves around them.
struct HeroFigureView: View {
    let figure: String
    var unit: String?
    let size: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(figure)
                .typeRole(.heroFigure(size: size))
                .foregroundStyle(Theme.Palette.ink)
                .lineLimit(1)
                .fixedSize()
            if let unit {
                Text(unit)
                    .typeRole(.heroFigure(size: size * 0.42))
                    .foregroundStyle(Theme.Palette.ink2)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.leading, size * 0.04)
            }
        }
        .padding(.leading, -size * 0.05)
        .frame(height: size, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([figure, unit].compactMap { $0 }.joined(separator: " "))
    }
}

/// The hero caption: a semibold first clause, then plain words, then a quiet
/// `ink2` second line.
struct HeroCaptionView: View {
    let lead: String
    var rest: String?
    var quiet: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            let leadText = Text(lead).fontWeight(.semibold)
            if let rest {
                Text("\(leadText) \(rest)")
            } else {
                leadText
            }
            if let quiet {
                Text(quiet).foregroundStyle(Theme.Palette.ink2)
            }
        }
        .typeRole(.heroCaption)
        .foregroundStyle(Theme.Palette.ink)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

/// A page title with an optional line under it and an optional `Lens`: the
/// same top of every Activity page. The lens words sit right under the title;
/// their 44 pt tap target reaches up into the title's line box.
struct PageTitleView<Accessory: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .typeRole(.pageTitle)
                .foregroundStyle(Theme.Palette.ink)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .typeRole(.date)
                    .foregroundStyle(Theme.Palette.ink2)
            }
            accessory()
        }
    }

    /// Height of title plus the lens row, for spacing the hero under it.
    static var lensBlockHeight: CGFloat { 41 + 1 + 44 - 10 }
}

extension PageTitleView where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.accessory = { EmptyView() }
    }
}
