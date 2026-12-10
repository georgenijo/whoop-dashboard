import CoreGraphics
import Foundation
import UIKit

/// The vertical rhythm and column splits of Plans and a plan's detail, as pure
/// values so the poses can be checked without rendering.
enum PlansLayout {
    // MARK: Plans

    /// Landscape, where the right page's content starts. With saved plans the
    /// first row starts at the cap height of the sentence (`landscapeRowsTop`),
    /// with nothing reserved for a head that is not there. With none, the head
    /// ("No plans yet") is lifted 34 pt from `landscapeHeadTop` to sit beside
    /// the sentence; in a dense pane its capitals are set level with the
    /// sentence's (`landscapeSentenceCapTop`).
    static func landscapeRightTop(hasPlans: Bool, pane: PaneGeometry? = nil) -> CGFloat {
        let rowsTop = pane?.rowsTop ?? PaneGeometry.landscapeRowsTop
        if hasPlans { return rowsTop }
        guard let pane, pane.density == .dense else {
            return rowsTop - (PaneGeometry.landscapeRowsTop - (PaneGeometry.landscapeHeadTop - 34))
        }
        return (landscapeSentenceCapTop(pane) - headCapInset(pane.density)).rounded()
    }

    /// Landscape: the gap between the title and the sentence. The sentence's
    /// line box starts 9 pt above where a hero figure's would.
    static func landscapeSentenceGap(_ pane: PaneGeometry) -> CGFloat {
        pane.heroTop - (pane.titleTop + pane.titleBlockHeight) - 9
    }

    /// Landscape: y of the top of the sentence's capitals. Plans' title has no
    /// date line under it, so the sentence starts one title line (41 pt, 36
    /// dense) and the gap under the page's top.
    static func landscapeSentenceCapTop(_ pane: PaneGeometry) -> CGFloat {
        let title = Theme.TypeRole.pageTitle
        let titleLine = ((title.lineHeight ?? title.size) * title.designSize(pane.density) / title.size).rounded()
        let size = sentence(.landscape, density: pane.density).size
        let font = Theme.TypeRole.heroFigure(size: size).uiFont(pointSize: size)
        return pane.titleTop + titleLine + landscapeSentenceGap(pane) + font.ascender - font.capHeight
    }

    /// How far under its top the head's capitals start: half the role's extra
    /// leading, then the font's own room above a capital.
    static func headCapInset(_ density: Theme.Density) -> CGFloat {
        let role = Theme.TypeRole.heroCaption
        let size = role.designSize(density)
        let font = UIFont.systemFont(ofSize: size, weight: .semibold)
        let line = ((role.lineHeight ?? size) * size / role.size).rounded()
        return max(0, line - font.lineHeight) / 2 + font.ascender - font.capHeight
    }

    /// Portrait, where the capsule sits in the right column: the same slot as
    /// Today's, two and a half rows under the lower page's top.
    static func portraitActionsTop(_ pane: PaneGeometry) -> CGFloat {
        (pane.lowerPageTop ?? 507) + 2.5 * pane.rowMinHeight + 22
    }

    /// Portrait's empty state: the head and the first two rows on the left,
    /// the rest on the right above the capsule, so neither column is left empty
    /// and no row is clipped.
    static func buildOnSplit<T>(_ rows: [T]) -> (leading: [T], trailing: [T]) {
        (Array(rows.prefix(2)), Array(rows.dropFirst(2)))
    }

    /// The figure column of the build-on rows in portrait's narrow columns.
    static let compactFigureColumn: CGFloat = 80

    /// The sentence's point size and line height in a pose. A dense landscape
    /// pane sets it at the folded size, in step with the rest of its type.
    static func sentence(_ pose: PaneGeometry.Pose, density: Theme.Density = .standard) -> (size: CGFloat, line: CGFloat) {
        switch pose {
        case .landscape: return density == .dense ? (48, 52) : (56, 60)
        case .portrait: return (64, 68)
        case .folded: return (48, 52)
        }
    }

