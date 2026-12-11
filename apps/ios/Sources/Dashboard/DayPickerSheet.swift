import SwiftUI

/// "Go to a day": every day from the first reading to today, a month at a
/// time, oldest first, each filled with that morning's recovery colour. It
/// opens scrolled to the selected day. Tapping a day goes there; "Today" in
/// the bar jumps back. Opened from the day capsule on Today and Fuel.
struct DayPickerSheet: View {
    /// What the server said; nil while it is on its way or if it never came.
    let calendar: DayCalendarPayload?
    /// The day on screen; nil is today.
    let selected: CalendarDay?
    let today: CalendarDay
    let onPick: (CalendarDay) -> Void
    let onToday: () -> Void

    @Environment(\.dismiss) private var dismiss

    /// The first month shown. Without the calendar it reaches back to the
    /// selected day, so that day is always there.
    private var months: [DayCalendarMonth] {
        let chosen = selected ?? today
        let first = calendar?.firstDay.map { min($0, chosen) } ?? chosen
        return DayCalendar.months(first: first, today: today, scores: calendar?.scores ?? [:], selected: selected)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                SheetPages {
                    Text("Each day is filled with that morning’s recovery.")
                        .typeRole(.rowNote)
                        .foregroundStyle(Theme.Palette.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, Theme.Spacing.xs)
                        .padding(.bottom, Theme.Spacing.sm)
                } trailing: {
                    // Each month's name and the week's initials stay pinned
                    // while its days pass under them.
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        ForEach(months) { month in
                            monthView(month)
                        }
                    }
                }
                .onAppear {
                    // Once the months are laid out, so the selected one is in view.
                    DispatchQueue.main.async { proxy.scrollTo((selected ?? today).key, anchor: .center) }
                }
            }
            .navigationTitle("Go to a day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Today") {
                        dismiss()
                        onToday()
                    }
                    .accessibilityIdentifier("day-picker-today")
                }
            }
            .sheetDone(identifier: "day-picker-done") { dismiss() }
        }
        .sheetSurface()
        .accessibilityIdentifier("day-picker")
    }

    // MARK: Pieces

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    /// M T W T F S S, the week as the grid runs it.
    private var weekdayHeader: some View {
        LazyVGrid(columns: columns, spacing: 0) {
            ForEach(Array(DayCalendar.weekdayInitials.enumerated()), id: \.offset) { _, initial in
                Text(initial)
                    .typeRole(.chartLabel)
                    .foregroundStyle(Theme.Palette.ink2)
                    .frame(height: 24)
            }
        }
        .accessibilityHidden(true)
    }

    private func monthView(_ month: DayCalendarMonth) -> some View {
        Section {
            LazyVGrid(columns: columns, spacing: 0) {
                ForEach(0 ..< month.leadingBlanks, id: \.self) { _ in
                    Color.clear.frame(height: DayCell.rowHeight)
                }
                ForEach(month.days) { cell in
                    DayCell(cell: cell, today: today) {
                        dismiss()
                        onPick(cell.day)
                    }
                    .id(cell.id)
                }
            }
        } header: {
            VStack(alignment: .leading, spacing: 0) {
                Text(month.title)
                    .typeRole(.weekHeading)
                    .foregroundStyle(Theme.Palette.ink)
                    .padding(.top, Theme.Spacing.lg)
                    .padding(.bottom, Theme.Spacing.xs)
                    .accessibilityAddTraits(.isHeader)
                weekdayHeader
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SheetSurface.color)
        }
    }
}

/// One day: a 38 pt circle in its recovery colour with its number on it. A
/// day with no score shows its number in ink and can still be chosen; today
/// has a ring; a day to come is quiet and cannot be chosen; the selected day
/// has an ink ring outside a gap of the sheet's own surface.
private struct DayCell: View {
    let cell: DayCalendarCell
    let today: CalendarDay
    let action: () -> Void

    static let diameter: CGFloat = 38
    static let rowHeight: CGFloat = 46
    private static let ring: CGFloat = 2.5

    var body: some View {
        Button(action: action) {
            ZStack {
                if let fill = cell.fill {
                    Circle().fill(fill.color)
                }
                if cell.isToday {
                    Circle().strokeBorder(Theme.Palette.ink3, lineWidth: 1.5)
                }
                Text(String(cell.day.day))
                    .font(.system(size: 15, weight: cell.isToday ? .bold : .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(numberColor)
            }
            .frame(width: Self.diameter, height: Self.diameter)
            .overlay {
                if cell.isSelected {
                    // A gap of the sheet's surface, then the ink ring outside it.
                    Circle().strokeBorder(SheetSurface.color, lineWidth: Self.ring).padding(-Self.ring)
                    Circle().strokeBorder(Theme.Palette.ink, lineWidth: Self.ring).padding(-2 * Self.ring)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: Self.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(cell.isFuture)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DayPickerSheet.spokenLabel(cell, today: today))
        .accessibilityAddTraits(cell.isSelected ? .isSelected : [])
        .accessibilityIdentifier("day-picker-\(cell.id)")
    }

    private var numberColor: Color {
        if cell.isFuture { return Theme.Palette.ink3 }
        return cell.fill == nil ? Theme.Palette.ink : Theme.Palette.onState
    }
}

extension DayPickerSheet {
    /// "Sunday, December 6, recovery 66 percent", "Tuesday, December 8, no reading".
    static func spokenLabel(_ cell: DayCalendarCell, today: CalendarDay, locale: Locale = .current) -> String {
        var parts = [DayTitle.fullDate(cell.day, today: today, locale: locale)]
        if cell.isToday { parts.insert("Today", at: 0) }
        if cell.isFuture { return parts.joined(separator: ", ") }
        if let score = cell.score { parts.append("recovery \(Int(score.rounded())) percent") } else { parts.append("no reading") }
        return parts.joined(separator: ", ")
    }
}
