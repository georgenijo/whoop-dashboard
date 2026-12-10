import CoreGraphics

/// Chooses a sheet's fitted height without letting the sheet resize itself
/// in a loop.
///
/// A sheet sized from its own measurements is a feedback loop: a new height
/// can move what was measured (a bar's inset, text rewrapping at a new
/// width), which gives a new height, and so on. In build 328 the model sheet
/// read the insets around its list, an animating search bar among them; on
/// iOS 27.0 that never settled, and the sheet resized itself a point a frame
/// until the watchdog killed the app (`0x8BADF00D`).
///
/// So measuring and deciding are separate. Measurements arrive as often as
/// layout likes; a height is decided once for each state of the content
/// (`Key`), and corrected at most `maxCorrections` times, each only for a
/// change of at least `tolerance`. A first reading taken before the bars
/// settle is corrected; the sheet's own movement is not followed. Whatever
/// the system does, a state ends in a bounded number of decisions.
struct FittedDetent<Key: Hashable> {
    /// Smaller changes are the sheet's own movement, not new content.
    static var tolerance: CGFloat { 8 }
    /// Corrections after the first height for one state of the content.
    static var maxCorrections: Int { 2 }

    private(set) var key: Key?
    private(set) var height: CGFloat?
    private var corrections = 0

    /// The height to move the sheet to for `measured` (the content and the
    /// bars around it, in points) under `key`, or nil to stay where it is.
    mutating func propose(_ measured: CGFloat, for key: Key) -> CGFloat? {
        guard measured > 0 else { return nil }
        let next = measured.rounded(.up)
        guard key == self.key else {
            self.key = key
            corrections = 0
            height = next
            return next
        }
        guard let height, abs(next - height) >= Self.tolerance, corrections < Self.maxCorrections else {
            return nil
        }
        corrections += 1
        self.height = next
        return next
    }
}
