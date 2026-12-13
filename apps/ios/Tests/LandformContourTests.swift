import SwiftUI
import XCTest
@testable import Coach

final class LandformContourTests: XCTestCase {
    /// Check distinct bands on both a peak and a valley 90 points below it.
    /// The ridge extends past the inset sides to exercise clipping.
    @MainActor
    func testContoursAreSeparateLinesConfinedToTheFill() throws {
        let size = 180
        let ridge = Path { path in
            path.move(to: CGPoint(x: 0, y: 20))
            path.addLine(to: CGPoint(x: 45, y: 20))
            path.addLine(to: CGPoint(x: 75, y: 110))
            path.addLine(to: CGPoint(x: 105, y: 110))
            path.addLine(to: CGPoint(x: 135, y: 20))
            path.addLine(to: CGPoint(x: 180, y: 20))
        }
        var area = ridge
        area.addLine(to: CGPoint(x: 180, y: 160))
        area.addLine(to: CGPoint(x: 0, y: 160))
        area.closeSubpath()
        area = area.intersection(Path(CGRect(x: 10, y: 0, width: 160, height: 180)))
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
                XCTAssertTrue(painted.allSatisfy { (10..<170).contains($0 % size) && (20..<160).contains($0 / size) })
                for x in [30, 90] {
                    let rows = Set(painted.filter { $0 % size == x }.map { $0 / size })
                    XCTAssertGreaterThan(rows.filter { !rows.contains($0 - 1) }.count, 2, "Column \(x)")
                }
            }
        }
    }
}