    /// Portrait's sentence and caption are centered between the title and
    /// 40 pt above the fold band, so the upper page is populated, not crammed
    /// into its first 200 pt. This is the height of that region.
    static func portraitHeroRegion(_ pane: PaneGeometry) -> CGFloat {
        let top = pane.titleTop + pane.titleBlockHeight
        let bottom = (pane.upperPageBottom ?? 451) - 40
        return max(0, bottom - top)
    }

    /// The folded column ends this far above the highest the ridge can reach.
    static let foldedRidgeClearance: CGFloat = Theme.Spacing.md

    /// Height of the folded column's window: down to `foldedRidgeClearance`
    /// above the ridge, or, on a page with no recovery reading and so no
    /// ground, down to the same distance above the bar or the display's edge.
    /// Budgeting against a ridge that is not drawn dropped a row of evidence
    /// and left the lower third of the page empty.
    static func foldedWindow(_ pane: PaneGeometry, hasGround: Bool) -> CGFloat {
        let floor = hasGround ? LandformShape.Layout.ridgeTop(pane) : pane.size.height - pane.bottomBar
        return max(0, floor - foldedRidgeClearance)
    }

    /// The least height of the folded page's scroll content. A column that
    /// ends below the window (`columnBottom` past `window`, less the cut's
    /// fade) is given scroll room to lift its end above the window even with
    /// the ground still in place; one that ends above it needs none, and
    /// without a ground (`window` infinite) nothing is cut.
    static func foldedMinContentHeight(_ pane: PaneGeometry, columnBottom: CGFloat, window: CGFloat,
                                       fade: CGFloat) -> CGFloat {
        guard window.isFinite else { return 0 }
        let overflow = columnBottom + fade - window
        return overflow > 0 ? pane.size.height + overflow : 0
    }

    /// How many rows of evidence the folded first screen may carry, most
    /// first: two, then one. The screen takes the first count whose column,
    /// capsule and link included, fits whole above the ridge. A display's
    /// height does not decide it: a phone's tab bar lifts the ground, and two
    /// rows there ran the link's line into the window's edge.
    static func foldedBuildOnCounts(available: Int) -> [Int] {
        available >= 2 ? [2, 1] : (available == 1 ? [1] : [0])
    }

    // MARK: Plan detail

    /// Landscape: the right page's head sits level with "Why this plan".
    static let detailLandscapeHeadTop: CGFloat = 116
    /// Landscape: the gap between the end of the left header and the first session.
    static let detailLandscapeSessionGap: CGFloat = 32

    /// Portrait sets a session's exercises two abreast, in order across each
    /// line and then down. The lower page holds a line or two above the
    /// capsule, so what waits below the window is the end of the session,
    /// never the second half of each column.
    static func exerciseLines<T>(_ items: [T]) -> [[T]] {
        stride(from: 0, to: items.count, by: 2).map { Array(items[$0..<min($0 + 2, items.count)]) }
    }

    /// Portrait: how `count` sessions are set in an upper page with
    /// `available` points for them, in rows `rowHeight` tall at least.
    ///
    /// - When they fit 8 pt apart, they are spread to fill the page instead of
    ///   stopping a third of the way down: up to 28 pt apart.
    /// - When they only fit closer, the rows themselves are set closer, down
    ///   to `compactSessionRow`, so the whole plan is still read at a glance.
    ///   Under a navigation bar the page is 120 pt shorter than the spec's,
    ///   and a six-session plan showed four sessions over an empty band.
    /// - Past that the list scrolls, in rows sized so the page ends a little
    ///   over halfway down one (`sessionPeek`): its name shows and fades out
    ///   at the fold, which says there is more. Whole rows ending exactly at
    ///   the fold looked like the whole plan.
    static func sessionRhythm(count: Int, available: CGFloat, rowHeight: CGFloat) -> (row: CGFloat, spacing: CGFloat) {
        guard count > 0, available > 0 else { return (rowHeight, 0) }
        let rows = CGFloat(count)
        let gaps = max(1, rows - 1)
        if rows * rowHeight + (rows - 1) * 8 <= available {
            return (rowHeight, min(28, (available - rows * rowHeight) / gaps))
        }
        if rows * compactSessionRow <= available { return ((available / rows).rounded(.down), 0) }
        var whole = max(1, (available / rowHeight).rounded(.down))
        if available / (whole + sessionPeek) < compactSessionRow { whole = max(1, whole - 1) }
        return ((available / (whole + sessionPeek)).rounded(.down), 0)
    }
    /// How much of the next session shows at the foot of a list that scrolls.
    static let sessionPeek: CGFloat = 0.6
    /// The least a session's row may be tall: a label and its note, and a
    /// tap target.
    static let compactSessionRow: CGFloat = 48

