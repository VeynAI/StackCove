import CoreImage
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum IconName {
    private static let locale = Locale(identifier: "en_US_POSIX")
    private static let hex = Array("0123456789abcdef".utf8)

    static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .widthInsensitive], locale: locale)
            .precomposedStringWithCanonicalMapping
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    static func digest(_ bytes: Data) -> String {
        var encoded: [UInt8] = []
        encoded.reserveCapacity(64)
        for byte in SHA256.hash(data: bytes) {
            encoded.append(hex[Int(byte >> 4)])
            encoded.append(hex[Int(byte & 15)])
        }
        return String(decoding: encoded, as: UTF8.self)
    }
}

struct StoreIconImages: Codable, Equatable {
    let color: Data
    let mask: Data
    static let currentMaskRevision = 2
    var maskRevision: Int?
}

enum StoreArtwork {
    private static let imageContext = CIContext(options: [.cacheIntermediates: false])

    static func thumbnail(from data: Data) throws -> StoreIconImages {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 192]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw URLError(.cannotDecodeContentData)
        }
        // Separate luminance into alpha once. A plain template Image stays tappable in a widget button.
        let sourceImage = CIImage(cgImage: image)
        let detail = foregroundContrast(in: image, source: sourceImage) ?? sourceImage
        let mask = detail.applyingFilter("CIMaskToAlpha")
        guard let alpha = imageContext.createCGImage(mask, from: mask.extent) else {
            throw URLError(.cannotDecodeContentData)
        }
        return try StoreIconImages(color: png(image), mask: png(alpha), maskRevision: StoreIconImages.currentMaskRevision)
    }

    // A light backing plate in a store icon would otherwise become a solid white tile on glass.
    // Use background contrast for flat designs and retain luminance for multicolored artwork.
    private static func foregroundContrast(in image: CGImage, source: CIImage) -> CIImage? {
        let side = 16
        var samples = [UInt8](repeating: 0, count: side * side * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let rendered = samples.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard rendered else { return nil }
        let offsets = [3, 6, 9, 12].flatMap { i in [side + i, 14 * side + i, i * side + 1, i * side + 14] }
        guard offsets.allSatisfy({ samples[$0 * 4 + 3] > 240 }) else { return nil }
        let background = (0..<3).map { channel in offsets.map { Int(samples[$0 * 4 + channel]) }.sorted()[8] }
        func distance(_ pixel: Int) -> Int {
            (0..<3).map { abs(Int(samples[pixel * 4 + $0]) - background[$0]) }.max() ?? 0
        }
        let backingSamples = offsets.filter { distance($0) < 32 }
        guard backingSamples.count >= 12, (0..<side * side).contains(where: { distance($0) > 48 }) else { return nil }
        // Store artwork often has a gentle gradient. Treat its full sampled color range as the backing.
        let channels = (0..<3).map { channel in backingSamples.map { samples[$0 * 4 + channel] }.sorted() }
        func backingColor(_ channelValues: [UInt8]) -> CIImage {
            let components = channelValues.map { CGFloat($0) / 255 } + [1]
            let color = CGColor(colorSpace: space, components: components)!
            return CIImage(color: CIColor(cgColor: color)).cropped(to: source.extent)
        }
        let lower = backingColor(channels.map { $0[0] })
        let upper = backingColor(channels.map { $0[$0.count - 1] })
        let backing = source.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: lower])
            .applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: upper])
        return source.applyingFilter("CIDifferenceBlendMode", parameters: [kCIInputBackgroundImageKey: backing])
            .applyingFilter("CIMaximumComponent")
            .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.4, kCIInputBrightnessKey: 0.14])
            .applyingFilter("CIColorClamp")
            .applyingFilter("CIGammaAdjust", parameters: ["inputPower": 0.65])
    }

    private static func png(_ image: CGImage) throws -> Data {
        let result = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(result, UTType.png.identifier as CFString, 1, nil) else {
            throw URLError(.cannotDecodeContentData)
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw URLError(.cannotDecodeContentData) }
        return result as Data
    }
}
