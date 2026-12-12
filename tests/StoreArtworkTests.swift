import SwiftUI
import UIKit
import XCTest
@testable import StackCove

final class StoreArtworkTests: XCTestCase {
    func testPrimaryTintRemainsReadableOnLightAndDarkMaterial() {
        func luminance(_ color: Color, in environment: EnvironmentValues) -> Double {
            let rgb = color.resolve(in: environment)
            func linear(_ channel: Float) -> Double {
                let value = Double(channel)
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return linear(rgb.red) * 0.2126 + linear(rgb.green) * 0.7152 + linear(rgb.blue) * 0.0722
        }
        for style in [ColorScheme.light, .dark] {
            var environment = EnvironmentValues()
            environment.colorScheme = style
            let foreground = luminance(.cove, in: environment)
            let surface = luminance(Color(white: style == .light ? 0.94 : 0.23), in: environment)
            let ratio = (max(foreground, surface) + 0.05) / (min(foreground, surface) + 0.05)
            XCTAssertGreaterThanOrEqual(ratio, 4.5)
            XCTAssertGreaterThanOrEqual(1.05 / (luminance(.coveAction, in: environment) + 0.05), 4.5)
        }
    }

    func testDeviceIconsSeparateForegroundFromLightAndDarkBackgrounds() throws {
        for (background, ink) in [(UIColor.white, UIColor.systemBlue),
                                  (UIColor.black, UIColor.lightGray)] {
            let source = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).pngData { context in
                background.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
                ink.setFill()
                context.fill(CGRect(x: 15, y: 15, width: 10, height: 10))
            }
            let image = try StoreArtwork.thumbnail(from: source)
            let mask = try XCTUnwrap(UIImage(data: image.mask)?.cgImage)
            XCTAssertLessThan(try alpha(in: mask, x: 2, y: 2), 10)
            XCTAssertGreaterThan(try alpha(in: mask, x: mask.width / 2, y: mask.height / 2), 100)
        }
    }

    private func alpha(in image: CGImage, x: Int, y: Int) throws -> UInt8 {
        let pixel = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        var rgba = [UInt8](repeating: 0, count: 4)
        try rgba.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                                  bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return rgba[3]
    }
}
