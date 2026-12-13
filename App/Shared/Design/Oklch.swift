import SwiftUI

/// Oklch → sRGB。色環用它產生等感知亮度的色相環。
enum Oklch {
    static func rgb(l: Double, c: Double, hDegrees: Double) -> (r: Double, g: Double, b: Double) {
        let h = hDegrees * .pi / 180
        let a = c * cos(h), b = c * sin(h)
        let l_ = l + 0.3963377774 * a + 0.2158037573 * b
        let m_ = l - 0.1055613458 * a - 0.0638541728 * b
        let s_ = l - 0.0894841775 * a - 1.2914855480 * b
        let L = l_ * l_ * l_, M = m_ * m_ * m_, S = s_ * s_ * s_
        let r = 4.0767416621 * L - 3.3077115913 * M + 0.2309699292 * S
        let g = -1.2684380046 * L + 2.6097574011 * M - 0.3413193965 * S
        let bl = -0.0041960863 * L - 0.7034186147 * M + 1.7076147010 * S
        return (encode(r), encode(g), encode(bl))
    }

    static func color(l: Double, c: Double, hDegrees: Double) -> Color {
        let v = rgb(l: l, c: c, hDegrees: hDegrees)
        return Color(.sRGB, red: v.r, green: v.g, blue: v.b)
    }

    private static func encode(_ x: Double) -> Double {
        let v = min(max(x, 0), 1)
        return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
    }
}
