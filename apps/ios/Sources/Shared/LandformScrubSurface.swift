import SwiftUI
import UIKit

/// Listens for a finger on a ground and reports which unit it is over.
///
/// The grounds sit behind the page's scroll views and are never hit-tested, so
/// this cannot be a gesture on the ground itself. Instead the surface hangs one
/// recognizer on the window and takes a touch only when it begins on the ground
/// (on or just above the fill) and in this page's own views. Everything else,
/// and any touch that turns out to be a vertical drag, is left alone, so the
/// page keeps scrolling when a drag starts on the ground. A back swipe waits
/// for the scrub to give up, so reading the ground sideways never leaves the
/// page; a swipe that starts at the screen's back edge is still a back swipe.
struct LandformScrubSurface: UIViewRepresentable {
    /// Whether a touch down at this point (in the ground's frame) may start a scrub.
    var accepts: (CGPoint) -> Bool
    /// The unit under an x in the ground's frame; nil when the ground has none.
    var unitAt: (CGFloat) -> Int?
    /// The unit under the finger, or nil once it lifts.
    var onChange: (Int?) -> Void

    func makeUIView(context: Context) -> LandformScrubAnchor {
        let view = LandformScrubAnchor()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        configure(view)
        return view
    }

    func updateUIView(_ view: LandformScrubAnchor, context: Context) { configure(view) }

    static func dismantleUIView(_ view: LandformScrubAnchor, coordinator: ()) { view.detach() }

    private func configure(_ view: LandformScrubAnchor) {
        view.accepts = accepts
        view.unitAt = unitAt
        view.onChange = onChange
    }
}

/// Sized like the ground; carries the recognizer on its window.
final class LandformScrubAnchor: UIView, UIGestureRecognizerDelegate {
    var accepts: (CGPoint) -> Bool = { _ in false }
    var unitAt: (CGFloat) -> Int? = { _ in nil }
    var onChange: (Int?) -> Void = { _ in }

    private var recognizer: LandformScrubRecognizer?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        detach()
        guard let window else { return }
        let recognizer = LandformScrubRecognizer(anchor: self)
        recognizer.delegate = self
        // Cancels the touch for the views underneath only once a scrub begins.
        recognizer.cancelsTouchesInView = true
        recognizer.delaysTouchesBegan = false
        recognizer.delaysTouchesEnded = false
        window.addGestureRecognizer(recognizer)
        self.recognizer = recognizer
    }

    func detach() {
        if let recognizer {
            recognizer.view?.removeGestureRecognizer(recognizer)
            self.recognizer = nil
        }
    }

    deinit { detach() }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    /// On screen: in a window, and not hidden or transparent anywhere above.
    var isShowing: Bool {
        guard window != nil else { return false }
        var view: UIView? = self
        while let current = view {
            if current.isHidden || current.alpha < 0.01 { return false }
            view = current.superview
        }
        return true
    }

    /// The navigation this page was pushed on, when it can go back.
    private var backNavigation: UINavigationController? {
        var responder: UIResponder? = self
        while let current = responder {
            if let controller = current as? UIViewController, let navigation = controller.navigationController {
                return navigation.viewControllers.count > 1 ? navigation : nil
            }
            responder = current.next
        }
        return nil
    }

    /// Width of the strip along the back edge where a swipe goes back, not scrubs.
    static let backEdge: CGFloat = 24

    /// Whether a touch starts in the strip along the screen's back edge.
    func startsAtBackEdge(_ touch: UITouch) -> Bool {
        guard let navigation = backNavigation, let root = navigation.view else { return false }
        let x = touch.location(in: root).x
        return root.effectiveUserInterfaceLayoutDirection == .rightToLeft
            ? x > root.bounds.width - Self.backEdge
            : x < Self.backEdge
    }

    /// Whether `other` is the navigation's back swipe: from the edge, or (iOS 26)
    /// from anywhere in the content.
    func isBackSwipe(_ other: UIGestureRecognizer) -> Bool {
        guard let navigation = backNavigation else { return false }
        if other === navigation.interactivePopGestureRecognizer { return true }
        if #available(iOS 26.0, *), other === navigation.interactiveContentPopGestureRecognizer { return true }
        return other.view === navigation.view && other is UIPanGestureRecognizer
    }

    /// The outermost view under the window that holds this one: a page's own
    /// views are under it, a sheet over the page is not.
    var pageRoot: UIView? {
        var view: UIView? = self
        while let parent = view?.superview, !(parent is UIWindow) { view = parent }
        return view
    }
}

/// Decides, from a touch alone, whether it is a scrub (`LandformScrubTracker`),
/// and reports the unit under it. Fails on anything else so the page scrolls.
final class LandformScrubRecognizer: UIGestureRecognizer {
    private weak var anchor: LandformScrubAnchor?
    private var tracker: LandformScrubTracker?
    private var timer: Timer?
    private var lastPoint = CGPoint.zero
    private weak var hitView: UIView?
    private var frozenScrolls: [UIScrollView] = []
    private var reporting = false

    init(anchor: LandformScrubAnchor) {
        self.anchor = anchor
        super.init(target: nil, action: nil)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first, event.allTouches?.count == 1, let anchor, anchor.isShowing,
              let hit = touch.view, let root = anchor.pageRoot, hit.isDescendant(of: root) else {
            state = .failed
            return
        }
        let point = touch.location(in: anchor)
        guard anchor.bounds.contains(point), anchor.accepts(point), !anchor.startsAtBackEdge(touch) else {
            state = .failed
            return
        }
        lastPoint = point
        hitView = hit
        tracker = LandformScrubTracker(origin: point)
        let timer = Timer(timeInterval: LandformScrubTracker.hold, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.holdElapsed() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// The back swipe waits for this to fail: a sideways drag on the ground is a scrub.
    override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool {
        anchor?.isBackSwipe(other) ?? false
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first, let anchor else { return }
        lastPoint = touch.location(in: anchor)
        switch state {
        case .possible:
            guard var tracker else { return }
            tracker.moved(to: lastPoint)
            self.tracker = tracker
            switch tracker.phase {
            case .scrubbing: begin()
            case .failed: state = .failed
            case .waiting: break
            }
        case .began, .changed:
            state = .changed
            report(lastPoint)
        default:
            break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        state = (state == .began || state == .changed) ? .ended : .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = (state == .began || state == .changed) ? .cancelled : .failed
    }

    override func reset() {
        timer?.invalidate()
        timer = nil
        tracker = nil
        for scroll in frozenScrolls { scroll.isScrollEnabled = true }
        frozenScrolls = []
        if reporting {
            reporting = false
            anchor?.onChange(nil)
        }
    }

    private func holdElapsed() {
        guard state == .possible, var tracker else { return }
        tracker.holdElapsed()
        self.tracker = tracker
        if tracker.phase == .scrubbing { begin() }
    }

    /// The scrub takes the touch: the page under it stops scrolling until the finger lifts.
    private func begin() {
        timer?.invalidate()
        timer = nil
        var view: UIView? = hitView ?? anchor?.superview
        while let current = view {
            if let scroll = current as? UIScrollView, scroll.isScrollEnabled {
                scroll.isScrollEnabled = false
                frozenScrolls.append(scroll)
            }
            view = current.superview
        }
        state = .began
        reporting = true
        report(lastPoint)
    }

    private func report(_ point: CGPoint) {
        guard let anchor else { return }
        if let unit = anchor.unitAt(point.x) { anchor.onChange(unit) }
    }
}
