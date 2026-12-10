import SwiftUI
import UIKit
import XCTest
@testable import Coach

/// The run detail's plate: it lays out from its own size however far the
/// screen is displaced (the back swipe), and its map dissolves instead of
/// stopping on a gray slab.
@MainActor
final class RunPlateTests: XCTestCase {
    private let en = Locale(identifier: "en_US")
    /// The fold, in window coordinates: the Duo's inner display, held landscape.
    private let windowHinge: ClosedRange<CGFloat> = 455 ... 495
    private let width: CGFloat = 867

    /// The fold as a container displaced `dx` to the right reports it: the
    /// region's frame in the container's own coordinates.
    private func regions(displacedBy dx: CGFloat) -> [CGRect] {
        [CGRect(x: windowHinge.lowerBound - dx, y: 0, width: windowHinge.upperBound - windowHinge.lowerBound, height: 670)]
    }

    // MARK: Fix 3: the back swipe

    func testTheFoldDoesNotMoveWithTheContainersOffset() {
        for dx: CGFloat in [0, 1, 120, 433, 600, 867] {
            XCTAssertEqual(FoldGeometry.hinge(regions: regions(displacedBy: dx), width: width, originX: dx), windowHinge,
                           "offset \(dx): the fold stays where it is when the screen rests")
        }
    }

    func testTheOldMeasurementShrankThePageWithTheOffset() {
        // What the layout did before: the region in the container's own space, no compensation.
        let slid = FoldGeometry.hinge(regions: regions(displacedBy: 300), width: width)
        XCTAssertEqual(slid, 155 ... 195)
        let pane = PaneGeometry.resolve(size: CGSize(width: width, height: 670), hinge: slid, isRegular: true)
        XCTAssertLessThan(pane.bleedTrailing, 200, "the plate squeezed to a strip as the view slid")
    }

    func testPlateWidthIsTheSameAtEveryOffset() {
        let rest = PaneGeometry.resolve(size: CGSize(width: width, height: 670), hinge: windowHinge, isRegular: true)
        XCTAssertEqual(rest.bleedTrailing, 455)
        for dx: CGFloat in [0, 50, 300, 700, 867] {
            let hinge = FoldGeometry.hinge(regions: regions(displacedBy: dx), width: width, originX: dx)
            let pane = PaneGeometry.resolve(size: CGSize(width: width, height: 670), hinge: hinge, isRegular: true)
            XCTAssertEqual(pane, rest, "offset \(dx): the same pane")
            XCTAssertEqual(pane.bleedTrailing, rest.bleedTrailing, "offset \(dx): the plate keeps its width")
            XCTAssertEqual(pane.leftWidth, 399)
        }
    }

    func testAFoldOutsideTheContainerIsStillIgnoredAtRest() {
        let beyond = [CGRect(x: 900, y: 0, width: 40, height: 670)]
        XCTAssertNil(FoldGeometry.hinge(regions: beyond, width: width))
        XCTAssertNil(FoldGeometry.hinge(regions: [CGRect(x: 100, y: 0, width: 600, height: 40)], width: width),
                     "a horizontal band is not a vertical fold")
    }

    // MARK: Fix 2: the map's fade

