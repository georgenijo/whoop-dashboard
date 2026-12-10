import SwiftUI
import UIKit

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
/// `ink2` second line. An optional `MicroBadge` ("BEST WK") sits after the
/// first line.
struct HeroCaptionView: View {
    let lead: String
    var rest: String?
    var quiet: String?
    var badge: String? = nil
    var badgeColor: Color = Theme.Palette.run

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let badge {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    firstLine
                    MicroBadge(text: badge, color: badgeColor)
                }
            } else {
                firstLine
            }
            if let quiet {
                Text(quiet).foregroundStyle(Theme.Palette.ink2)
            }
        }
        .typeRole(.heroCaption)
        .foregroundStyle(Theme.Palette.ink)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.spoken([[lead, rest].compactMap { $0 }.joined(separator: " "), badge, quiet]))
    }

    /// The caption as VoiceOver reads it. Combining the lines would join
    /// them with ", " even after a full stop ("readings., Check"): a line
    /// that ends its own sentence is followed by a space, any other by a comma.
    static func spoken(_ lines: [String?]) -> String {
        lines.compactMap { $0 }.filter { !$0.isEmpty }.reduce(into: "") { spoken, line in
            if let last = spoken.last {
                spoken += ".!?…".contains(last) ? " " : ", "
            }
            spoken += line
        }
    }

    private var firstLine: Text {
        let leadText = Text(lead).fontWeight(.semibold)
        guard let rest else { return leadText }
        return Text("\(leadText) \(rest)")
    }
}

/// A tiny tag beside a label or caption ("PB", "LONGEST", "BEST WK"): bold
/// 9.5 pt tracked capitals in `color`, on a capsule of `color` at 16% with a
/// 0.75 pt hairline at 45%. Replaces a long prefix in the words.
struct MicroBadge: View {
    let text: String
    var color: Color = Theme.Palette.run

    static let fontSize: CGFloat = 9.5

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: size, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.16)))
            .overlay(Capsule().strokeBorder(color.opacity(0.45), lineWidth: 0.75))
    }

    /// 9.5 pt at the default text size, scaled on the caption curve.
    private var size: CGFloat {
        UIFontMetrics(forTextStyle: .caption2).scaledValue(
            for: Self.fontSize,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: dynamicTypeSize.uiCategory))
    }
}

/// A page title with an optional line under it and an optional `Lens`: the
/// same top of every Activity page. The lens words sit right under the title;
/// their 44 pt tap target reaches up into the title's line box
/// (`PaneGeometry.lensBlockHeight` is the height of the two together).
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
}

extension PageTitleView where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.accessory = { EmptyView() }
    }
}
