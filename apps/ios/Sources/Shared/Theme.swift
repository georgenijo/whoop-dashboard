import SwiftUI
import UIKit

/// The Coach design system's tokens (`docs/design/coach-design-system.md`).
///
/// One distinctive element sits in a quiet system, and warmth comes from the
/// data: everything is `ink` on `canvas`, and the only hues in the content
/// layer are the recovery state fills, running blue and the heart-rate zones.
enum Theme {
    enum Palette {
        /// Semantic colors resolve with the system appearance.
        private static func adaptive(_ light: String, _ dark: String) -> Color {
            Color(uiColor: UIColor { traits in
                UIColor(Color(hex: traits.userInterfaceStyle == .dark ? dark : light))
            })
        }

        /// Like `adaptive`, with an alpha per appearance.
        private static func adaptive(_ light: String, _ lightAlpha: Double, _ dark: String, _ darkAlpha: Double) -> Color {
            Color(uiColor: UIColor { traits in
                let isDark = traits.userInterfaceStyle == .dark
                return UIColor(Color(hex: isDark ? dark : light)).withAlphaComponent(isDark ? darkAlpha : lightAlpha)
            })
        }

        // MARK: Tokens

        /// The page. Nothing sits on a tinted surface.
        static let canvas = adaptive("#FFFFFF", "#000000")
        /// Text and numerals.
        static let ink = adaptive("#1C1B19", "#F5F3F0")
        /// Secondary text (5.3:1 on white).
        static let ink2 = adaptive("#6D6A66", "#A5A19C")
        /// Non-text marks: dotted average lines, rulers.
        static let ink3 = adaptive("#1C1B19", 0.30, "#F5F3F0", 0.36)
        /// Neutral landform, and the plate under a route map.
        static let ground = adaptive("#EDECE8", "#262523")
        /// What a route plate is made of under its map and charts. Light, it is
        /// `ground`. Dark, it sits a breath above the canvas, so the map
        /// dissolves into the page instead of ending on a gray slab; the
        /// elevation edge is still visible against it.
        static let plate = adaptive("#EDECE8", "#121110")

        /// Recovery 67 and up. Fill only; never text.
        static let stateHigh = Color(hex: "#A4DC80")
        /// Recovery 34 to 66.
        static let stateModerate = Color(hex: "#FFD257")
        /// Recovery 33 and under.
        static let stateLow = Color(hex: "#FF9A7E")
        /// Labels drawn on a state fill. Stays dark in Dark Mode: the fill is light.
        static let onState = Color(hex: "#1C1B19").opacity(0.74)
        /// The dotted average line where it crosses a state fill.
        static let onStateRule = Color(hex: "#1C1B19").opacity(0.42)

        /// Running's identity: the run hill and run row labels.
        static let run = adaptive("#2653D6", "#4468EC")
        /// Run row labels in Dark Mode need a lighter blue to read as text.
        static let runText = adaptive("#2653D6", "#8AA5FF")

        /// Heart-rate zones, only on a workout's route, heart-rate line and
        /// zone rows. Each zone always carries a text label too.
        static let zone1 = adaptive("#3F9FD8", "#4AA6D8")
        static let zone2 = adaptive("#2653D6", "#4468EC")
        static let zone3 = adaptive("#0B9B72", "#19A67E")
        static let zone4 = adaptive("#F0850F", "#E2831F")
        static let zone5 = adaptive("#DE2F5D", "#EE4A78")

        /// The single primary capsule.
        static let button = adaptive("#1C1B19", "#F5F3F0")
        static let buttonInk = adaptive("#FFFFFF", "#141312")

        // MARK: Legacy names
        //
        // Screens the redesign hasn't reached yet still use these. They point
        // at the nearest token so every screen looks coherent in the new
        // system. The Activity PR and the Coach, Plans and Settings PR delete
        // them as each screen moves onto the tokens above.

        static let bg0 = canvas
        static let bg1 = canvas
        static let bg2 = ground
        static let bg3 = ground
        static let bg4 = ground
        static let fg0 = ink
        static let fg1 = ink
        static let fg2 = ink2
        static let fg3 = ink2
        static let fg4 = ink2
        static let borderSubtle = ink3
        static let borderDefault = ink3
        static let borderStrong = ink2
        static let accent = ink
        static let composerSurface = ground

