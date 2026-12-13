import CoreGraphics
import Foundation

/// 從預覽影像取色，對應到混色器的色帶與曲線的亮度。
enum ColorSampling {
    /// 與引擎混色器的色帶中心一致（Oklch 色相角）。
    static let bandCenters: [Double] = [29, 60, 110, 142, 195, 264, 300, 345]

    struct Sample {
        var lightness: Double
        var hue: Double
        var chroma: Double
        var band: Int { Self.nearestBand(hue) }

        static func nearestBand(_ hue: Double) -> Int {
            var best = 0, bestDistance = 360.0
            for (i, c) in ColorSampling.bandCenters.enumerated() {
                var d = abs(hue - c).truncatingRemainder(dividingBy: 360)
                if d > 180 { d = 360 - d }
                if d < bestDistance { best = i; bestDistance = d }
            }
            return best
        }
    }

    /// `point` 為 0...1、原點在左上。
    static func sample(_ image: CGImage, at point: CGPoint) -> Sample? {
        guard let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data),
              image.bitsPerPixel == 32 else { return nil }
        let x = min(max(Int(point.x * CGFloat(image.width)), 0), image.width - 1)
        let y = min(max(Int(point.y * CGFloat(image.height)), 0), image.height - 1)
        let o = y * image.bytesPerRow + x * 4
        return oklch(Double(bytes[o]) / 255, Double(bytes[o + 1]) / 255, Double(bytes[o + 2]) / 255)
    }

    static func oklch(_ r: Double, _ g: Double, _ b: Double) -> Sample {
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let (lr, lg, lb) = (lin(r), lin(g), lin(b))
        let l = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
        let m = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
        let s = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
        let L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        var hue = atan2(bb, a) * 180 / .pi
        if hue < 0 { hue += 360 }
        return Sample(lightness: L, hue: hue, chroma: (a * a + bb * bb).squareRoot())
    }
}
