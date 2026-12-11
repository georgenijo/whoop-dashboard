import SwiftUI

/// What Today needs to show a day other than "now": which day it is, what the
/// ground does for it, and the controls that move between days. `TodayScreen`
/// takes one; without it the page is Today with no controls (previews, tests).
struct TodayDays {
    /// The day on screen; nil is today.
    var selected: CalendarDay?
    var today: CalendarDay
    var lines: DayTitle.Lines
    /// Which way the last step went: -1 back, +1 forward, 0 none.
    var travel = 0
    /// The last day of the ground's 30-day window, when it is not today's.
    var groundEnd: Date?
    /// The average the ground carries; nil keeps the facts' own.
    var groundAverage: Double?
    /// Where the ground's dot stands, as a day of the window (29 is its last);
    /// nil keeps it on the last reading.
    var markUnit: Int?
    /// The score the ground is coloured by, before the day's own figures have
    /// arrived; nil follows the facts.
    var fillScore: Double?
    var navigation = DayNavigation()
    /// "Back to today".
    var onToday: () -> Void = {}
    /// A sideways drag on the page: -1 back a day, +1 forward.
    var onSwipe: (Int) -> Void = { _ in }

    var isPast: Bool { selected != nil }

    /// Names the page for the transition between days.
    var slideKey: String { selected?.key ?? "today" }
}

/// The content under the title, replaced when the day changes: it cross-fades
/// and slides 18 pt the way the step went. With Reduce Motion it only fades.
private struct DaySlide: ViewModifier {
    let key: String
    let travel: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let distance: CGFloat = 18

    func body(content: Content) -> some View {
        let shift = reduceMotion ? 0 : Self.distance * CGFloat(travel)
        content
            .id(key)
            .transition(.asymmetric(
                insertion: .opacity.combined(with: .offset(x: shift)),
                removal: .opacity.combined(with: .offset(x: -shift))))
    }
}

/// The title and its date line, replaced when the day changes: a cross-fade.
private struct DayFade: ViewModifier {
    let key: String

    func body(content: Content) -> some View {
        content.id(key).transition(.opacity)
    }
}

extension View {
    /// Marks the part of Today that changes with the day (see `DaySlide`).
    func daySlide(_ days: TodayDays?) -> some View {
        modifier(DaySlide(key: days?.slideKey ?? "today", travel: days?.travel ?? 0))
    }

    /// The same for any page that steps through days (Fuel).
    func daySlide(key: String, travel: Int) -> some View {
        modifier(DaySlide(key: key, travel: travel))
    }

    /// Marks a line that cross-fades when the day changes.
    func dayFade(_ key: String?) -> some View {
        modifier(DayFade(key: key ?? ""))
    }
}
