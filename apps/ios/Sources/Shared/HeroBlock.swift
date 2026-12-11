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
/// `ink2` second line. What used to be a tag beside it ("BEST WK") is said in
/// the quiet line, in words.
struct HeroCaptionView: View {
    let lead: String
    var rest: String?
    var quiet: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            firstLine
            if let quiet {
                Text(Self.bound(quiet)).foregroundStyle(Theme.Palette.ink2)
            }
        }
        .typeRole(.heroCaption)
        .foregroundStyle(Theme.Palette.ink)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.spoken([[lead, rest].compactMap { $0 }.joined(separator: " "), quiet]))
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
        let leadText = Text(Self.bound(lead)).fontWeight(.semibold)
        guard let rest else { return leadText }
        return Text("\(leadText) \(Self.bound(rest))")
    }

    /// `text` with every figure tied to the word after it by a no-break
    /// space, so a line never ends on a number whose unit starts the next:
    /// "658.1 / miles", "6.9 / hours", "24 / functional fitness sessions".
    /// A duration's parts ("3h 52m") stay together the same way, and a
    /// compound that starts with a figure ("5.1-mile", "30-day") takes a
    /// non-breaking hyphen, so it is never split "5.1-" / "mile".
    static func bound(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?<=\d) (?=\p{L})"#, with: "\u{00A0}", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=\d[hm]) (?=\d)"#, with: "\u{00A0}", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=\d)-(?=\p{L})"#, with: "\u{2011}", options: .regularExpression)
    }
}

/// A page title with an optional line under it and an optional `Lens`: the
/// same top of every Activity page. On a pushed page whose title the system
/// bar draws, only the line and the lens are drawn. The lens words sit right under the title;
/// their 44 pt tap target reaches up into the title's line box
/// (`PaneGeometry.lensBlockHeight` is the height of the two together).
struct PageTitleView<Accessory: View>: View {
    let title: String
    var subtitle: String?
    /// Room left at the title's trailing end for buttons drawn in its row: the
    /// title then stays on one line, scaled down to about 0.75 to fit.
    var trailingReserve: CGFloat = 0
    @ViewBuilder var accessory: () -> Accessory

    /// False on a pushed page whose title the system bar draws (`pageTitle(_:)`).
    @Environment(\.drawsPageTitle) private var drawsPageTitle

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if drawsPageTitle {
                Text(title)
                    .typeRole(.pageTitle)
                    .foregroundStyle(Theme.Palette.ink)
                    .lineLimit(trailingReserve > 0 ? 1 : nil)
                    .minimumScaleFactor(trailingReserve > 0 ? 0.75 : 1)
                    .padding(.trailing, trailingReserve)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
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
