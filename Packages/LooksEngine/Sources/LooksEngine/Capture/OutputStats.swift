import CoreImage
import Foundation

/// 一張輸出影像的整體統計，用來比較「同一個 Look 套到不同照片」的結果穩不穩。
/// 讀回 sRGB 編碼值；L、a、b 是 Oklab。
public struct OutputStats: Sendable, Equatable {
    /// Oklab L 的第 2、50、98 百分位。
    public var lowL: Double
    public var medianL: Double
    public var highL: Double
    /// 接近純白、細節沒了（Oklab L ≥ 0.97）的像素比例。
    public var clipped: Double
    /// 任一通道 ≥ 0.995 的像素比例（含飽和色，例如藍天的藍色通道到頂）。
    public var channelClipped: Double
    /// 三通道都 ≤ 0.02 的像素比例。
    public var crushed: Double
    /// 近中性像素（彩度 < 0.06、L 0.15–0.9）的平均 a、b ×100 的長度：整張的色偏。
    public var cast: Double
    /// 彩度第 95 百分位。
    public var chromaP95: Double

    public static func measure(_ image: CIImage, maxSide: Int = 256) throws -> OutputStats {
        let (w, h) = PixelGrid.fitSize(image.extent, maxSide: maxSide)
        let grid = try PixelGrid.render(image, width: w, height: h)
        let n = w * h
        var L = [Float](), C = [Float]()
        L.reserveCapacity(n); C.reserveCapacity(n)
        var clipped = 0, channelClipped = 0, crushed = 0
        var sumA = 0.0, sumB = 0.0, neutral = 0
        for i in 0..<n {
            let p = grid.pixel(i)
            let c = SIMD3(min(max(p.x, 0), 1), min(max(p.y, 0), 1), min(max(p.z, 0), 1))
            if max(c.x, c.y, c.z) >= 0.995 { channelClipped += 1 }
            if max(c.x, c.y, c.z) <= 0.02 { crushed += 1 }
            let lab = ColorMath.oklab(c)
            let chroma = (lab.y * lab.y + lab.z * lab.z).squareRoot()
            L.append(lab.x); C.append(chroma)
            if lab.x >= 0.97 { clipped += 1 }
            if chroma < 0.06 && lab.x > 0.15 && lab.x < 0.9 {
                sumA += Double(lab.y); sumB += Double(lab.z); neutral += 1
            }
        }
        L.sort(); C.sort()
        let m = Double(max(neutral, 1))
        let castA = sumA / m, castB = sumB / m
        return OutputStats(
            lowL: Double(ColorMath.percentile(L, 0.02)), medianL: Double(ColorMath.percentile(L, 0.5)),
            highL: Double(ColorMath.percentile(L, 0.98)),
            clipped: Double(clipped) / Double(n), channelClipped: Double(channelClipped) / Double(n), crushed: Double(crushed) / Double(n),
            cast: (castA * castA + castB * castB).squareRoot() * 100,
            chromaP95: Double(ColorMath.percentile(C, 0.95)))
    }
}
