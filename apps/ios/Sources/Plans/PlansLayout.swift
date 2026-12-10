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

    /// More than two exercises are split over portrait's two columns, the
    /// leading one taking the extra.
    static func exerciseSplit<T>(_ items: [T]) -> (leading: [T], trailing: [T]) {
        guard items.count > 2 else { return (items, []) }
        let lead = (items.count + 1) / 2
        return (Array(items.prefix(lead)), Array(items.dropFirst(lead)))
    }

    /// Portrait: the space between session rows, so the list fills the upper
    /// page instead of stopping a third of the way down. 8 pt at least, 28 at most.
    static func sessionSpacing(count: Int, pane: PaneGeometry) -> CGFloat {
        guard count > 0 else { return 0 }
        let available = (pane.upperPageBottom ?? 451) - 24 - pane.titleTop
        let free = available - CGFloat(count) * pane.rowMinHeight
        return min(28, max(8, free / CGFloat(count)))
    }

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

    /// The plan page's ground in a pane. Under a bar over the pane's foot
    /// (the inner display held portrait) its figures are lifted clear of the
    /// bar, so its foot rises to stay under them and its top by half as much:
    /// the ridge keeps some relief and the capsule above it most of its room.
    static func detailGroundBand(_ pane: PaneGeometry) -> CGFloat {
        groundBand + (pane.pose == .portrait ? pane.groundLift / 2 : 0)
    }

    static func detailGroundFloor(_ pane: PaneGeometry) -> CGFloat {
        guard pane.pose == .portrait, pane.groundLift > 0 else { return detailGroundFloor }
        return max(detailGroundFloor, detailLabelCenter + pane.groundLift + Theme.Spacing.md)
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