    /// Portrait's capsule slot on a plan page. It is bottom-aligned, 32 pt
    /// above the pane bottom; a page with ground keeps it above the ridge,
    /// which rises 112 pt from the bottom.
    static func detailActionsTop(_ pane: PaneGeometry, hasGround: Bool) -> CGFloat {
        let pinned = pane.capsuleTop
        guard hasGround else { return pinned }
        return min(pinned, pane.size.height - detailGroundBand(pane) - 20 - PaneGeometry.actionsHeight)
    }

    /// Thickness of a plan page's ground at its highest point.
    static let groundBand: CGFloat = 112
    /// A plan page's ground stands this far under its figures' centers.
    static let detailGroundFloor: CGFloat = 47
    /// A plan page's figures are centered this far above the pane's bottom.
    static let detailLabelCenter: CGFloat = 19.5

    /// Whether a bar covers the foot of the plan page's ground (the inner
    /// display held portrait, under the tab bar).
    private static func isBarred(_ pane: PaneGeometry) -> Bool { pane.pose == .portrait && pane.groundLift > 0 }

    /// Where the plan page's figures are centered, before the pane's own
    /// lift (`LandformShape.Layout.labelLift`). Under a bar they take the
    /// place every ground's foot labels have, so the lift sets their foot
    /// 8 pt above the bar. Kept at 19.5 they stood half under its glass.
    static func detailLabelCenter(_ pane: PaneGeometry) -> CGFloat {
        isBarred(pane) ? LandformShape.Layout.labelTop - detailLabelHalfHeight : detailLabelCenter
    }
    /// Half a foot label's line: its top is 45 pt above the frame's bottom
    /// and its foot 29.
    static let detailLabelHalfHeight: CGFloat = (LandformShape.Layout.labelTop - PaneGeometry.groundLabelFoot) / 2

    /// The foot of the plan page's ground. Under a bar it rises to stay under
    /// the lifted figures, so they are read on the fill.
    static func detailGroundFloor(_ pane: PaneGeometry) -> CGFloat {
        guard isBarred(pane) else { return detailGroundFloor }
        return max(detailGroundFloor, LandformShape.Layout.labelTop + pane.groundLift + Theme.Spacing.xs)
    }

    /// The top of the plan page's ground. Under a bar the ridge keeps the
    /// least relief a portrait ground may have over its raised foot, and the
    /// capsule above it most of its room.
    static func detailGroundBand(_ pane: PaneGeometry) -> CGFloat {
        guard isBarred(pane) else { return groundBand }
        return max(groundBand, detailGroundFloor(pane) + LandformShape.Layout.portraitMinimumRelief)
    }
}

/// What a plan with no running series stands on: its own week, as the effort
/// each day asks for. The server has no weekly series for lifting or mobility,
/// so the ground is the plan's days, never a made-up history.
enum PlanEffort {
    struct Built: Equatable {
        /// One value per day of the plan, in order: rest 0 up to hard 3.
        var values: [Double]
        var caption: String
    }

    static func level(_ intensity: WorkoutPlan.Intensity) -> Double {
        switch intensity {
        case .hard: return 3
        case .moderate: return 2
        case .reduced: return 1
        case .rest, .unknown: return 0
        }
    }

    /// Nil when the plan has too few days for a landform, or no effort varies.
    static func build(plan: WorkoutPlan) -> Built? {
        let values = plan.plan.days.map { level($0.intensity) }
        guard values.count >= LandformShape.minimumSamples, Set(values).count > 1 else { return nil }
        return Built(values: values, caption: "Effort, day by day")
    }
}
