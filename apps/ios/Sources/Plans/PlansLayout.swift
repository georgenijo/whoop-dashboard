import CoreGraphics
import Foundation

/// The vertical rhythm and column splits of Plans and a plan's detail, as pure
/// values so the poses can be checked without rendering.
enum PlansLayout {
    // MARK: Plans

    /// Landscape, where the right page's content starts. With saved plans the
    /// first row starts at the cap height of the sentence (`landscapeRowsTop`),
    /// with nothing reserved for a head that is not there. With none, the head
    /// ("No plans yet") is lifted 34 pt from `landscapeHeadTop` to sit level
    /// with the sentence.
    static func landscapeRightTop(hasPlans: Bool) -> CGFloat {
        hasPlans ? PaneGeometry.landscapeRowsTop : PaneGeometry.landscapeHeadTop - 34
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

    /// The sentence's point size and line height in a pose.
    static func sentence(_ pose: PaneGeometry.Pose) -> (size: CGFloat, line: CGFloat) {
        switch pose {
        case .landscape: return (56, 60)
        case .portrait: return (64, 68)
        case .folded: return (48, 52)
        }
    }

    /// Portrait's sentence and caption are centered between the title and
    /// 40 pt above the fold band, so the upper page is populated, not crammed
    /// into its first 200 pt. This is the height of that region.
    static func portraitHeroRegion(_ pane: PaneGeometry) -> CGFloat {
        let top = pane.titleTop + 64
        let bottom = (pane.upperPageBottom ?? 451) - 40
        return max(0, bottom - top)
    }

    /// How many rows of evidence the folded first screen carries.
    static let foldedBuildOnRows = 2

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
        return min(pinned, pane.size.height - groundBand - 20 - PaneGeometry.actionsHeight)
    }

    /// Thickness of a plan page's ground at its highest point.
    static let groundBand: CGFloat = 112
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
