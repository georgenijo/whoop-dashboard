import Foundation

/// When a question was asked, as the web writes it beside the question
/// (`apps/web/src/lib/coach/message-time.ts`): "Today 4:12 PM",
/// "Yesterday 9:03 AM", "Dec 3, 4:12 PM", "Dec 3, 2025, 4:12 PM". The web
/// shows it on hover; here it heads the question's long-press menu.
enum ChatMessageTime {
    struct Label: Equatable {
        /// The short form: "Today 4:12 PM".
        let short: String
        /// The long form, read out: "Wednesday, December 3, 2025 at 4:12 PM".
        let full: String
    }

    static func label(_ date: Date, now: Date = .now, calendar: Calendar = .current,
                      locale: Locale = .current) -> Label {
        let time = formatted(date, template: "jmm", calendar: calendar, locale: locale)
        let full = formatted(date, template: "EEEEMMMMdyjmm", calendar: calendar, locale: locale)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        let short: String
        switch days {
        case 0: short = "Today \(time)"
        case 1: short = "Yesterday \(time)"
        default:
            let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
            short = "\(formatted(date, template: sameYear ? "MMMd" : "yMMMd", calendar: calendar, locale: locale)), \(time)"
        }
        return Label(short: short, full: full)
    }

    private static func formatted(_ date: Date, template: String, calendar: Calendar, locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }
}
