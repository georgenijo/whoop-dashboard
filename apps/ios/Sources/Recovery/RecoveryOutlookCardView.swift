import SwiftUI

/// Tomorrow's recovery outlook: a likely band from the user's own past days,
/// what tonight's sleep would do to it, and the biggest personal levers.
/// Mirrors the web `RecoveryOutlookCard`, stacked for a phone column.
struct RecoveryOutlookCardView: View {
    let outlook: RecoveryOutlook
    var embedded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LedgerHeader(title: "Tomorrow's recovery outlook", subtitle: RecoveryOutlookFormat.subtitle(outlook))
            switch outlook {
            case let .insufficient(scoredDays, minDays):
                VStack(alignment: .leading, spacing: 4) {
                    Text("Not enough data yet")
                        .font(Theme.FontStyle.sans(15, weight: .medium))
                        .foregroundStyle(Theme.Palette.fg0)
                    Text(RecoveryOutlookFormat.insufficientText(scoredDays: scoredDays, minDays: minDays))
                        .font(Theme.FontStyle.sans(13))
                        .foregroundStyle(Theme.Palette.fg2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.bottom, Theme.Spacing.md)
                .accessibilityElement(children: .combine)
            case let .ok(ready):
                ReadyBody(ready: ready)
            }
        }
        .cardChrome(embedded: embedded, padding: 0)
    }
}

private struct ReadyBody: View {
    let ready: RecoveryOutlook.Ready

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headline
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.bottom, Theme.Spacing.md)

            LedgerRule()
            sectionLabel("If tonight you get…")
            ForEach(ready.scenarios) { scenario in
                scenarioRow(scenario)
            }

            if !ready.levers.isEmpty {
                LedgerRule()
                sectionLabel("Biggest levers")
                ForEach(ready.levers) { lever in
                    leverRow(lever)
                }
            }

            LedgerRule()
            Text(RecoveryOutlookFormat.disclaimer)
                .font(Theme.FontStyle.sans(11))
                .foregroundStyle(Theme.Palette.fg3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(Theme.Spacing.md)
        }
    }

    private var headline: some View {
        let band = ready.headline
        return VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                    rangeText(band)
                    typicalText(band)
                    Spacer(minLength: 8)
                    confidenceChip(band)
                }
                VStack(alignment: .leading, spacing: 6) {
                    rangeText(band)
                    HStack(spacing: Theme.Spacing.sm) {
                        typicalText(band)
                        confidenceChip(band)
                    }
                }
            }
            OutlookBandBar(band: band)
            Text(RecoveryOutlookFormat.basisSentence(ready))
                .font(Theme.FontStyle.sans(13))
                .foregroundStyle(Theme.Palette.fg1)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Likely recovery tomorrow")
        .accessibilityValue(RecoveryOutlookFormat.spokenHeadline(ready))
    }

    private func rangeText(_ band: RecoveryOutlook.Band) -> some View {
        Text(RecoveryOutlookFormat.range(band))
            .font(Theme.FontStyle.mono(34, weight: .semibold))
            .foregroundStyle(Theme.Palette.fg0)
            .lineLimit(1)
            .fixedSize()
    }

    private func typicalText(_ band: RecoveryOutlook.Band) -> some View {
        Text("likely band · typical \(band.median)%")
            .font(Theme.FontStyle.mono(11))
            .foregroundStyle(Theme.Palette.fg3)
    }

    private func confidenceChip(_ band: RecoveryOutlook.Band) -> some View {
        Text(RecoveryOutlookFormat.confidence(band).uppercased())
            .font(Theme.FontStyle.mono(10.5, weight: .medium))
            .tracking(0.6)
            .foregroundStyle(Theme.Palette.fg2)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(Theme.Palette.borderSubtle, lineWidth: 1))
            .fixedSize()
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(Theme.FontStyle.mono(10.5))
            .tracking(0.6)
            .foregroundStyle(Theme.Palette.fg3)
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.top, Theme.Spacing.sm)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func scenarioRow(_ scenario: RecoveryOutlook.Scenario) -> some View {
        let assumed = scenario.sleep == ready.assumedSleep
        return VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                    scenarioLabel(scenario, assumed: assumed)
                    Spacer(minLength: 8)
                    scenarioRange(scenario)
                }
                // Narrow or accessibility sizes: the range and sample count wrap.
                VStack(alignment: .leading, spacing: 2) {
                    scenarioLabel(scenario, assumed: assumed)
                    scenarioRange(scenario, wraps: true)
                }
            }
            OutlookBandBar(band: scenario.band)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(scenario.label + (assumed ? ", your usual" : ""))
        .accessibilityValue(RecoveryOutlookFormat.spokenScenario(scenario.band))
    }

    private func scenarioLabel(_ scenario: RecoveryOutlook.Scenario, assumed: Bool) -> some View {
        Text(scenario.label)
            .font(Theme.FontStyle.sans(15, weight: assumed ? .medium : .regular))
            .foregroundStyle(assumed ? Theme.Palette.fg0 : Theme.Palette.fg1)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func scenarioRange(_ scenario: RecoveryOutlook.Scenario, wraps: Bool = false) -> some View {
        (Text(RecoveryOutlookFormat.range(scenario.band))
            .font(Theme.FontStyle.mono(13, weight: .medium))
            .foregroundColor(Theme.Palette.fg1)
            + Text(" · " + RecoveryOutlookFormat.sampleNote(scenario.band))
            .font(Theme.FontStyle.mono(11))
            .foregroundColor(Theme.Palette.fg3))
            .fixedSize(horizontal: !wraps, vertical: true)
    }

    private func leverRow(_ lever: RecoveryOutlook.Lever) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(lever.change)
                .font(Theme.FontStyle.sans(15))
                .foregroundStyle(Theme.Palette.fg1)
                .fixedSize(horizontal: false, vertical: true)
            (Text(RecoveryOutlookFormat.leverEffect(lever))
                .font(Theme.FontStyle.mono(13, weight: .medium))
                .foregroundColor(Theme.Palette.fg0)
                + Text(" · \(lever.n) days")
                .font(Theme.FontStyle.mono(11))
                .foregroundColor(Theme.Palette.fg3))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

/// 0–100 track with the band shaded in its recovery-zone color and the median ticked.
private struct OutlookBandBar: View {
    let band: RecoveryOutlook.Band

    var body: some View {
        let color = RecoveryZone(score: Double(band.median)).color
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.Palette.borderSubtle)
                    .frame(height: 8)
                let fill = RecoveryOutlookFormat.barFill(band, width: w)
                Rectangle().fill(color.opacity(0.55))
                    .frame(width: fill.width, height: 8)
                    .offset(x: fill.x)
                Rectangle().fill(color)
                    .frame(width: 2, height: 12)
                    .offset(x: min(w - 2, max(0, w * RecoveryOutlookFormat.fraction(band.median) - 1)))
            }
            .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }
}

