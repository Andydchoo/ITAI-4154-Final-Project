import CoreGraphics
import Foundation
import ImageIO

/// A color with components in 0…1 (sRGB).
public struct RGBColor: Hashable, Sendable, Codable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
    }

    public static let white = RGBColor(red: 1, green: 1, blue: 1)
    public static let black = RGBColor(red: 0, green: 0, blue: 0)

    /// WCAG 2.1 relative luminance.
    public var luminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG 2.1 contrast ratio, 1…21.
    public func contrast(with other: RGBColor) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    public var saturation: Double {
        let high = max(red, green, blue), low = min(red, green, blue)
        return high == 0 ? 0 : (high - low) / high
    }

    func mixed(with other: RGBColor, _ amount: Double) -> RGBColor {
        RGBColor(red: red + (other.red - red) * amount, green: green + (other.green - green) * amount,
                 blue: blue + (other.blue - blue) * amount)
    }

    func distance(to other: RGBColor) -> Double {
        ((red - other.red) * (red - other.red) + (green - other.green) * (green - other.green)
            + (blue - other.blue) * (blue - other.blue)).squareRoot()
    }

    /// The same hue, darkened just enough for white text on it to reach `ratio`, and for
    /// white text at `secondaryOpacity` (SwiftUI's `.secondary` in dark mode) to reach 4.5:1.
    public func darkened(forWhiteTextContrast ratio: Double, secondaryOpacity: Double = ArtworkPalette.secondaryTextOpacity) -> RGBColor {
        var color = self
        var step = 0.0
        func readable(_ background: RGBColor) -> Bool {
            let secondary = RGBColor.white.mixed(with: background, 1 - secondaryOpacity)
            return background.contrast(with: .white) >= ratio && secondary.contrast(with: background) >= ArtworkPalette.minimumTextContrast
        }
        while !readable(color), step < 1 {
            step += 0.025
            color = mixed(with: .black, step)
        }
        return color
    }
}

/// The colors of an artwork for the Now Playing background: the dominant color and a second,
/// different one, darkened until white text has 7:1 contrast on them (WCAG AAA) and the dimmer
/// secondary text (`secondaryTextOpacity` white) still has at least 4.5:1 (AA).
public struct ArtworkPalette: Hashable, Sendable {
    /// The most prominent color of the image (as found, not darkened).
    public let dominant: RGBColor
    public let accent: RGBColor
    /// Background colors (top and bottom of the gradient).
    public let backgroundTop: RGBColor
    public let backgroundBottom: RGBColor

    public static let minimumTextContrast = 4.5
    /// What the background is darkened to, for full-white text.
    public static let backgroundContrast = 7.0
    /// How opaque secondary text is assumed to be (SwiftUI's `.secondary` is about 50–60 %).
    public static let secondaryTextOpacity = 0.55
    /// What a missing artwork's background uses: a neutral dark gray.
    public static let neutral = ArtworkPalette(dominant: RGBColor(red: 0.3, green: 0.3, blue: 0.32),
                                               accent: RGBColor(red: 0.2, green: 0.2, blue: 0.22))

    public init(dominant: RGBColor, accent: RGBColor) {
        self.dominant = dominant
        self.accent = accent
        backgroundTop = dominant.darkened(forWhiteTextContrast: Self.backgroundContrast)
        // The bottom carries the controls and the time labels: a little darker still.
        backgroundBottom = accent.mixed(with: .black, 0.25).darkened(forWhiteTextContrast: Self.backgroundContrast + 1)
    }

    /// Finds the colors in 8-bit RGBA pixels (premultiplied or not; mostly transparent
    /// pixels are skipped). Colors are grouped into 4-bit-per-channel bins; a bin's weight
    /// is its pixel count, raised for saturated colors, so a colorful subject on a gray
    /// background still wins while a gray cover stays gray.
    public static func extract(rgba: [UInt8], width: Int, height: Int) -> ArtworkPalette {
        struct Bin {
            var count = 0
            var red = 0, green = 0, blue = 0
            var color: RGBColor { RGBColor(red: Double(red) / Double(count) / 255, green: Double(green) / Double(count) / 255,
                                           blue: Double(blue) / Double(count) / 255) }
        }
        var bins: [Int: Bin] = [:]
        let pixels = min(width * height, rgba.count / 4)
        for index in 0..<pixels {
            let offset = index * 4
            let (r, g, b, a) = (Int(rgba[offset]), Int(rgba[offset + 1]), Int(rgba[offset + 2]), Int(rgba[offset + 3]))
            guard a >= 128 else { continue }
            let key = (r >> 4) << 8 | (g >> 4) << 4 | (b >> 4)
            bins[key, default: Bin()].count += 1
            bins[key]!.red += r
            bins[key]!.green += g
            bins[key]!.blue += b
        }
        let ranked = bins.values.map { bin in (bin.color, Double(bin.count) * (0.3 + bin.color.saturation)) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : ($0.0.red, $0.0.green, $0.0.blue) < ($1.0.red, $1.0.green, $1.0.blue) }
        guard let first = ranked.first?.0 else { return .neutral }
        let second = ranked.first { $0.0.distance(to: first) > 0.25 }?.0
            ?? first.mixed(with: first.luminance > 0.4 ? .black : .white, 0.3)
        return ArtworkPalette(dominant: first, accent: second)
    }

    /// Draws the image into a 24 × 24 RGBA buffer and extracts its palette.
    public static func extract(from image: CGImage) -> ArtworkPalette {
        let side = 24
        var buffer = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = buffer.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? extract(rgba: buffer, width: side, height: side) : .neutral
    }
}

public enum ArtworkDecoder {
    /// Decodes and downsamples to at most `maxPixelSize` on the longer side (ImageIO
    /// thumbnail), so a 1400 px cover shown in a 48 pt row doesn't sit in memory at full size.
    /// Call it off the main thread.
    public static func image(from data: Data, maxPixelSize: Int) -> CGImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        let thumbnail = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(maxPixelSize, 1),
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnail)
    }
}
