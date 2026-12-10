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
    ///     it moves up onto the upper page.
    static func centerY(height: CGFloat, block: CGFloat, band: ClosedRange<CGFloat>? = nil) -> CGFloat {
        let half = block / 2
        var center = height / 2 - height * opticalLift
        if let band {
            let keepOut = (band.lowerBound - bandClearance) ... (band.upperBound + bandClearance)
            if center + half > keepOut.lowerBound, center - half < keepOut.upperBound {
                center = keepOut.lowerBound - half
            }
        }
        // Never off the top or under the composer.
        return min(max(center, half), max(half, height - half))
    }
}

/// Coach's mark: the app icon's C drawn as an open ring, the same figure the
/// recovery ring makes.
struct CoachMark: View {
    var size: CGFloat = 36

    var body: some View {
        let line = size * 0.13
        Circle()
            .trim(from: 0.115, to: 0.885)
            .stroke(Theme.Palette.ink, style: StrokeStyle(lineWidth: line, lineCap: .round))
            .padding(line / 2)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A new conversation's blank page: the mark and one line, nothing to tap.
struct ChatGreetingView: View {
    /// A horizontal fold band in this view's own coordinates, if any.
    var band: ClosedRange<CGFloat>?

    @ScaledMetric(relativeTo: .title) private var lineSize: CGFloat = 26
    @State private var blockHeight: CGFloat = 0
    /// Read once, so the line does not change under someone at midnight.
    @State private var line = ChatGreeting.line()

    var body: some View {
        GeometryReader { proxy in
            let fits = blockHeight > 0 && blockHeight + 24 <= proxy.size.height
            VStack(spacing: 18) {
                CoachMark()
                Text(line)
                    .font(.system(size: min(lineSize, 40), weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.Palette.ink)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("chat-greeting")
            }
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
    }
}
