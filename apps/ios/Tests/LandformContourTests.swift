import SwiftUI
import XCTest
@testable import Coach

final class LandformContourTests: XCTestCase {
    /// A flat ridge makes the spaces between strokes easy to distinguish
    /// from a wash over the whole chart. The inset sides also exercise clipping.
    @MainActor
    func testContoursAreSeparateLinesConfinedToTheFill() throws {
        let size = 80
        let area = Path(CGRect(x: 10, y: 20, width: 60, height: 50))
        let ridge = Path { path in
            path.move(to: CGPoint(x: 0, y: 20))
            path.addLine(to: CGPoint(x: 80, y: 20))
        }
        for neutral in [false, true] {
            for dark in [false, true] {
                let view = LandformContours(area: area, ridge: ridge, neutral: neutral, dark: dark)
                    .frame(width: CGFloat(size), height: CGFloat(size))
                let renderer = ImageRenderer(content: view)
                renderer.scale = 1
                let image = try XCTUnwrap(renderer.cgImage)
                var rgba = [UInt8](repeating: 0, count: size * size * 4)
                try rgba.withUnsafeMutableBytes { bytes in
                    let context = try XCTUnwrap(CGContext(
                        data: bytes.baseAddress, width: size, height: size, bitsPerComponent: 8,
                        bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
                    context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
                }
                let painted = (0..<(size * size)).filter { rgba[4 * $0 + 3] > 0 }
                XCTAssertTrue(painted.allSatisfy { (10..<70).contains($0 % size) && (20..<70).contains($0 / size) })
                let rows = Set(painted.map { $0 / size })
                XCTAssertGreaterThan(rows.filter { !rows.contains($0 - 1) }.count, 2)
            }
        }
    }
}
