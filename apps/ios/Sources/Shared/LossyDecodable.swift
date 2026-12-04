import Foundation

/// Decodes `T` if it can, otherwise yields `nil` instead of failing the parent.
/// Used for optional, additive server payload sections (Garmin data) so a
/// malformed or future-shaped section hides itself rather than breaking the
/// whole screen's decode.
struct Lossy<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}