        // Data hues of the old charts (Trends, Sleep, Strain, Steps and the
        // workout detail). The Activity PR replaces them with ink and the
        // zone tokens; until then multi-series charts keep telling their
        // series apart.
        static let brandStrain = adaptive("#A62F4A", "#F19AAC")
        static let brandStrainDim = brandStrain
        static let recovery = adaptive("#176E5C", "#74C9AF")
        static let hrv = adaptive("#6551A8", "#BEADF1")
        static let rhr = adaptive("#A43838", "#F2A09A")
        static let strain = adaptive("#8A5717", "#E4B876")
        static let sleepDeep = adaptive("#285C9D", "#91B9EF")
        static let sleepRem = hrv
        static let sleepLight = recovery
        static let respiration = adaptive("#246784", "#8AC8E2")
        static let spo2 = recovery
        static let steps = respiration
        static let skinTemp = strain
        static let zoneRed = rhr
        static let zoneYellow = strain
        static let zoneGreen = recovery
        static let hrZone0 = ink2
        static let hrZone1 = recovery
        static let hrZone2 = respiration
        static let hrZone3 = strain
        static let hrZone4 = rhr
        static let hrZone5 = adaptive("#96283B", "#ED7890")
        static let success = recovery
        static let warning = strain
        static let danger = rhr
        static let info = respiration
        static let ai = hrv
    }

    // MARK: Type

    /// The spec's type table. Figures and page titles are SF Pro Rounded with
    /// tabular numerals; words are SF Pro. Apply a role with `.typeRole(_:)`,
    /// which scales it with Dynamic Type from the view's environment.
    enum TypeRole: Equatable {
        /// Rounded bold 34.
        case pageTitle
        /// SF Pro medium 17, set in `ink2`.
        case date
        /// Rounded regular. 140 landscape, 168 portrait, 136 folded, 108 compact folded.
        case heroFigure(size: CGFloat)
        /// SF Pro 17 on 23.
        case heroCaption
        /// Rounded medium 28, tabular.
        case rowFigure
        /// SF Pro medium 15, set in `ink2`.
        case rowUnit
        /// SF Pro semibold 17.
        case rowLabel
        /// SF Pro 15, set in `ink2`.
        case rowNote
        /// SF Pro medium 13.
        case chartLabel
        /// SF Pro semibold 17: the capsule label.
        case capsule
        /// SF Pro 15: the quiet link under the capsule.
        case link
        /// SF Pro regular 17 on 22: a Settings value, set in `ink2`.
        case value
        /// SF Pro medium 15 on 20: a group's name, set in `ink2`.
        case sectionLabel
        /// Rounded bold 22/28: a week's heading in the Activity log.
        case weekHeading

        var size: CGFloat {
            switch self {
            case .pageTitle: return 34
            case .weekHeading: return 22
            case .date, .heroCaption, .rowLabel, .capsule, .value: return 17
            case .heroFigure(let size): return size
            case .rowFigure: return 28
            case .rowUnit, .rowNote, .link, .sectionLabel: return 15
            case .chartLabel: return 13
            }
        }

        var weight: Font.Weight {
            switch self {
            case .pageTitle, .weekHeading: return .bold
            case .heroFigure, .heroCaption, .rowNote, .link, .value: return .regular
            case .date, .rowFigure, .rowUnit, .chartLabel, .sectionLabel: return .medium
            case .rowLabel, .capsule: return .semibold
            }
        }

        var design: Font.Design {
            switch self {
            case .pageTitle, .heroFigure, .rowFigure, .weekHeading: return .rounded
            default: return .default
            }
        }

        /// Line height from the spec, where it states one.
        var lineHeight: CGFloat? {
            switch self {
            case .pageTitle: return 41
            case .date, .rowLabel, .value: return 22
            case .heroCaption: return 23
            case .rowFigure: return 34
            case .weekHeading: return 28
            case .rowNote, .sectionLabel: return 20
            default: return nil
            }
        }

        /// The Dynamic Type curve the role follows.
        var textStyle: UIFont.TextStyle {
            switch self {
            case .pageTitle, .heroFigure: return .largeTitle
            case .rowFigure: return .title1
            case .weekHeading: return .title2
            case .chartLabel: return .footnote
            default: return .body
            }
        }

        var usesTabularFigures: Bool {
            switch self {
            case .heroFigure, .rowFigure: return true
            default: return false
            }
        }

