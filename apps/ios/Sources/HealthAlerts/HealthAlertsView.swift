import SwiftUI

/// Health Alerts (web `/alerts`, server flag `HEALTH_ALERTS=1`). Fixed rules
/// against the user's own baselines, computed server-side; this screen only
/// renders them. Pushed from the Trends hub; chart links open the hub's
/// detail pages at the hub's current range.
struct HealthAlertsView: View {
    @Environment(\.api) private var api
    let range: DateRange
    @State private var phase: Phase = .loading
    @State private var loadGeneration = 0

    enum Phase {
        case loading
        case loaded(HealthAlertsPayload)
        case off
        case failed(String)
    }

    var body: some View {
        content
            .navigationTitle("Health alerts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(.hidden, for: .navigationBar)
            .task { await load() }
            .refreshable { await load() }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            TrendsDetailLoading(titles: ["Health alerts", "Checks"])
        case .failed(let message):
            TrendsDetailError(title: "Health alerts", message: message) { Task { await load() } }
        case .off:
            ScrollView {
                Text("Health alerts are turned off on the server.")
                    .font(Theme.FontStyle.sans(15))
                    .foregroundStyle(Theme.Palette.fg2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard()
                    .inLeadingFoldColumn()
                    .padding(Theme.Spacing.md)
            }
            .measuresFold()
        case .loaded(let payload):
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text(HealthAlertsFormat.basis(asOf: payload.asOf))
                        .font(Theme.FontStyle.sans(13))
                        .foregroundStyle(Theme.Palette.fg3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .inLeadingFoldColumn()
                    FoldColumns {
                        alertList(payload)
                    } trailing: {
                        HealthChecksCard(checks: payload.checks)
                    }
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.top, Theme.Spacing.xs)
                .padding(.bottom, Theme.Spacing.xl)
            }
            .scrollContentBackground(.hidden)
            .measuresFold()
        }
    }

    @ViewBuilder
    private func alertList(_ payload: HealthAlertsPayload) -> some View {
        if payload.alerts.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Nothing to flag")
                    .font(Theme.FontStyle.sans(15, weight: .medium))
                    .foregroundStyle(Theme.Palette.fg0)
                Text(HealthAlertsFormat.clearSummary(payload.checks))
                    .font(Theme.FontStyle.sans(15))
                    .foregroundStyle(Theme.Palette.fg2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard()
        } else {
            ForEach(payload.alerts) { alert in
                HealthAlertCard(alert: alert, route: route(for: alert))
            }
        }
    }

    private func route(for alert: HealthAlertsPayload.Alert) -> TrendsRoute? {
        switch HealthAlertsFormat.chartTarget(alert) {
        case .recovery(let focus): return .recovery(range, focus)
        case .sleep: return .sleep(range)
        case nil: return nil
        }
    }

    @MainActor
    private func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        if case .failed = phase { phase = .loading }
        do {
            let payload = try await HealthAlertsService(api: api).load()
            guard generation == loadGeneration else { return }
            phase = payload.map(Phase.loaded) ?? .off
        } catch {
            guard generation == loadGeneration, !Task.isCancelled, !APIError.isCancellation(error) else { return }
            // A failed refresh keeps the alerts already on screen.
            if case .loaded = phase { return }
            phase = .failed(TrendsLoadError.describe(error))
        }
    }
}

extension HealthAlertsPayload.Severity {
    var color: Color {
        switch self {
        case .act: return Theme.Palette.danger
        case .watch: return Theme.Palette.warning
        case .info: return Theme.Palette.fg3
        }
    }
}

