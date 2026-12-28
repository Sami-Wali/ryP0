import SwiftUI

// MARK: - App Card Theme

struct AppCardTheme: Equatable {

    // MARK: - Properties

    let startColor: UIColor
    let endColor: UIColor
    let buttonColor: UIColor
    var start: Color { Color(uiColor: startColor) }
    var end: Color { Color(uiColor: endColor) }
    var button: Color { Color(uiColor: buttonColor) }

    private static let neutral = fromTint(UIColor(white: 0.3, alpha: 1))

    static func forApp(_ app: RepositoryApp, index: Int) -> AppCardTheme {
        // A stable fallback while the cached icon loads; no name matching or
        // list-position palette, which could change color after filtering.
        let hex = (app.tintColor ?? "").replacingOccurrences(of: "#", with: "")
        if hex.count == 6, hex.allSatisfy({ $0.isHexDigit }), let rgb = Int(hex, radix: 16) {
            return fromTint(UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                                    green: CGFloat((rgb >> 8) & 255) / 255,
                                    blue: CGFloat(rgb & 255) / 255, alpha: 1))
        }
        return neutral
    }

    static func fromIcon(_ image: UIImage) -> AppCardTheme? {
        guard let image = image.cgImage else { return nil }
        let dimension = 32
        var pixels = [UInt8](repeating: 0, count: dimension * dimension * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: dimension, height: dimension,
                bitsPerComponent: 8, bytesPerRow: dimension * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: dimension, height: dimension))
            return true
        }
        guard drawn else { return nil }
        struct Bucket { var weight: CGFloat = 0; var r: CGFloat = 0; var g: CGFloat = 0; var b: CGFloat = 0 }
        var buckets = [Bucket](repeating: Bucket(), count: 24)
        for offset in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = CGFloat(pixels[offset + 3]) / 255
            guard alpha > 0.5 else { continue }
            let r = min(1, CGFloat(pixels[offset]) / 255 / alpha)
            let g = min(1, CGFloat(pixels[offset + 1]) / 255 / alpha)
            let b = min(1, CGFloat(pixels[offset + 2]) / 255 / alpha)
            var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
            UIColor(red: r, green: g, blue: b, alpha: 1).getHue(&hue, saturation: &saturation,
                                                               brightness: &brightness, alpha: nil)
            // Ignore transparent borders and white/black backgrounds, favoring
            // the colored artwork rather than averaging it into gray.
            guard saturation > 0.2, brightness > 0.15 else { continue }
            let weight = saturation * saturation * brightness * alpha
            let index = min(23, Int(hue * 24))
            buckets[index].weight += weight
            buckets[index].r += r * weight
            buckets[index].g += g * weight
            buckets[index].b += b * weight
        }
        guard let best = buckets.max(by: { $0.weight < $1.weight }), best.weight > 0 else { return nil }
        return fromTint(UIColor(red: best.r / best.weight, green: best.g / best.weight,
                               blue: best.b / best.weight, alpha: 1))
    }

    private static func fromTint(_ tint: UIColor) -> AppCardTheme {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
        tint.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        let saturationValue = saturation > 0.12 ? min(0.88, max(0.55, saturation)) : 0
        func background(_ brightness: CGFloat, luminanceLimit: CGFloat) -> UIColor {
            var value = brightness
            var color = UIColor(hue: hue, saturation: saturationValue, brightness: value, alpha: 1)
            while luminance(color) > luminanceLimit && value > 0.05 {
                value *= 0.94
                color = UIColor(hue: hue, saturation: saturationValue, brightness: value, alpha: 1)
            }
            return color
        }
        return AppCardTheme(startColor: background(0.65, luminanceLimit: 0.085),
                            endColor: background(0.36, luminanceLimit: 0.035),
                            buttonColor: UIColor(hue: hue, saturation: saturationValue * 0.30,
                                                 brightness: 0.98, alpha: 1))
    }

    static func luminance(_ color: UIColor) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: nil)
        func linear(_ value: CGFloat) -> CGFloat {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }
}
