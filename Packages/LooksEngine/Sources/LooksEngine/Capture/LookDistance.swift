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
