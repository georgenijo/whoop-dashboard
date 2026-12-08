import SwiftUI

/// A run (or any workout), drawn from plain values.
///
/// - landscape: the plate bleeds off the left page, with the title on it; the
///   right page has the distance, the sentence, the rows, the zones and the
///   capsule;
/// - portrait: the plate across the upper page, the distance and the
///   capsule below on the left, the rows and the zones on the right;
/// - folded: title, distance and sentence, then the plate, then the rows.
///
/// A workout with no route has no plate: the page leads with the distance (or
/// the duration) and the heart-rate line takes the plate's place along the
/// bottom of the left page.
struct RunDetailScreen: View {
    let model: RunDetailModel
    let pane: PaneGeometry
    var usesMap = true
    var onAskCoach: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            switch pane.pose {
            case .landscape: landscape
            case .portrait: portrait
            case .folded: folded
            }
        }
        .environment(\.paneGeometry, pane)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func layout(textLeading: CGFloat, textTrailing: CGFloat, routeInsets: PlateInsets,
                        labelAbove: Bool = false) -> RoutePlateLayout {
        RoutePlateLayout(routeInsets: routeInsets, textLeading: textLeading, textTrailing: textTrailing,
                         averageLabelAbove: labelAbove, usesMap: usesMap)
    }

    // MARK: Landscape

    private var landscape: some View {
        let plateWidth = pane.bleedTrailing
        let plateLayout = layout(
            textLeading: pane.leftPage.lowerBound, textTrailing: pane.leftPage.upperBound,
            routeInsets: PlateInsets(top: 92, leading: pane.leftPage.lowerBound, bottom: 4,
                                     trailing: plateWidth - pane.leftPage.upperBound))
        return ZStack(alignment: .topLeading) {
            if model.hasRoute {
                RoutePlate(model: model, layout: plateLayout)
                    .frame(width: plateWidth, height: pane.size.height)
                    .ignoresSafeArea(.container, edges: [.top, .bottom, .leading])
            } else {
                heartRateOnly(width: plateWidth, height: pane.size.height, layout: plateLayout)
            }
            titleBlock
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.top, pane.titleTop)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    heroFigure
                    heroCaption.padding(.top, 8)
                    rows.padding(.top, 30)
                    zoneRows.padding(.top, 22)
                    Spacer(minLength: 24)
                    InkCapsule(title: "Ask Coach about this run", action: onAskCoach)
                        .accessibilityIdentifier("run-ask-coach")
                }
                .padding(.top, pane.titleTop)
                .padding(.bottom, PaneGeometry.capsuleBottomInset)
                .frame(width: pane.rightWidth, alignment: .topLeading)
                .frame(minHeight: pane.size.height, alignment: .topLeading)
                .padding(.leading, pane.rightPage?.lowerBound ?? 0)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    // MARK: Portrait

    private var portrait: some View {
        let upper = pane.upperPageBottom ?? pane.size.height * 0.48
        let columns = pane.columns
        let widthOne = columns.map { $0.leading.upperBound - $0.leading.lowerBound } ?? pane.leftWidth / 2
        let plateLayout = layout(
            textLeading: pane.leftPage.lowerBound, textTrailing: pane.leftPage.upperBound,
            routeInsets: PlateInsets(top: 30, leading: 300, bottom: 8, trailing: pane.size.width - pane.leftPage.upperBound),
            labelAbove: true)
        return ScrollView {
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    if model.hasRoute {
                        RoutePlate(model: model, layout: plateLayout)
                            .frame(width: pane.size.width, height: upper)
                    } else {
                        heartRateOnly(width: pane.size.width, height: upper, layout: plateLayout)
                    }
                    HStack(alignment: .top, spacing: PaneGeometry.columnGap) {
                        VStack(alignment: .leading, spacing: 0) {
                            heroFigure
                            heroCaption.padding(.top, 10)
                            InkCapsule(title: "Ask Coach about this run", action: onAskCoach)
                                .accessibilityIdentifier("run-ask-coach")
                                .padding(.top, 36)
                        }
                        .frame(width: widthOne, alignment: .topLeading)
                        VStack(alignment: .leading, spacing: 0) {
                            rows
                            zoneRows.padding(.top, 26)
                        }
                        .frame(width: widthOne, alignment: .topLeading)
                    }
                    .padding(.leading, pane.leftPage.lowerBound)
                    .padding(.top, (pane.lowerPageTop ?? upper + 56) - upper)
                    .padding(.bottom, 120)
                }
                titleBlock
                    .padding(.leading, pane.leftPage.lowerBound)
                    .padding(.top, 84)
            }
            .frame(width: pane.size.width, alignment: .topLeading)
        }
        .ignoresSafeArea(.container, edges: [.top, .horizontal])
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Folded

    private var folded: some View {
        let compact = pane.size.height < 700
        let routeHeight = max(300, pane.size.height - 318)
        let plateHeight = routeHeight + 36 + 95 + RoutePlateLayout.elevationBand + 36 + RoutePlateLayout.rulerHeight
        // The plate runs under the rail to the display's edge; the route stays
        // clear of it.
        func plateLayout(bleed: CGFloat) -> RoutePlateLayout {
            layout(textLeading: pane.leftPage.lowerBound, textTrailing: pane.leftPage.upperBound,
                   routeInsets: PlateInsets(top: 28, leading: pane.leftPage.lowerBound, bottom: 16,
                                            trailing: pane.size.width - pane.leftPage.upperBound + bleed))
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                    heroFigure.padding(.top, compact ? 4 : 10)
                    heroCaption.padding(.top, 4)
                }
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
                .padding(.top, compact ? 20 : pane.titleTop)
                .padding(.bottom, 22)
                if model.hasRoute {
                    Color.clear
                        .frame(width: pane.size.width, height: plateHeight)
                        .background(alignment: .topLeading) {
                            GeometryReader { proxy in
                                RoutePlate(model: model,
                                           layout: plateLayout(bleed: max(0, proxy.size.width - pane.size.width)))
                            }
                            .ignoresSafeArea(.container, edges: .horizontal)
                        }
                } else {
                    heartRateOnly(width: pane.size.width, height: 210, layout: plateLayout(bleed: 0))
                }
                VStack(alignment: .leading, spacing: 0) {
                    rows.padding(.top, 8)
                    zoneRows.padding(.top, 26)
                    InkCapsule(title: "Ask Coach about this run", action: onAskCoach)
                        .accessibilityIdentifier("run-ask-coach")
                        .padding(.top, 34)
                }
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
                .padding(.bottom, PaneGeometry.capsuleBottomInset)
            }
            .frame(width: pane.size.width, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Pieces

    private var titleBlock: some View {
        PageTitleView(title: model.title, subtitle: model.dateLine)
    }

    /// The right page holds the hero, the rows, the zones and the capsule, so
    /// landscape sets the distance smaller than the other pages' hero.
    private var heroFigure: some View {
        HeroFigureView(figure: model.hero.figure, unit: model.hero.unit,
                       size: pane.pose == .landscape ? Self.landscapeHeroSize : pane.heroFigureSize)
    }

    static let landscapeHeroSize: CGFloat = 104

    /// Pace ("13:57 /mi") is wider than the other pages' figures.
    static func figureColumn(_ pane: PaneGeometry?) -> CGFloat { (pane?.figureColumn ?? 96) + 18 }

    private var heroCaption: some View {
        HeroCaptionView(lead: model.hero.lead, rest: model.hero.rest, quiet: model.hero.quiet)
            .frame(maxWidth: 356, alignment: .leading)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.rows) { row in
                MarginRow(figure: .value(row.figure, unit: row.unit), label: row.label, note: row.note,
                          figureColumn: Self.figureColumn(pane))
            }
        }
    }

    private var zoneRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(model.zones) { zone in
                ZoneLine(zone: zone)
            }
        }
    }

    /// With no route the heart-rate line takes the plate's place: the same
    /// chart, along the bottom of the page, on the canvas.
    @ViewBuilder
    private func heartRateOnly(width: CGFloat, height: CGFloat, layout: RoutePlateLayout) -> some View {
        if model.profile.heartRate.count >= 2 {
            let bottom = height - (pane.pose == .portrait ? 36 : 80)
            ZStack(alignment: .topLeading) {
                Theme.Palette.canvas
                HeartRateChart(model: model, layout: layout, size: CGSize(width: width, height: height),
                               top: bottom - 150, bottom: bottom)
            }
            .frame(width: width, height: height)
        } else {
            Color.clear.frame(width: width, height: pane.pose == .folded ? 0 : height)
        }
    }
}

/// A zone's minutes as one line: "13 min", a piece of the route's own line in
/// the zone's colour, and its name.
struct ZoneLine: View {
    let zone: RunDetailModel.ZoneRow
    @Environment(\.paneGeometry) private var pane

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(zone.minutes)")
                    .font(.system(size: 22, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.Palette.ink)
                Text("min")
                    .typeRole(.rowUnit)
                    .foregroundStyle(Theme.Palette.ink2)
            }
            .frame(width: RunDetailScreen.figureColumn(pane), alignment: .leading)
            Capsule()
                .fill(HeartRateZones.color(zone.zone))
                .frame(width: 22, height: 5)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 6 }
                .padding(.trailing, 10)
            Text(zone.label)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Theme.Palette.ink)
        }
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(zone.label), \(zone.minutes) minutes")
    }
}
