import SwiftUI

/// What the person is called in the app. Sign in with Apple hands the name
/// over once, on the first authorization; it is kept on the device only.
enum CoachProfile {
    static let firstNameKey = "coach.profile.firstName"

    static var firstName: String? {
        get { clean(UserDefaults.standard.string(forKey: firstNameKey)) }
        set {
            if let name = clean(newValue) {
                UserDefaults.standard.set(name, forKey: firstNameKey)
            } else {
                UserDefaults.standard.removeObject(forKey: firstNameKey)
            }
        }
    }

    /// The first word of a name, or nil when there is nothing to call them.
    static func clean(_ name: String?) -> String? {
        guard let first = name?.split(whereSeparator: \.isWhitespace).first else { return nil }
        return String(first)
    }
}

/// The one line a new conversation opens on: the time of day, and the
/// person's first name when the app knows it.
enum ChatGreeting {
    enum DayPart: Equatable {
        case morning, afternoon, evening, late

        /// 5 to 11 is morning, 12 to 16 afternoon, 17 to 21 evening; the
        /// rest of the night is late.
        init(hour: Int) {
            switch hour {
            case 5 ..< 12: self = .morning
            case 12 ..< 17: self = .afternoon
            case 17 ..< 22: self = .evening
            default: self = .late
            }
        }
    }

    static func line(hour: Int, firstName: String?) -> String {
        let part = DayPart(hour: hour)
        guard let name = CoachProfile.clean(firstName) else {
            switch part {
            case .morning: return "Good morning."
            case .afternoon: return "Good afternoon."
            case .evening: return "Good evening."
            case .late: return "Up late?"
            }
        }
        switch part {
        case .morning: return "Morning, \(name)."
        case .afternoon: return "Afternoon, \(name)."
        case .evening: return "Evening, \(name)."
        case .late: return "Up late, \(name)?"
        }
    }

    static func line(at date: Date = .now, calendar: Calendar = .current, firstName: String? = CoachProfile.firstName) -> String {
        line(hour: calendar.component(.hour, from: date), firstName: firstName)
    }
}

/// Where the greeting sits in the space above the composer.
enum ChatGreetingLayout {
    /// The mark and its line read as centered a little above the true middle.
    static let opticalLift: CGFloat = 0.04
    /// Clear space kept between the greeting and a fold band.
    static let bandClearance: CGFloat = 10

    /// The y of the greeting's center inside a space `height` tall.
    /// - Parameters:
    ///   - height: the space above the composer.
    ///   - block: the greeting's own height.
    ///   - band: a horizontal fold band in the same space, when the display
    ///     is held with the fold across it. The greeting never sits on it:
    ///     it is centered on the lower page, the one that holds the
    ///     composer, and on the upper page only when the lower has no room
    ///     (the keyboard is up).
    static func centerY(height: CGFloat, block: CGFloat, band: ClosedRange<CGFloat>? = nil) -> CGFloat {
        let half = block / 2
        var top: CGFloat = 0
        var bottom = height
        if let band, band.upperBound > 0, band.lowerBound < height {
            let lowerPage = band.upperBound + bandClearance
            let upperPage = band.lowerBound - bandClearance
            if height - lowerPage >= block {
                top = lowerPage
            } else if upperPage >= block {
                bottom = upperPage
            }
        }
        let space = bottom - top
        let center = top + space / 2 - space * opticalLift
        // Never off the top or under the composer.
        return min(max(center, top + half), max(top + half, bottom - half))
    }
}

/// The app icon's C: an upright oval stroke, open on the right, with its two
/// ends cut flat and level like the letter's. Proportions are the icon's.
struct CoachMarkShape: Shape {
    /// Width over height of the letter.
    static let aspect: CGFloat = 0.84
    /// Stroke weight, as a share of the height.
    static let weight: CGFloat = 0.122
    /// Height of the opening, as a share of the height.
    static let opening: CGFloat = 0.38

    func path(in rect: CGRect) -> Path {
        let height = min(rect.height, rect.width / Self.aspect)
        let letter = CGRect(x: rect.midX - height * Self.aspect / 2, y: rect.midY - height / 2,
                            width: height * Self.aspect, height: height)
        let stroke = height * Self.weight
        let gap = height * Self.opening
        let ring = Path(ellipseIn: letter).subtracting(Path(ellipseIn: letter.insetBy(dx: stroke, dy: stroke)))
        // Everything right of the middle between the two cuts is the opening.
        let cut = CGRect(x: letter.midX, y: letter.midY - gap / 2, width: letter.width, height: gap)
        return ring.subtracting(Path(cut))
    }
}

/// Coach's mark, in ink.
struct CoachMark: View {
    var size: CGFloat = 40

    var body: some View {
        CoachMarkShape()
            .fill(Theme.Palette.ink)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A new conversation's blank page: the mark and one line, nothing to tap.
struct ChatGreetingView: View {
    /// A horizontal fold band in this view's own coordinates, if any.
    var band: ClosedRange<CGFloat>?

    /// The mark grows with the line under it, to the same limit.
    @ScaledMetric(relativeTo: .title) private var markSize: CGFloat = 40
    @Environment(\.scenePhase) private var scenePhase
    @State private var blockHeight: CGFloat = 0
    /// Set when the page appears and again when the app comes back, so a
    /// chat left open since morning does not still say so in the evening,
    /// and never changes under someone looking at it.
    @State private var line = ChatGreeting.line()

    /// The largest text size the greeting follows: a quiet line, not a headline.
    static let largestTextSize = DynamicTypeSize.accessibility2
    static let largestMark: CGFloat = 64

    var body: some View {
        GeometryReader { proxy in
            let fits = blockHeight > 0 && blockHeight + 24 <= proxy.size.height
            VStack(spacing: 18) {
                CoachMark(size: min(markSize, Self.largestMark))
                Text(line)
                    .font(Theme.FontStyle.display(26, weight: .medium))
                    .foregroundStyle(Theme.Palette.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("chat-greeting")
            }
            .dynamicTypeSize(...Self.largestTextSize)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { blockHeight = $0 }
            .position(
                x: proxy.size.width / 2,
                y: ChatGreetingLayout.centerY(height: proxy.size.height, block: blockHeight, band: band))
            // A keyboard and a long draft can leave no room; the page is
            // then blank rather than crowded.
            .opacity(fits ? 1 : 0)
            .animation(.easeOut(duration: 0.2), value: fits)
            .accessibilityHidden(!fits)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { line = ChatGreeting.line() }
        }
    }
}