private struct HealthAlertCard: View {
    let alert: HealthAlertsPayload.Alert
    let route: TrendsRoute?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                Circle()
                    .fill(alert.severity.color)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(alert.title)
                    .font(Theme.FontStyle.sans(15, weight: .medium))
                    .foregroundStyle(Theme.Palette.fg0)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Theme.Spacing.xs)
                Text(HealthAlertsFormat.severityLabel(alert.severity).uppercased())
                    .font(Theme.FontStyle.mono(11, weight: .semibold))
                    .tracking(1)
                    .foregroundStyle(alert.severity.color)
            }
            Text(alert.detail)
                .font(Theme.FontStyle.sans(15))
                .foregroundStyle(Theme.Palette.fg0)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(Text("What usually helps: ").foregroundStyle(Theme.Palette.fg3))\(alert.help)")
                .foregroundStyle(Theme.Palette.fg2)
                .font(Theme.FontStyle.sans(13))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Theme.Spacing.sm) {
                if let since = HealthAlertsFormat.since(alert) {
                    Text(since)
                        .font(Theme.FontStyle.mono(11))
                        .foregroundStyle(Theme.Palette.fg3)
                }
                Spacer(minLength: 0)
                if let route {
                    NavigationLink(value: route) {
                        HStack(spacing: 4) {
                            Text("See the chart")
                                .font(Theme.FontStyle.sans(13, weight: .medium))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(Theme.Palette.fg1)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else if alert.href == "/settings" {
                    Text("Sync from Settings")
                        .font(Theme.FontStyle.sans(13))
                        .foregroundStyle(Theme.Palette.fg3)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard()
        .overlay(alignment: .leading) {
            Rectangle().fill(alert.severity.color).frame(width: 3)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(HealthAlertsFormat.severityLabel(alert.severity)): \(alert.title)")
    }
}

private struct HealthChecksCard: View {
    let checks: [HealthAlertsPayload.Check]

    var body: some View {
        LedgerGroup {
            LedgerHeader(title: "Checks")
            LedgerRule()
            ForEach(Array(checks.enumerated()), id: \.element.id) { index, check in
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                        label(check)
                        Spacer(minLength: Theme.Spacing.xs)
                        status(check)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        label(check)
                        status(check)
                    }
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                if index < checks.count - 1 { LedgerRule() }
            }
        }
    }

    private func label(_ check: HealthAlertsPayload.Check) -> some View {
        Text(check.label)
            .font(Theme.FontStyle.sans(15))
            .foregroundStyle(Theme.Palette.fg1)
    }

    private func status(_ check: HealthAlertsPayload.Check) -> some View {
        Text(HealthAlertsFormat.statusLabel(check.status))
            .font(Theme.FontStyle.mono(13))
            .foregroundStyle(color(check.status))
    }

    private func color(_ status: HealthAlertsPayload.Status) -> Color {
        switch status {
        case .flagged: return Theme.Palette.warning
        case .clear: return Theme.Palette.success
        case .insufficient, .covered: return Theme.Palette.fg3
        }
    }
}

/// Trends hub entry: the first row of the recovery ledger group. Loads its
/// own summary and collapses to a zero-height view until the server confirms
/// the feature is on, so with `HEALTH_ALERTS` off (404) or an unreachable
/// server the hub looks exactly as it did before. The zero-height view (not
/// an empty `Group`) is what keeps `.task` firing while hidden.
struct HealthAlertsHubCard: View {
    @Environment(\.api) private var api
    let range: DateRange
    @State private var payload: HealthAlertsPayload?

    var body: some View {
        VStack(spacing: 0) {
            if let payload {
                NavigationLink(value: TrendsRoute.healthAlerts(range)) {
                    summary(payload)
                }
                .buttonStyle(TrendsCardPressStyle())
                .accessibilityHint("Opens details")
                LedgerRule()
            } else {
                Color.clear.frame(height: 0).accessibilityHidden(true)
            }
        }
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .coachDataDidSync)) { _ in
            Task { await load() }
        }
    }

    private func summary(_ p: HealthAlertsPayload) -> some View {
        let lead = p.alerts.first?.severity.color ?? Theme.Palette.success
        return HStack(alignment: .center, spacing: Theme.Spacing.sm) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Health alerts")
                    .font(Theme.FontStyle.sans(15, weight: .medium))
                    .foregroundStyle(Theme.Palette.fg0)
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                    Circle().fill(lead).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text(HealthAlertsFormat.hubSummary(p))
                        .font(Theme.FontStyle.sans(13))
                        .foregroundStyle(Theme.Palette.fg2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Theme.Spacing.xs)
            if p.badgeCount > 0 {
                Text("\(p.badgeCount)")
                    .font(Theme.FontStyle.mono(13, weight: .semibold))
                    .foregroundStyle(Theme.Palette.bg0)
                    .padding(.horizontal, 8)
                    .frame(minWidth: 24, minHeight: 24)
                    .background(Capsule().fill(lead))
                    .accessibilityLabel("\(p.badgeCount) to review")
            }
            TrendsChevron()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardChrome(embedded: true)
        .contentShape(Rectangle())
    }

    @MainActor
    private func load() async {
        do {
            payload = try await HealthAlertsService(api: api).load()
        } catch {
            // Keep whatever was shown; a first-load failure stays hidden.
        }
    }
}

#Preview { NavigationStack { HealthAlertsView(range: .d30) } }
