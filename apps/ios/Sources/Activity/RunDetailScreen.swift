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
/// Folded, that ground is fixed to the bottom of the display and sinks away as
/// the page scrolls, as Today's does; portrait keeps the whole upper page for
/// the title and the hero and starts both lower columns under the fold band.
struct RunDetailScreen: View {
    let model: RunDetailModel
    let pane: PaneGeometry
    var usesMap = true
    var onAskCoach: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.drawsPageTitle) private var drawsPageTitle
    /// How far the folded page with no route is scrolled; its ground sinks away with it.
    @State private var foldedScroll: CGFloat = 0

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
    /// Folded, the map dissolves into the plate over this many points.
    static let foldedBottomFade: CGFloat = 48
    /// Folded with no route, the ground along the bottom of the display is this tall.
    static let foldedGroundBand: CGFloat = 190
    /// Landscape's ground band: in a dense pane it stands as tall as the
    /// other pages' grounds, in the room the smaller type gave back.
    private var landscapeGroundBand: CGFloat {
        pane.density == .dense ? LandformShape.Layout.pane(pane, frame: pane.size).band : Self.groundBand
    }
    /// Folded's ground band, lifted with its heart-rate line clear of a bottom bar.
    private var foldedBand: CGFloat { Self.foldedGroundBand + pane.groundLift }
    /// Folded with no route, this many rows stand on the first screen, above the ground.
    static let foldedFirstRows = 3
    /// Folded with no route, the page can always scroll this far, so the ground sinks clear of the capsule.
    static let foldedScrollRoom: CGFloat = 80
    /// Portrait with no plate: the distance beside its sentence, scaled to the figure.
    /// 168 pt for three characters or fewer ("1.2"), 144 for four ("5.20"), else 112.
    nonisolated static func portraitHeroSize(figure: String) -> CGFloat {
        switch figure.count {
        case ...3: return 168
        case 4: return 144
        default: return 112
        }
    }
    /// Portrait with no plate: the capsule's top sits this far under the rows' top
    /// (y 655 under rows that start at y 514).
    static let portraitCapsuleOffset: CGFloat = 141
    /// A zone line's height.
    static let zoneLineHeight: CGFloat = 30

    private func layout(textLeading: CGFloat, textTrailing: CGFloat, routeInsets: PlateInsets,
                        titleClear: CGRect? = nil, topFade: CGFloat = 0,
                        bottomFade: CGFloat = 150) -> RoutePlateLayout {
        RoutePlateLayout(routeInsets: routeInsets, textLeading: textLeading, textTrailing: textTrailing,
                         usesMap: usesMap, titleClear: titleClear, topFade: topFade,
                         bottomFade: bottomFade)
    }

    // MARK: Landscape

    private var landscape: some View {
        let followsRows = pane.density == .dense && !model.hasRoute
        let plateWidth = pane.bleedTrailing
        let plateLayout = layout(
            textLeading: pane.leftPage.lowerBound, textTrailing: pane.leftPage.upperBound,
            routeInsets: PlateInsets(top: 92, leading: 44, bottom: 24, trailing: plateWidth - 411),
            titleClear: CGRect(x: -40, y: -40, width: pane.leftPage.lowerBound + 330 + 40,
                               height: 40 + pane.titleTop + pane.titleBlockHeight + 6))
        return ZStack(alignment: .topLeading) {
            if model.hasRoute {
                RoutePlate(model: model, layout: plateLayout)
                    .frame(width: plateWidth, height: pane.size.height)
                    .ignoresSafeArea(.container, edges: [.top, .bottom, .leading])
                titleBlock
                    .padding(.leading, pane.leftPage.lowerBound)
                    .padding(.top, pane.titleTop)
            } else {
                groundBand(width: plateWidth, height: landscapeGroundBand)
                    .frame(width: plateWidth, height: pane.size.height, alignment: .bottomLeading)
                    .ignoresSafeArea(.container, edges: [.bottom, .leading])
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                    heroBlock(size: pageHeroSize)
                        .padding(.top, pane.heroTop - (pane.titleTop + pane.titleBlockHeight))
                }
                .frame(width: pane.leftWidth, alignment: .topLeading)
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.top, pane.titleTop)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if model.hasRoute {
                        heroFigure(size: Self.plateHeroSize)
                        heroCaption.padding(.top, Theme.Spacing.xs)
                        rows.padding(.top, Theme.Spacing.xxl)
                    } else {
                        rows.padding(.top, pane.rowsTop - pane.titleTop)
                    }
                    zoneRows.padding(.top, Theme.Spacing.xl)
                    // The capsule rests in its slot at the foot of the page; in
                    // a dense pane it follows the rows (`PaneGeometry.capsuleTop(underRowsEndingAt:)`).
                    Spacer(minLength: followsRows ? Theme.Spacing.xxl : Theme.Spacing.xl)
                        .frame(maxHeight: followsRows ? Theme.Spacing.xxl : .infinity)
                    askCoach
                }
                .padding(.top, pane.titleTop)
                // With no plate the capsule takes the slot every page reserves
                // (top at `pane.capsuleTop`, y 556 of 670), the link line's room under it.
                .padding(.bottom, model.hasRoute ? PaneGeometry.capsuleBottomInset
                                                 : pane.size.height - pane.capsuleTop - 50)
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
                                heroCaption.padding(.top, Theme.Spacing.xs)
                                askCoach.padding(.top, Theme.Spacing.xxl)
                            }
                            .frame(width: widthOne, alignment: .topLeading)
                            VStack(alignment: .leading, spacing: 0) {
                                rows
                                zoneRows.padding(.top, Theme.Spacing.xl)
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
                // The upper page holds the title and the hero beside its sentence,
                // all above the fold band. The lower page starts 23 pt under the
                // band: the rows on the left, the zones and the capsule on the right.
                let rowsTop = (pane.band?.upperBound ?? 491) + 23
                let zonesHeight = CGFloat(model.zones.count) * Self.zoneLineHeight
                let top = pane.contentTop(drawsTitle: drawsPageTitle)
                let heroTop = pane.portraitHeroTop(drawsTitle: drawsPageTitle)
                ZStack(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 0) {
                        titleBlock.frame(minHeight: heroTop - top, alignment: .topLeading)
                        HStack(alignment: .lastTextBaseline, spacing: PaneGeometry.columnGap) {
                            heroFigure(size: Self.portraitHeroSize(figure: model.hero.figure)).fixedSize()
                            heroCaption.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .frame(width: pane.leftWidth, alignment: .topLeading)
                    .padding(.top, top)
                    HStack(alignment: .top, spacing: PaneGeometry.columnGap) {
                        rows.frame(width: widthOne, alignment: .topLeading)
                        VStack(alignment: .leading, spacing: 0) {
                            zoneRows
                            askCoach.padding(.top, max(28, Self.portraitCapsuleOffset - zonesHeight))
                        }
                        .frame(width: widthOne, alignment: .topLeading)
                    }
                    .padding(.top, rowsTop)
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

    /// At accessibility text sizes nothing is pinned: the ground is left out
    /// and the page is one scroll.
    private var pinsGround: Bool { !dynamicTypeSize.isAccessibilitySize }

    private var folded: some View {
        Group {
            if model.hasRoute { foldedRoute } else { foldedGround }
        }
    }

    /// Title, distance and sentence, then the plate, then the rows. The plate
    /// is cut to the route's own height: 24 pt of ground above it and 28 to the
    /// heart-rate chart, so the whole chart is on the first screen.
    private var foldedRoute: some View {
        let compact = pane.size.height < 700
        let tallest = max(300, pane.size.height - 318) - 28
        // What the route needs across the text width (the map keeps 12 pt inside each edge).
        let routeFit = RouteProjection.fittedHeight(points: model.route, width: pane.leftWidth - 24, maxHeight: tallest)
        let plateHeight = RoutePlateLayout.foldedPlateHeight(routeFit: routeFit)
        // The plate runs under the rail to the display's edge; the route stays
        // clear of it, and 12 pt inside the text edges.
        func plateLayout(bleed: CGFloat) -> RoutePlateLayout {
            layout(textLeading: pane.leftPage.lowerBound, textTrailing: pane.leftPage.upperBound,
                   routeInsets: PlateInsets(top: RoutePlateLayout.foldedRouteTop, leading: pane.leftPage.lowerBound + 12,
                                            bottom: RoutePlateLayout.foldedRouteBottom,
                                            trailing: pane.size.width - pane.leftPage.upperBound + bleed + 12),
                   topFade: RoutePlateLayout.foldedRouteTop,
                   // The route spans the text width here, so above a long
                   // fade the Maps mark stood halfway up the plate under the
                   // route's line. A short fade rests it in the plate's
                   // bottom corner, as portrait's does.
                   bottomFade: Self.foldedBottomFade)
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                    heroFigure(size: Self.foldedPlateHeroSize)
                        .padding(.top, compact ? Theme.Spacing.xxs : Theme.Spacing.xs)
                    heroCaption.padding(.top, Theme.Spacing.xxs)
                }
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
                .padding(.top, pane.foldedContentTop(drawsTitle: drawsPageTitle))
                .padding(.bottom, Theme.Spacing.xl)
                Color.clear
                    .frame(width: pane.size.width, height: plateHeight)
                    .background(alignment: .topLeading) {
                        GeometryReader { proxy in
                            RoutePlate(model: model,
                                       layout: plateLayout(bleed: max(0, proxy.size.width - pane.size.width)))
                        }
                        .ignoresSafeArea(.container, edges: .horizontal)
                    }
                VStack(alignment: .leading, spacing: 0) {
                    rows.padding(.top, Theme.Spacing.xs)
                    zoneRows.padding(.top, Theme.Spacing.xl)
                    askCoach.padding(.top, Theme.Spacing.xxl)
                }
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
                .padding(.bottom, pane.scrollEndInset)
            }
            .frame(width: pane.size.width, alignment: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// A session with no route, as Today's first screen is built: title,
    /// distance, sentence and the first three rows, with the heart-rate ground
    /// fixed to the bottom of the display. Scrolling sinks the ground away three
    /// times as fast as the page moves, and what lies below (the zones, the
    /// capsule) is clipped just above it, so no band of ground ever sits between
    /// two groups of rows.
    private var foldedGround: some View {
        let compact = pane.size.height < 700
        let ridgeTop = pane.size.height - foldedBand
        let scrolled = max(foldedScroll, 0)
        let sunk = min(scrolled * 3, pane.size.height)
        let first = Array(model.rows.prefix(Self.foldedFirstRows))
        let rest = Array(model.rows.dropFirst(Self.foldedFirstRows))
        return ZStack(alignment: .topLeading) {
            if pinsGround {
                GeometryReader { proxy in
                    groundBand(width: proxy.size.width, height: foldedBand)
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottomLeading)
                }
                .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
                .allowsHitTesting(false)
                .offset(y: sunk)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        titleBlock
                        heroFigure(size: pageHeroSize)
                            .padding(.top, compact ? Theme.Spacing.xxs : Theme.Spacing.xs)
                        heroCaption.padding(.top, Theme.Spacing.xxs)
                    }
                    rowList(first).padding(.top, Theme.Spacing.xl)
                    // Below the first screen: clipped above the ground, in the
                    // page's own coordinates (the page has scrolled by
                    // `scrolled`, the ground has sunk by `sunk`).
                    VStack(alignment: .leading, spacing: 0) {
                        rowList(rest)
                        zoneRows.padding(.top, Theme.Spacing.xl)
                        askCoach.padding(.top, Theme.Spacing.xxl)
                    }
                    .mask {
                        GeometryReader { proxy in
                            let top = proxy.frame(in: .named(Self.foldedContent)).minY
                            Rectangle()
                                .frame(width: proxy.size.width,
                                       height: pinsGround ? max(0, ridgeTop - 12 + sunk + scrolled - top) : proxy.size.height)
                        }
                    }
                    // Not a sliver of a row over the ground on the first screen.
                    .opacity(pinsGround ? min(1, scrolled / 24) : 1)
                    .allowsHitTesting(!pinsGround || scrolled > 8)
                }
                .padding(.leading, pane.leftPage.lowerBound)
                .padding(.trailing, pane.size.width - pane.leftPage.upperBound)
                .padding(.top, pane.foldedContentTop(drawsTitle: drawsPageTitle))
                .padding(.bottom, pane.scrollEndInset)
                .frame(width: pane.size.width, alignment: .topLeading)
                // Always enough to scroll for the ground to sink clear of the capsule.
                .frame(minHeight: pinsGround ? pane.size.height + Self.foldedScrollRoom : 0, alignment: .topLeading)
                .coordinateSpace(name: Self.foldedContent)
                .background(alignment: .top) {
                    GeometryReader { proxy in
                        Color.clear.preference(key: RunFoldedScrollKey.self,
                                               value: -proxy.frame(in: .named(Self.foldedViewport)).minY)
                    }
                }
            }
            .coordinateSpace(name: Self.foldedViewport)
            .runTrackingScrollOffset($foldedScroll)
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private static let foldedContent = "runFoldedContent"
    private static let foldedViewport = "runFolded"

    // MARK: Pieces

    private var titleBlock: some View {
        PageTitleView(title: model.title, subtitle: model.dateLine)
    }

    /// The hero of a page with no plate: the pane's size, stepped down for a
    /// distance too long for the text column with its unit ("16.15 mi").
    private var pageHeroSize: CGFloat {
        PaneGeometry.fittedHeroSize(figure: model.hero.figure, unit: model.hero.unit, size: pane.heroFigureSize,
                                    width: pane.leftWidth)
    }

    private func heroFigure(size: CGFloat) -> some View {
        HeroFigureView(figure: model.hero.figure, unit: model.hero.unit, size: size)
    }

    private func heroBlock(size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: pane.heroCaptionGap) {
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

    private var rows: some View { rowList(model.rows) }

    private func rowList(_ list: [RunDetailModel.Row]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(list) { row in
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
                            size: size, floor: HeartRateGround.floor + (pane.pose == .folded ? pane.groundLift : 0),
                            trailingEase: LandformShape.Layout.trailingEase(pane, frame: size, from: pane.leftPage.upperBound))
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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    static let swatchWidth: CGFloat = 20
    static let swatchGap: CGFloat = Theme.Spacing.sm

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(zone.minutes)")
                    .font(.system(size: MarginRow.scaled(22, dynamicTypeSize), weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.Palette.ink)
                Text("min")
                    .typeRole(.rowUnit)
                    .foregroundStyle(Theme.Palette.ink2)
            }
            // The swatch ends the figure column, so the zone's name starts on
            // the same edge as the labels of the rows above it.
            .frame(width: RunDetailScreen.figureColumn(pane) - Self.swatchWidth - Self.swatchGap, alignment: .leading)
            Capsule()
                .fill(HeartRateZones.color(zone.zone))
                .frame(width: Self.swatchWidth, height: 5)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 6 }
                .padding(.trailing, Self.swatchGap)
            Text(zone.label)
                .typeRole(.rowLabel)
                .foregroundStyle(Theme.Palette.ink)
        }
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(zone.label), \(zone.minutes) minutes")
    }
}

private extension View {
    /// Keeps `offset` at how far this scroll view is scrolled: the scroll
    /// geometry on iOS 18, a geometry reader in the content before that.
    @ViewBuilder
    func runTrackingScrollOffset(_ offset: Binding<CGFloat>) -> some View {
        if #available(iOS 18, *) {
            onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, new in
                offset.wrappedValue = new
            }
        } else {
            onPreferenceChange(RunFoldedScrollKey.self) { offset.wrappedValue = $0 }
        }
    }
}

private struct RunFoldedScrollKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
