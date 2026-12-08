import SwiftUI

/// A run (or any workout), drawn from plain values.
///
/// With a route, the plate is the hero:
/// - landscape: the plate bleeds off the left page, with the title on it; the
///   right page has the distance (96), the sentence, the rows, the zones and
///   the capsule;
/// - portrait: the plate across the upper page, the distance (96) and the
///   capsule below on the left, the rows and the zones on the right;
/// - folded: title, distance and sentence, then the plate, then the rows.
///
/// With no route (most sessions) there is no plate, and the page is the
/// standard two-page template: the title, the hero and its caption on the left
/// page, the rows on the right. The landform is the session's heart-rate
/// curve filled with `ground`, a band along the bottom of the left page; with
/// no series it is the sport's 12 weeks, with a dot on this session's week.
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

    // MARK: Sizes

    /// The distance when the plate is the hero: 96 across the inner poses, 88 folded.
    static let plateHeroSize: CGFloat = 96
    static let foldedPlateHeroSize: CGFloat = 88
    /// The ground of a session with no route: a band this tall along the bottom of the left page.
    static let groundBand: CGFloat = 210
    /// Folded, the chart block is at least this tall.
    static let foldedChartBlock: CGFloat = 230
    /// Portrait's hero when there is no plate, the same figure the log sets there.
    static let portraitHeroSize: CGFloat = 112

    private func layout(textLeading: CGFloat, textTrailing: CGFloat, routeInsets: PlateInsets,
                        labelAbove: Bool = false, titleClear: CGRect? = nil, topFade: CGFloat = 0,
                        bottomFade: CGFloat = 150) -> RoutePlateLayout {
        RoutePlateLayout(routeInsets: routeInsets, textLeading: textLeading, textTrailing: textTrailing,
                         averageLabelAbove: labelAbove, usesMap: usesMap, titleClear: titleClear, topFade: topFade,
                         bottomFade: bottomFade)
    }

    // MARK: Landscape

    private var landscape: some View {
        let plateWidth = pane.bleedTrailing
        let plateLayout = layout(
            textLeading: pane.leftPage.lowerBound, textTrailing: pane.leftPage.upperBound,
            routeInsets: PlateInsets(top: 92, leading: 44, bottom: 24, trailing: plateWidth - 411),
            titleClear: CGRect(x: -40, y: -40, width: pane.leftPage.lowerBound + 330 + 40,
                               height: 40 + pane.titleTop + 64 + 6))
        return ZStack(alignment: .topLeading) {
            if model.hasRoute {
                RoutePlate(model: model, layout: plateLayout)
                    .frame(width: plateWidth, height: pane.size.height)
                    .ignoresSafeArea(.container, edges: [.top, .bottom, .leading])
                titleBlock
                    .padding(.leading, pane.leftPage.lowerBound)
                    .padding(.top, pane.titleTop)
            } else {
                groundBand(width: plateWidth, height: Self.groundBand)
                    .frame(width: plateWidth, height: pane.size.height, alignment: .bottomLeading)
                    .ignoresSafeArea(.container, edges: [.bottom, .leading])
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                    heroBlock(size: pane.heroFigureSize)
                        .padding(.top, PaneGeometry.landscapeHeroTop - (pane.titleTop + 64))
                }
                .frame(width: pane.leftWidth, alignment: .topLeading)
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.top, pane.titleTop)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if model.hasRoute {
                        heroFigure(size: Self.plateHeroSize)
                        heroCaption.padding(.top, 8)
                        rows.padding(.top, 30)
                    } else {
                        rows.padding(.top, PaneGeometry.landscapeRowsTop - pane.titleTop)
                    }
                    zoneRows.padding(.top, 22)
                    Spacer(minLength: 24)
                    askCoach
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
            routeInsets: PlateInsets(top: 30, leading: 300, bottom: 24, trailing: pane.size.width - pane.leftPage.upperBound),
            labelAbove: true,
            titleClear: CGRect(x: -40, y: 40, width: pane.leftPage.lowerBound + 330 + 40, height: 84 + 64 + 6 - 40),
            // A shorter fade keeps the Maps logo, which sits where it begins,
            // at least 28 pt under the date's baseline (56 put it 5 pt under).
            bottomFade: 34)
        let lowerTop = pane.lowerPageTop ?? upper + 56
        return ScrollView {
            if model.hasRoute {
                ZStack(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 0) {
                        RoutePlate(model: model, layout: plateLayout)
                            .frame(width: pane.size.width, height: upper)
                        // The hero is top-aligned with the first row.
                        HStack(alignment: .top, spacing: PaneGeometry.columnGap) {
                            VStack(alignment: .leading, spacing: 0) {
                                heroFigure(size: Self.plateHeroSize)
                                heroCaption.padding(.top, 10)
                                askCoach.padding(.top, 36)
                            }
                            .frame(width: widthOne, alignment: .topLeading)
                            VStack(alignment: .leading, spacing: 0) {
                                rows
                                zoneRows.padding(.top, 26)
                            }
                            .frame(width: widthOne, alignment: .topLeading)
                        }
                        .padding(.leading, pane.leftPage.lowerBound)
                        .padding(.top, lowerTop - upper)
                        .padding(.bottom, 120)
                    }
                    titleBlock
                        .padding(.leading, pane.leftPage.lowerBound)
                        .padding(.top, 84)
                }
                .frame(width: pane.size.width, alignment: .topLeading)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        titleBlock
                        HStack(alignment: .lastTextBaseline, spacing: PaneGeometry.columnGap) {
                            heroFigure(size: Self.portraitHeroSize).frame(width: widthOne, alignment: .leading)
                            heroCaption.frame(width: widthOne, alignment: .leading)
                        }
                        .padding(.top, PaneGeometry.portraitHeroTop - (pane.titleTop + 64))
                        askCoach.padding(.top, 36)
                    }
                    .padding(.top, pane.titleTop)
                    HStack(alignment: .top, spacing: PaneGeometry.columnGap) {
                        rows.frame(width: widthOne, alignment: .topLeading)
                        zoneRows.frame(width: widthOne, alignment: .topLeading)
                    }
                    .padding(.top, max(24, lowerTop - 460))
                }
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.bottom, Self.groundBand - 20)
                .frame(width: pane.size.width, alignment: .topLeading)
                .frame(minHeight: pane.size.height, alignment: .topLeading)
                .background(alignment: .bottom) {
                    groundBand(width: pane.size.width, height: Self.groundBand)
                }
            }
        }
        .ignoresSafeArea(.container, edges: model.hasRoute ? [.top, .horizontal] : [.bottom, .horizontal])
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Folded

    private var folded: some View {
        let compact = pane.size.height < 700
        let routeHeight = max(300, pane.size.height - 318)
        let plateHeight = routeHeight + 36 + 95 + RoutePlateLayout.elevationBand + 36 + RoutePlateLayout.rulerHeight
        // The plate runs under the rail to the display's edge; the route stays
        // clear of it, and 12 pt inside the text edges.
        func plateLayout(bleed: CGFloat) -> RoutePlateLayout {
            layout(textLeading: pane.leftPage.lowerBound, textTrailing: pane.leftPage.upperBound,
                   routeInsets: PlateInsets(top: 28, leading: pane.leftPage.lowerBound + 12, bottom: 24,
                                            trailing: pane.size.width - pane.leftPage.upperBound + bleed + 12),
                   topFade: 40)
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                    heroFigure(size: model.hasRoute ? Self.foldedPlateHeroSize : pane.heroFigureSize)
                        .padding(.top, compact ? 4 : 10)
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
                    // A chart block at least 230 pt tall, the ground along its foot.
                    Color.clear
                        .frame(width: pane.size.width, height: Self.foldedChartBlock)
                        .background(alignment: .bottomLeading) {
                            GeometryReader { proxy in
                                groundBand(width: proxy.size.width, height: Self.groundBand)
                                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottomLeading)
                            }
                            .ignoresSafeArea(.container, edges: .horizontal)
                        }
                }
                VStack(alignment: .leading, spacing: 0) {
                    rows.padding(.top, 8)
                    zoneRows.padding(.top, 26)
                    askCoach.padding(.top, 34)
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

    private func heroFigure(size: CGFloat) -> some View {
        HeroFigureView(figure: model.hero.figure, unit: model.hero.unit, size: size)
    }

    private func heroBlock(size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: pane.pose == .folded ? 4 : 10) {
            heroFigure(size: size)
            heroCaption
        }
    }

    /// Pace ("13:57 /mi") is wider than the other pages' figures.
    static func figureColumn(_ pane: PaneGeometry?) -> CGFloat { 112 }

    private var heroCaption: some View {
        HeroCaptionView(lead: model.hero.lead, rest: model.hero.rest, quiet: model.hero.quiet)
            .frame(maxWidth: 356, alignment: .leading)
    }

    private var askCoach: some View {
        InkCapsule(title: model.askCoachTitle, action: onAskCoach)
            .accessibilityIdentifier("run-ask-coach")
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

    /// The landform of a session with no route, `height` tall at the foot of
    /// `width`: the heart-rate curve, else the sport's weeks, else nothing.
    @ViewBuilder
    private func groundBand(width: CGFloat, height: CGFloat) -> some View {
        let size = CGSize(width: width, height: height)
        if model.hasHeartRate {
            HeartRateGround(model: model, textLeading: pane.leftPage.lowerBound, textTrailing: pane.leftPage.upperBound,
                            size: size)
        } else if let ground = model.weekGround {
            WeekGroundView(ground: ground, pane: pane, size: size, textLeading: pane.leftPage.lowerBound,
                           textTrailing: pane.leftPage.upperBound)
        } else {
            Color.clear.frame(width: width, height: height)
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
                .typeRole(.rowLabel)
                .foregroundStyle(Theme.Palette.ink)
        }
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(zone.label), \(zone.minutes) minutes")
    }
}