/// Copy and geometry for the outlook card, kept pure so it can be tested.
enum RecoveryOutlookFormat {
    static let disclaimer =
        "Not a prediction of Whoop's score — a range based only on your own past days. Illness, alcohol, travel and stress can move it either way."

    static func basisText(_ basis: String) -> String {
        switch basis {
        case "cell": return "days with similar sleep and strain"
        case "sleep": return "days with similar sleep"
        case "strain": return "days with similar strain"
        default: return "of your scored days (too few similar days, so the range is wider)"
        }
    }

    static func subtitle(_ outlook: RecoveryOutlook) -> String {
        switch outlook {
        case .insufficient:
            return "Based only on your own past days"
        case let .ok(r):
            return "For \(TrendsFormat.day(r.targetDate)) · from \(r.scoredDays) scored days (\(r.start) → \(r.end))"
        }
    }

    static func insufficientText(scoredDays: Int, minDays: Int) -> String {
        "\(scoredDays) of \(minDays) scored recovery days — keep wearing your strap and check back"
    }

    static func range(_ band: RecoveryOutlook.Band) -> String { "\(band.low)–\(band.high)%" }

    static func confidence(_ band: RecoveryOutlook.Band) -> String { "\(band.confidence) confidence" }

    static func sampleNote(_ band: RecoveryOutlook.Band) -> String {
        "n \(band.n)" + (band.basis == "overall" ? " (all days)" : "")
    }

    /// "Assuming your usual sleep (…) and today's moderate strain so far (11.2). Based on 18 days with similar sleep and strain."
    static func basisSentence(_ r: RecoveryOutlook.Ready) -> String {
        var conditions: [String] = []
        if let assumed = r.assumedSleep, let scenario = r.scenarios.first(where: { $0.sleep == assumed }) {
            conditions.append("your usual sleep (\(scenario.label.lowercased()))")
        }
        if let strain = r.todayStrain, let bucket = r.strainBucket {
            conditions.append("today's \(bucket) strain so far (\(String(format: "%.1f", strain)))")
        }
        let prefix = conditions.isEmpty ? "" : "Assuming \(conditions.joined(separator: " and ")). "
        return prefix + "Based on \(r.headline.n) \(basisText(r.headline.basis))."
    }

    /// "typically +3 pts for you" / "typically −4 pts for you" (true minus sign, as on web).
    static func leverEffect(_ lever: RecoveryOutlook.Lever) -> String {
        "typically \(lever.points >= 0 ? "+" : "−")\(abs(lever.points)) pts for you"
    }

    static func spokenHeadline(_ r: RecoveryOutlook.Ready) -> String {
        "\(r.headline.low) to \(r.headline.high) percent, typical \(r.headline.median), \(confidence(r.headline)). \(basisSentence(r))"
    }

    static func spokenScenario(_ band: RecoveryOutlook.Band) -> String {
        "\(band.low) to \(band.high) percent, from \(band.n) days" + (band.basis == "overall" ? " across all days" : "")
    }

    /// A 0–100 score as a 0...1 position on the track.
    static func fraction(_ score: Int) -> Double { min(max(Double(score) / 100, 0), 1) }

    /// Shaded part of the track as 0...1 fractions; at least 1% wide, like web.
    static func barSpan(_ band: RecoveryOutlook.Band) -> ClosedRange<Double> {
        let lo = fraction(band.low)
        let hi = max(fraction(band.high), min(1, lo + 0.01))
        return lo ... max(lo, hi)
    }

    /// Shaded rectangle on a track `width` points wide: at least 2 pt, never
    /// past either end (a flat 100% band sits flush with the right edge).
    static func barFill(_ band: RecoveryOutlook.Band, width: CGFloat) -> (x: CGFloat, width: CGFloat) {
        guard width > 0 else { return (0, 0) }
        let span = barSpan(band)
        let fill = min(width, max(2, width * (span.upperBound - span.lowerBound)))
        return (max(0, min(width * span.lowerBound, width - fill)), fill)
    }
}