    func testTheFadeIsSmoothstepNotARamp() {
        XCTAssertEqual(RoutePlateLayout.eased(0), 0)
        XCTAssertEqual(RoutePlateLayout.eased(1), 1)
        XCTAssertEqual(RoutePlateLayout.eased(0.5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(RoutePlateLayout.eased(-3), 0)
        XCTAssertEqual(RoutePlateLayout.eased(7), 1)
        XCTAssertLessThan(RoutePlateLayout.eased(0.1), 0.05, "it leaves 1 slowly: a linear ramp would be 0.1")
        XCTAssertGreaterThan(RoutePlateLayout.eased(0.9), 0.95, "and arrives slowly")
    }

    func testFadeStopsRunFromOpaqueToClearInOrder() {
        let stops = RoutePlateLayout.fadeOutStops(from: 0.6, to: 1)
        XCTAssertEqual(stops.first?.location, 0.6)
        XCTAssertEqual(stops.last?.location ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(stops.map(\.location), stops.map(\.location).sorted())
        XCTAssertGreaterThan(stops.count, 8, "an eased fade needs several stops")
        let opacities = stops.map { UIColor($0.color).cgColor.alpha }
        XCTAssertEqual(opacities.first ?? 0, 1, accuracy: 1e-6)
        XCTAssertEqual(opacities.last ?? 1, 0, accuracy: 1e-6)
        XCTAssertEqual(opacities, opacities.sorted(by: >), "it only ever gets clearer")
        let rising = RoutePlateLayout.fadeOutStops(from: 0.6, to: 1, rising: true).map { UIColor($0.color).cgColor.alpha }
        XCTAssertEqual(rising.first ?? 1, 0, accuracy: 1e-6)
        XCTAssertEqual(rising.last ?? 0, 1, accuracy: 1e-6)
    }

    func testTheFadeIsLongButNeverMostOfTheMap() {
        let layout = RoutePlateLayout(routeInsets: PlateInsets(top: 0, leading: 0, bottom: 0, trailing: 0),
                                      textLeading: 32, textTrailing: 431)
        XCTAssertEqual(layout.bottomFade, 150, "140 to 180 pt")
        XCTAssertEqual(layout.bottomFade(forMapHeight: 450), 150)
        XCTAssertEqual(layout.bottomFade(forMapHeight: 230), 92, "a short map keeps 60% opaque")
        XCTAssertEqual(layout.bottomFade(forMapHeight: 0), 0.4, accuracy: 1e-9)
    }

    func testInDarkModeThePlateSitsNearTheCanvas() throws {
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        func luminance(_ color: Color) -> CGFloat {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(color).resolvedColor(with: dark).getRed(&r, green: &g, blue: &b, alpha: &a)
            return 0.2126 * r + 0.7152 * g + 0.0722 * b
        }
        let lift = luminance(Theme.Palette.plate) - luminance(Theme.Palette.canvas)
        XCTAssertGreaterThan(lift, 0, "the elevation edge still reads")
        XCTAssertLessThan(lift, 0.04, "a breath above the canvas: no gray slab under the charts")
        XCTAssertGreaterThan(luminance(Theme.Palette.ground), luminance(Theme.Palette.plate) + 0.03,
                             "ground stays a clear step above it for the landforms")
        let light = UITraitCollection(userInterfaceStyle: .light)
        XCTAssertEqual(UIColor(Theme.Palette.plate).resolvedColor(with: light), UIColor(Theme.Palette.ground).resolvedColor(with: light))
    }

    // MARK: Renders

    private struct Pose {
        var name: String
        var window: CGSize
        var rightInset: CGFloat
        var hinge: ClosedRange<CGFloat>?
        var band: ClosedRange<CGFloat>?
        var regular: Bool
    }

    private let land = Pose(name: "land", window: CGSize(width: 952, height: 670), rightInset: 85, hinge: 455 ... 495, band: nil, regular: true)
    private let port = Pose(name: "port", window: CGSize(width: 662, height: 941), rightInset: 0, hinge: nil, band: 451 ... 491, regular: true)
    private let outer = Pose(name: "outer", window: CGSize(width: 458, height: 667), rightInset: 72, hinge: nil, band: nil, regular: false)

    private func outputDirectory() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["COACH_SHOT_DIR"] else {
            throw XCTSkip("COACH_SHOT_DIR not set")
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func model(route: Bool = true, onLand: Bool = false) throws -> RunDetailModel {
        let workout = try ActivityFixtures.workout(route: route, onLand: onLand, id: "run-a")
        let payload = ActivityFixtures.payload()
        return RunDetailBuilder.build(workout, context: .init(
            units: ActivityFixtures.units, locale: en, records: payload.records,
            today: CalendarDay(key: ActivityFixtures.today), weeks: payload.weeks,
            runDistanceByWeek: payload.runDistanceByWeek, dayStrain: 17.6))
    }

    /// The screen as `RunDetailView` builds it, its fold measured the way the
    /// view measures it, `offset` points to the right of rest.
    private func screen(_ pose: Pose, map: Bool, offset: CGFloat = 0, route: Bool = true) throws -> some View {
        let model = try model(route: route, onLand: map)
        return GeometryReader { viewport in
            let hinge = pose.hinge.map { hinge in
                FoldGeometry.hinge(regions: [CGRect(x: hinge.lowerBound - offset, y: 0, width: hinge.upperBound - hinge.lowerBound,
                                                    height: viewport.size.height)],
                                   width: viewport.size.width, originX: offset)
            } ?? nil
            let pane = PaneGeometry.resolve(size: viewport.size, hinge: hinge, band: pose.band, isRegular: pose.regular)
            RunDetailScreen(model: model, pane: pane, usesMap: map)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .environment(\.horizontalSizeClass, pose.regular ? .regular : .compact)
        .background(Theme.Palette.canvas)
        .offset(x: offset)
    }

    private func render<V: View>(_ view: V, pose: Pose, dark: Bool, settle: TimeInterval = 1.4, name: String) throws {
        let directory = try outputDirectory()
        let host = UIHostingController(rootView: ZStack(alignment: .topLeading) {
            Theme.Palette.canvas
            view
                .safeAreaInset(edge: .trailing, spacing: 0) { Color.clear.frame(width: pose.rightInset) }
        }
        .environment(\.colorScheme, dark ? .dark : .light)
        .ignoresSafeArea())
        host.overrideUserInterfaceStyle = dark ? .dark : .light
        let window = UIWindow(frame: CGRect(origin: .zero, size: pose.window))
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(settle))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: pose.window, format: format).image { _ in
            host.view.drawHierarchy(in: CGRect(origin: .zero, size: pose.window), afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: directory.appendingPathComponent("\(name).png"))
        window.isHidden = true
    }

    /// The plate on the plain ground, then on the real map (tiles need the network).
    func testRenderPlate() throws {
        _ = try outputDirectory()
        for pose in [land, port, outer] {
            for dark in [false, true] {
                let suffix = "\(pose.name)\(dark ? "-dark" : "")"
                try render(try screen(pose, map: false), pose: pose, dark: dark, name: "plate-\(suffix)")
                try render(try screen(pose, map: true), pose: pose, dark: dark, settle: 6, name: "plate-map-\(suffix)")
            }
        }
    }

    /// Fix 3: the same landscape screen, displaced as it is mid back-swipe.
    func testRenderMidBackSwipe() throws {
        _ = try outputDirectory()
        for dark in [false, true] {
            for offset: CGFloat in [0, 300, 600] {
                try render(try screen(land, map: false, offset: offset), pose: land, dark: dark,
                           name: "swipe-\(Int(offset))\(dark ? "-dark" : "")")
            }
        }
        try render(try screen(land, map: false, offset: 300, route: false), pose: land, dark: false, name: "swipe-noroute-300")
    }
}
