import Foundation

/// 參考圖建立 Look 用的色彩運算。輸入一律是 sRGB 編碼值（0...1）。
enum ColorMath {
    static func decode(_ v: Float) -> Float {
        let c = min(max(v, 0), 1)
        return c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4)
    }

    static func oklab(_ rgb: SIMD3<Float>) -> SIMD3<Float> {
        let r = decode(rgb.x), g = decode(rgb.y), b = decode(rgb.z)
        let l = cbrtf(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrtf(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrtf(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return SIMD3(
            0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    /// Oklab 距離 ×100。人眼剛可察覺約 1–2。
    static func deltaE(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        let d = oklab(a) - oklab(b)
        return 100 * (d * d).sum().squareRoot()
    }

    static func percentile(_ sorted: [Float], _ p: Double) -> Float {
        guard !sorted.isEmpty else { return 0 }
        let pos = min(max(p, 0), 1) * Double(sorted.count - 1)
        let i = Int(pos)
        let f = Float(pos - Double(i))
        return i + 1 < sorted.count ? sorted[i] * (1 - f) + sorted[i + 1] * f : sorted[i]
    }
}
