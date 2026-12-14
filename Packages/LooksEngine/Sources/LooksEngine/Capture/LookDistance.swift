import CoreImage
import Foundation

/// 兩張同尺寸影像的平均 Oklab 色差（×100，逐像素取距離再平均）。內建 Look 的辨識度檢查用。
public enum LookDistance {
    public static func meanDeltaE(_ a: CIImage, _ b: CIImage, maxSide: Int = 200) throws -> Double {
        let (w, h) = PixelGrid.fitSize(a.extent, maxSide: maxSide)
        let ga = try PixelGrid.render(a, width: w, height: h)
        let gb = try PixelGrid.render(b, width: w, height: h)
        var sum = 0.0
        for i in 0..<(w * h) { sum += Double(ColorMath.deltaE(ga.pixel(i), gb.pixel(i))) }
        return sum / Double(w * h)
    }
}

/// 影像某區域的 Oklab 統計（除錯與驗證用）。矩形用 0...1 的正規化座標，原點在左上。
public struct RegionStats: Sendable {
    public var lightness: Double
    /// 區域內逐像素彩度的平均。
    public var meanChroma: Double
    /// 區域平均 (a, b) 的長度；代表整體色偏。
    public var castChroma: Double
    /// 平均 (a, b) 的色相角（度）。
    public var castHue: Double

    public static func measure(_ image: CIImage, x0: Double, y0: Double, x1: Double, y1: Double,
                               maxSide: Int = 600) throws -> RegionStats {
        let (w, h) = PixelGrid.fitSize(image.extent, maxSide: maxSide)
        let grid = try PixelGrid.render(image, width: w, height: h)
        let xs = max(0, Int(x0 * Double(w))), xe = min(w, max(xs + 1, Int(x1 * Double(w))))
        let ys = max(0, Int(y0 * Double(h))), ye = min(h, max(ys + 1, Int(y1 * Double(h))))
        var l = 0.0, c = 0.0, a = 0.0, b = 0.0, n = 0.0
        for y in ys..<ye {
            for x in xs..<xe {
                let lab = ColorMath.oklab(grid.pixel(y * w + x))
                l += Double(lab.x); a += Double(lab.y); b += Double(lab.z)
                c += Double(hypotf(lab.y, lab.z)); n += 1
            }
        }
        var hue = atan2(b / n, a / n) * 180 / .pi
        if hue < 0 { hue += 360 }
        return RegionStats(lightness: l / n, meanChroma: c / n, castChroma: hypot(a / n, b / n), castHue: hue)
    }
}

/// 「近中性的深色像素」（黑輪胎、柏油、黑車褲）在 Look 之後的彩度。以基準圖挑像素、在渲染圖上量。
public struct NeutralDarkStats: Sendable {
    /// 符合條件的像素占比。
    public var fraction: Double
    /// 基準圖（校正後）上這些像素的平均彩度。
    public var baseChroma: Double
    /// 渲染圖上同一批像素的平均彩度。
    public var chroma: Double
    /// 渲染圖上同一批像素彩度的第 95 百分位。
    public var chromaP95: Double

    /// 基準圖 Oklab L < `maxL`、彩度 < `maxChroma` 的像素。
    public static func measure(base: CIImage, rendered: CIImage, maxL: Float = 0.45, maxChroma: Float = 0.04,
                               maxSide: Int = 500) throws -> NeutralDarkStats {
        let (w, h) = PixelGrid.fitSize(base.extent, maxSide: maxSide)
        let gb = try PixelGrid.render(base, width: w, height: h)
        let gr = try PixelGrid.render(rendered, width: w, height: h)
        var baseSum = 0.0, outChromas: [Float] = []
        for i in 0..<(w * h) {
            let b = ColorMath.oklab(gb.pixel(i))
            let c = hypotf(b.y, b.z)
            guard b.x < maxL, c < maxChroma else { continue }
            baseSum += Double(c)
            let o = ColorMath.oklab(gr.pixel(i))
            outChromas.append(hypotf(o.y, o.z))
        }
        guard !outChromas.isEmpty else { return NeutralDarkStats(fraction: 0, baseChroma: 0, chroma: 0, chromaP95: 0) }
        let n = Double(outChromas.count)
        let sorted = outChromas.sorted()
        return NeutralDarkStats(fraction: n / Double(w * h), baseChroma: baseSum / n,
                                chroma: outChromas.reduce(0) { $0 + Double($1) } / n,
                                chromaP95: Double(ColorMath.percentile(sorted, 0.95)))
    }
}
