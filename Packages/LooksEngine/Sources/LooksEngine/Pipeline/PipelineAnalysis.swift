import CoreImage
import Foundation
import simd

public struct PipelineHistogram: Sendable, Equatable {
    public var red: [Int]
    public var green: [Int]
    public var blue: [Int]
    public var luma: [Int]
}

/// 混色器的 8 個色帶，順序與 `ColorMixer` 一致。
public enum PipelineBand: Int, CaseIterable, Sendable {
    case red, orange, yellow, green, aqua, blue, purple, magenta
}

public enum PipelineZone: Int, CaseIterable, Sendable {
    case shadows, midtones, highlights
}

/// 編輯畫面的輔助資料（tech-design 第 8 節）。輸入影像為目前階段的輸出。
public enum PipelineAnalysis {
    typealias RGB = PipelineColor.RGB

    // MARK: 直方圖

    /// 目前影像的 256 格直方圖，以 Display P3 編碼值分格。
    public static func histogram(of image: CIImage, maxEdge: Int = 1024) -> PipelineHistogram {
        let low = LowRes.sample(image, maxEdge: maxEdge)
        var h = PipelineHistogram(red: [Int](repeating: 0, count: 256), green: [Int](repeating: 0, count: 256),
                                  blue: [Int](repeating: 0, count: 256), luma: [Int](repeating: 0, count: 256))
        func bin(_ v: Float) -> Int { min(max(Int((v * 255).rounded()), 0), 255) }
        let weights = RGB(0.2289746, 0.6917385, 0.0792869)
        for px in low.pixels {
            let e = PipelineColor.encode(RGB(px.x, px.y, px.z))
            h.red[bin(e.x)] += 1
            h.green[bin(e.y)] += 1
            h.blue[bin(e.z)] += 1
            h.luma[bin(simd_dot(e, weights))] += 1
        }
        return h
    }

    // MARK: 過曝與死黑

    /// 任一通道 ≥ 0.995 標紅，三通道都 ≤ 0.005 標藍（編碼值）；其餘透明。尺寸與輸入相同，請傳預覽尺寸的影像。
    public static func clippingOverlay(of image: CIImage) -> CIImage {
        let e = image.extent.integral
        let w = Int(e.width), h = Int(e.height)
        var px = [SIMD4<Float>](repeating: .zero, count: w * h)
        px.withUnsafeMutableBytes {
            LowRes.context.render(image, toBitmap: $0.baseAddress!, rowBytes: w * 16, bounds: e,
                                  format: .RGBAf, colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!)
        }
        let marks = px.map { p -> SIMD4<Float> in
            if max(p.x, p.y, p.z) >= 0.995 { return SIMD4(1, 0, 0, 1) }
            if max(p.x, p.y, p.z) <= 0.005 { return SIMD4(0, 0, 1, 1) }
            return .zero
        }
        let data = marks.withUnsafeBufferPointer { Data(buffer: $0) }
        return CIImage(bitmapData: data, bytesPerRow: w * 16, size: CGSize(width: w, height: h),
                       format: .RGBAf, colorSpace: nil)
            .transformed(by: CGAffineTransform(translationX: e.minX, y: e.minY))
    }

    // MARK: 權重圖（灰階，線性值 = 權重）

    /// 權重只取決於色彩，不取決於照片：查色表以 `name` 為鍵全域共用，拖動其他參數時不必重烘。
    private static func weightImage(_ image: CIImage, name: String,
                                    _ weight: @escaping @Sendable (RGB) -> Float) -> CIImage {
        let f: PixelFunc = { c in RGB(repeating: weight(c)) }
        return ColorCubeBaker.apply(image, size: 48, name: "weight|\(name)", ctx: StageContext(lutSize: 48, fieldEdge: 0, cache: RenderCache.cubes), f)
    }

    /// 某色帶的權重（含低彩度抑制）。
    public static func weightMap(band: PipelineBand, in image: CIImage) -> CIImage {
        let i = band.rawValue
        return weightImage(image, name: "band\(i)") { c in
            let lch = PipelineColor.toOklch(c)
            return PixelOps.bandWeights(hue: lch.z)[i] * PixelOps.neutralGuard(chroma: lch.y, lightness: lch.x)
        }
    }

    /// 某亮度區間的權重。
    public static func weightMap(zone: PipelineZone, balance: Double = 0, in image: CIImage) -> CIImage {
        let b = Float(min(max(balance, -1), 1))
        return weightImage(image, name: "zone\(zone.rawValue),\(b)") { c in
            PixelOps.zoneWeights(l: PipelineColor.toOklab(c).x, balance: b)[zone.rawValue]
        }
    }

    /// 某遮罩的權重；自動遮罩缺資料時回傳 nil。
    public static func weightMap(mask: MaskAdjustment, extent: CGRect, masks: MaskSet) -> CIImage? {
        MaskStage.alphaMask(for: mask, extent: extent, masks: masks)?
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            ]).cropped(to: extent)
    }

    // MARK: 色環分布

    /// Oklab L 落在區間內的像素，等距抽樣最多 `count` 個 (a, b)。結果固定可重現。
    public static func labSamples(in image: CIImage, luminance range: ClosedRange<Float>,
                                  count: Int = 2000) -> [SIMD2<Float>] {
        let low = LowRes.sample(image)
        var hits: [SIMD2<Float>] = []
        for px in low.pixels {
            let lab = PipelineColor.toOklab(RGB(px.x, px.y, px.z))
            if range.contains(lab.x) { hits.append(SIMD2(lab.y, lab.z)) }
        }
        guard hits.count > count else { return hits }
        let step = Double(hits.count) / Double(count)
        return (0..<count).map { hits[Int(Double($0) * step)] }
    }
}
