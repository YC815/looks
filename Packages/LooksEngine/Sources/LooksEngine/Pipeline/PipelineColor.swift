import Foundation
import simd

/// 管線共用的色彩數學。所有 RGB 都是 extended linear Display P3；編碼值指 Display P3 的 sRGB 傳輸曲線。
public enum PipelineColor {
    public typealias RGB = SIMD3<Float>

    // MARK: 傳輸曲線（保號）

    public static func encode(_ v: Float) -> Float {
        let a = abs(v)
        let e = a <= 0.0031308 ? 12.92 * a : 1.055 * powf(a, 1 / 2.4) - 0.055
        return v < 0 ? -e : e
    }

    public static func decode(_ v: Float) -> Float {
        let a = abs(v)
        let d = a <= 0.04045 ? a / 12.92 : powf((a + 0.055) / 1.055, 2.4)
        return v < 0 ? -d : d
    }

    public static func encode(_ c: RGB) -> RGB { RGB(encode(c.x), encode(c.y), encode(c.z)) }
    public static func decode(_ c: RGB) -> RGB { RGB(decode(c.x), decode(c.y), decode(c.z)) }

    // MARK: Oklab

    private static let p3ToSRGB = simd_float3x3(rows: [
        RGB(1.2249401, -0.2249404, 0),
        RGB(-0.0420569, 1.0420571, 0),
        RGB(-0.0196376, -0.0786361, 1.0982735),
    ])
    private static let srgbToLMS = simd_float3x3(rows: [
        RGB(0.4122214708, 0.5363325363, 0.0514459929),
        RGB(0.2119034982, 0.6806995451, 0.1073969566),
        RGB(0.0883024619, 0.2817188376, 0.6299787005),
    ])
    private static let lmsToSRGB = simd_float3x3(rows: [
        RGB(4.0767416621, -3.3077115913, 0.2309699292),
        RGB(-1.2684380046, 2.6097574011, -0.3413193965),
        RGB(-0.0041960863, -0.7034186147, 1.7076147010),
    ])
    private static let srgbToP3 = p3ToSRGB.inverse
    private static let p3ToLMS = srgbToLMS * p3ToSRGB
    private static let lmsToP3 = srgbToP3 * lmsToSRGB
    private static let lmsToLab = simd_float3x3(rows: [
        RGB(0.2104542553, 0.7936177850, -0.0040720468),
        RGB(1.9779984951, -2.4285922050, 0.4505937099),
        RGB(0.0259040371, 0.7827717662, -0.8086757660),
    ])
    private static let labToLMS = lmsToLab.inverse

    /// 線性 P3 → (L, a, b)。
    public static func toOklab(_ c: RGB) -> RGB {
        let lms = p3ToLMS * c
        return lmsToLab * RGB(cbrtf(lms.x), cbrtf(lms.y), cbrtf(lms.z))
    }

    /// (L, a, b) → 線性 P3。
    public static func fromOklab(_ lab: RGB) -> RGB {
        let l = labToLMS * lab
        return lmsToP3 * (l * l * l)
    }

    /// 回傳 (L, C, h)，h 為度數 0..<360。
    public static func toOklch(_ c: RGB) -> RGB { labToLCh(toOklab(c)) }
    public static func fromOklch(_ lch: RGB) -> RGB { fromOklab(lchToLab(lch)) }

    public static func labToLCh(_ lab: RGB) -> RGB {
        var h = atan2f(lab.z, lab.y) * 180 / .pi
        if h < 0 { h += 360 }
        return RGB(lab.x, hypotf(lab.y, lab.z), h)
    }

    public static func lchToLab(_ lch: RGB) -> RGB {
        let r = lch.z * .pi / 180
        return RGB(lch.x, lch.y * cosf(r), lch.y * sinf(r))
    }

    // MARK: 輔助

    /// P3 的相對亮度。
    public static func luminance(_ c: RGB) -> Float {
        0.2289746 * c.x + 0.6917385 * c.y + 0.0792869 * c.z
    }

    static func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
        let t = min(max((x - e0) / (e1 - e0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    static func clamp01(_ x: Float) -> Float { min(max(x, 0), 1) }

    /// 把任何輸入清成有限的值；NaN → 0。
    static func finite(_ c: RGB) -> RGB {
        RGB(c.x.isFinite ? c.x : 0, c.y.isFinite ? c.y : 0, c.z.isFinite ? c.z : 0)
    }

    /// 色溫（冷暖）與色調的通道增益。temperature 1 = 100 mired 偏暖；tint 正值偏洋紅。保持亮度不變。
    static func whiteBalanceGains(temperature: Float, tint: Float) -> RGB {
        let t = min(max(temperature, -4), 4)
        let n = min(max(tint, -4), 4)
        let g = RGB(exp2f(0.4 * t), exp2f(-0.25 * n), exp2f(-0.4 * t))
        return g / luminance(g)
    }
}