        /// Point size at `dynamicTypeSize`. The hero figure is capped so a
        /// large text size can't push it off the page.
        func scaledSize(_ dynamicTypeSize: DynamicTypeSize) -> CGFloat {
            let effective: DynamicTypeSize
            if case .heroFigure = self { effective = min(dynamicTypeSize, .xLarge) } else { effective = dynamicTypeSize }
            return UIFontMetrics(forTextStyle: textStyle)
                .scaledValue(for: size, compatibleWith: UITraitCollection(preferredContentSizeCategory: effective.uiCategory))
        }

        func font(_ dynamicTypeSize: DynamicTypeSize = .large) -> Font {
            let font = Font.system(size: scaledSize(dynamicTypeSize), weight: weight, design: design)
            return usesTabularFigures ? font.monospacedDigit() : font
        }

        /// Letter spacing of the hero figure (−4 at 140, scaled with the size).
        var tracking: CGFloat {
            if case .heroFigure(let size) = self { return -size * 4 / 140 }
            if self == .rowFigure { return -0.2 }
            return 0
        }
    }

    /// Every legacy text style resolves through here. Call sites still pass the
    /// size they were designed at; that design size is mapped onto a scale that
    /// never drops below 12 pt and sits 2 pt above the original small sizes
    /// (11 → 13, 13 → 15, 15 → 17), which keeps the relative hierarchy while
    /// clearing the HIG minimums. Display sizes (above 24 pt) are left as
    /// designed. Words are SF Pro; `mono` is SF Pro Rounded with tabular
    /// figures, so digits line up in columns. Use `code` for real code.
    ///
    /// New screens use `TypeRole` instead, which also follows the Dynamic Type
    /// setting of the view's environment. These fonts are scaled when they are
    /// made, from the system's current text size.
    enum FontStyle {
        static func display(_ size: CGFloat, weight: Weight = .semibold) -> Font {
            scaled(readable(size), weight: weight, design: .rounded, style: textStyle(for: size))
        }
        static func sans(_ size: CGFloat, weight: Weight = .regular) -> Font {
            scaled(readable(size), weight: weight, design: .default, style: textStyle(for: size))
        }
        static func mono(_ size: CGFloat, weight: Weight = .regular) -> Font {
            scaled(readable(size), weight: weight, design: .rounded, style: textStyle(for: size)).monospacedDigit()
        }
        /// Monospaced face for code spans and code blocks only.
        static func code(_ size: CGFloat, weight: Weight = .regular) -> Font {
            Font.custom(weight.mono, size: readable(size), relativeTo: .footnote)
        }

        static let minimumSize: CGFloat = 12

        static func readable(_ size: CGFloat) -> CGFloat {
            size > 24 ? size : max(minimumSize, size + 2)
        }

        /// Dynamic Type curve to follow: big numbers grow like titles, small
        /// labels like captions, so the largest accessibility sizes don't blow
        /// a 64 pt score up at body-text rates.
        static func textStyle(for size: CGFloat) -> Font.TextStyle {
            switch size {
            case ..<11: return .caption
            case ..<13: return .footnote
            case ..<15: return .subheadline
            case ..<18: return .body
            case ..<24: return .title3
            case ..<34: return .title
            default: return .largeTitle
            }
        }

        private static func scaled(_ size: CGFloat, weight: Weight, design: Font.Design, style: Font.TextStyle) -> Font {
            let base = UIFont.systemFont(ofSize: size, weight: weight.uiWeight)
            let descriptor = base.fontDescriptor.withDesign(design.uiDesign) ?? base.fontDescriptor
            let font = UIFont(descriptor: descriptor, size: size)
            return Font(UIFontMetrics(forTextStyle: style.uiTextStyle).scaledFont(for: font))
        }

        enum Weight {
            case regular, medium, semibold, bold

            var uiWeight: UIFont.Weight {
                switch self {
                case .regular: return .regular
                case .medium: return .medium
                case .semibold: return .semibold
                case .bold: return .bold
                }
            }
            /// Bundled mono face, used by `code` only.
            var mono: String {
                switch self {
                case .regular: return Typeface.monoRegular
                case .medium: return Typeface.monoMedium
                case .semibold, .bold: return Typeface.monoSemibold
                }
            }
        }
    }

    /// Geist Mono stays for code in Coach answers. DM Sans is no longer used
    /// by any content; its files stay in the bundle (and registered) so
    /// nothing that still names them breaks.
    enum Typeface {
        static let sansRegular = "DMSans-Regular"
        static let sansMedium = "DMSans-Medium"
        static let sansSemibold = "DMSans-SemiBold"
        static let sansBold = "DMSans-Bold"
        static let monoRegular = "GeistMono-Regular"
        static let monoMedium = "GeistMono-Medium"
        static let monoSemibold = "GeistMono-SemiBold"
    }

