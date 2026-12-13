import SwiftUI

/// What the day capsule does: step to the day before or after, or choose a
/// day from the calendar.
struct DayNavigation {
    /// Off at the first day with any data.
    var canGoBack = true
    /// Off on today.
    var canGoForward = false
    /// The page's name for its controls' identifiers: `today-day-prev`.
    var identifierPrefix = "today"
    var onPrevious: () -> Void = {}
    var onPick: () -> Void = {}
    var onNext: () -> Void = {}
}

/// Previous day, choose a day, next day: one Liquid Glass capsule of three
/// 44 pt buttons, styled as the title row's own buttons (`TabActions`).
struct DayCapsule: View {
    let navigation: DayNavigation

    static let buttonSize: CGFloat = 44
    /// Three buttons and the capsule's 1 pt either side.
    static let width: CGFloat = 3 * buttonSize + 2

    var body: some View {
        HStack(spacing: 0) { DayButtons(navigation: navigation) }
        .buttonStyle(TitleRowButtonStyle())
        .font(.system(size: 19, weight: .medium))
        .foregroundStyle(Theme.Palette.ink)
        .padding(.horizontal, 1)
        .coachGlass(in: Capsule(), interactive: true)
    }
}

/// The system arranges these vertically below the account button on Duo.
struct DayButtons: View {
    let navigation: DayNavigation

    var body: some View {
        button("chevron.left", label: "Previous day", id: "prev", enabled: navigation.canGoBack,
               action: navigation.onPrevious)
        button("calendar", label: "Choose a day", id: "pick", enabled: true, action: navigation.onPick)
        button("chevron.right", label: "Next day", id: "next", enabled: navigation.canGoForward,
               action: navigation.onNext)
    }

    private func button(_ symbol: String, label: String, id: String, enabled: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: DayCapsule.buttonSize, height: DayCapsule.buttonSize)
        }
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier("\(navigation.identifierPrefix)-day-\(id)")
    }
}

/// Where the capsule goes, and what room it leaves the title.
enum DayTitleLayout {
    /// Between the capsule and a neighbour in the title's row.
    static let gap: CGFloat = 8
    /// The Settings capsule a phone draws in the same row: one 44 pt button and
    /// the capsule's 1 pt either side.
    static let settingsWidth: CGFloat = 46

    /// How far from the page's trailing text edge the capsule's own edge is.
    static func capsuleInset(settingsInRow: Bool) -> CGFloat {
        settingsInRow ? settingsWidth + gap : 0
    }

    /// What the row's controls take from the title, with a gap before them.
    static func reserve(settingsInRow: Bool) -> CGFloat {
        capsuleInset(settingsInRow: settingsInRow) + DayCapsule.width + gap
    }

    /// The least a title is scaled down to before a shorter one is used.
    static let minimumScale: CGFloat = 0.75
}

/// The capsule in the title's row: centred on the title's first line and
/// ending on the page's trailing text edge (the left page's, on the open
/// Duo), just before the tab's Settings capsule when a phone draws it there.
struct DayCapsuleOverlay: View {
    let pane: PaneGeometry
    let navigation: DayNavigation
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.hasTitleRowActions) private var hasTitleRowActions

    var body: some View {
        DayCapsule(navigation: navigation)
            .padding(.top, pane.titleRowActionsTop(dynamicTypeSize))
            .padding(.trailing, pane.size.width - pane.leftPage.upperBound
                + DayTitleLayout.capsuleInset(settingsInRow: hasTitleRowActions))
    }
}

extension View {
    /// Draws the day capsule in the page's title row.
    func dayCapsule(_ navigation: DayNavigation?, pane: PaneGeometry) -> some View {
        overlay(alignment: .topTrailing) {
            if let navigation { DayCapsuleOverlay(pane: pane, navigation: navigation) }
        }
    }
}

/// A page title that shares its row with the day capsule: one line, scaled
/// down to about 0.75 to fit, and when a date is too long even then, its
/// shorter form ("Nov 24"). It never wraps.
struct DayTitleText: View {
    let lines: DayTitle.Lines
    /// The width the title may use.
    let available: CGFloat
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Text(shown)
            .typeRole(.pageTitle)
            .foregroundStyle(Theme.Palette.ink)
            .lineLimit(1)
            .minimumScaleFactor(DayTitleLayout.minimumScale)
            .frame(width: max(0, available), alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("today-title")
    }

    /// The long title if it fits at the least scale, else the short one.
    private var shown: String {
        guard lines.short != lines.title, !fits(lines.title) else { return lines.title }
        return lines.short
    }

    private func fits(_ text: String) -> Bool {
        let role = Theme.TypeRole.pageTitle
        let font = role.uiFont(pointSize: role.scaledSize(dynamicTypeSize))
        let width = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        return width * DayTitleLayout.minimumScale <= available
    }
}