    enum Spacing {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 8
        static let sm: CGFloat = 12
        static let md: CGFloat = 16
        static let lg: CGFloat = 20
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    enum Radius {
        static let sm: CGFloat = 4
        static let md: CGFloat = 8
        static let lg: CGFloat = 12
        static let xl: CGFloat = 16
        static let pill: CGFloat = 9999
    }
}

extension DynamicTypeSize {
    /// The UIKit category with the same size, for `UIFontMetrics`.
    var uiCategory: UIContentSizeCategory {
        switch self {
        case .xSmall: return .extraSmall
        case .small: return .small
        case .medium: return .medium
        case .large: return .large
        case .xLarge: return .extraLarge
        case .xxLarge: return .extraExtraLarge
        case .xxxLarge: return .extraExtraExtraLarge
        case .accessibility1: return .accessibilityMedium
        case .accessibility2: return .accessibilityLarge
        case .accessibility3: return .accessibilityExtraLarge
        case .accessibility4: return .accessibilityExtraExtraLarge
        case .accessibility5: return .accessibilityExtraExtraExtraLarge
        @unknown default: return .large
        }
    }
}

private extension Font.Design {
    var uiDesign: UIFontDescriptor.SystemDesign {
        switch self {
        case .rounded: return .rounded
        case .monospaced: return .monospaced
        case .serif: return .serif
        default: return .default
        }
    }
}

private extension Font.TextStyle {
    var uiTextStyle: UIFont.TextStyle {
        switch self {
        case .largeTitle: return .largeTitle
        case .title: return .title1
        case .title2: return .title2
        case .title3: return .title3
        case .headline: return .headline
        case .subheadline: return .subheadline
        case .callout: return .callout
        case .footnote: return .footnote
        case .caption: return .caption1
        case .caption2: return .caption2
        default: return .body
        }
    }
}

/// Applies a `Theme.TypeRole` using the Dynamic Type size of the environment.
private struct TypeRoleModifier: ViewModifier {
    let role: Theme.TypeRole
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        // SwiftUI sets a line at its font's natural height, which is shorter
        // than the spec's (caption 23, label 22, note 20). The difference is
        // added as line spacing between lines, and half of it above and below
        // the block, which is how CSS leading works: the first baseline and
        // the pitch from one line, or one stacked Text, to the next both match.
        let extra = role.extraLeading(dynamicTypeSize)
        content
            .font(role.font(dynamicTypeSize))
            .tracking(role.tracking)
            .lineSpacing(extra)
            .padding(.vertical, extra / 2)
    }
}

extension Theme.TypeRole {
    /// The UIKit font of the role at `pointSize`, for measuring.
    func uiFont(pointSize: CGFloat) -> UIFont {
        let uiWeight: UIFont.Weight
        switch weight {
        case .bold: uiWeight = .bold
        case .semibold: uiWeight = .semibold
        case .medium: uiWeight = .medium
        default: uiWeight = .regular
        }
        let base = UIFont.systemFont(ofSize: pointSize, weight: uiWeight)
        guard design == .rounded, let descriptor = base.fontDescriptor.withDesign(.rounded) else { return base }
        return UIFont(descriptor: descriptor, size: pointSize)
    }

    /// Points to add to one line to reach the role's line height at `dynamicTypeSize`
    /// (zero when the spec gives none, or the font is already taller).
    func extraLeading(_ dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        guard let lineHeight else { return 0 }
        let pointSize = scaledSize(dynamicTypeSize)
        let target = lineHeight * pointSize / size
        return max(0, target - uiFont(pointSize: pointSize).lineHeight)
    }
}

extension View {
    /// A type role from the design system's type table, scaled with Dynamic Type.
    func typeRole(_ role: Theme.TypeRole) -> some View {
        modifier(TypeRoleModifier(role: role))
    }

    func displayFont(_ size: CGFloat, weight: Theme.FontStyle.Weight = .semibold) -> some View {
        font(Theme.FontStyle.display(size, weight: weight))
    }
    func sansFont(_ size: CGFloat, weight: Theme.FontStyle.Weight = .regular) -> some View {
        font(Theme.FontStyle.sans(size, weight: weight))
    }
    func monoFont(_ size: CGFloat, weight: Theme.FontStyle.Weight = .regular) -> some View {
        font(Theme.FontStyle.mono(size, weight: weight))
    }
}
