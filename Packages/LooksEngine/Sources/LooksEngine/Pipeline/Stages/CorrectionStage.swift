import CoreImage
import Foundation

/// 逆光救前景。白平衡、曝光、黑白點是逐像素運算，已在 RenderPlan 合併成查色表。
enum CorrectionStage {
    typealias RGB = PipelineColor.RGB
    /// 目標：主體中位亮度（立方根域，約等於 Oklab L）。
    static let targetLightness: Float = 0.58
    static let maxEV: Float = 2
    /// 提亮後最亮不超過目標的這個倍數。
    static let ceiling: Float = 1.05
    static let minSubjectArea: Float = 0.005

    /// 救前景的空間欄位：只取決於上游影像與遮罩，不隨強度變。
    struct RescueField {
        var weight: [Float]
        var need: Float
        var width: Int
        var height: Int
        var extent: CGRect
    }

    static func rescue(_ image: CIImage, amount: Double, masks: MaskSet, ctx: StageContext) -> CIImage {
        guard let subject = masks.subject else { return image }
        let low = ctx.sample(image)
        let field = ctx.cached("rescue") { rescueField(low: low, subject: subject, sky: masks.sky) }
        guard let field else { return image }
        let strength = Float(min(max(amount, 0), 1))
        let ev = field.need * strength
        let op = rescueOp(ev: ev, amount: strength)
        let lifted = ColorCubeBaker.apply(image, size: ctx.lutSize, name: "rescue\(ev),\(strength)", ctx: ctx, op)
        return MaskSampling.blend(lifted, over: image, alpha: low.alphaImage(field.weight))
    }

    private static func rescueField(low: LowRes, subject: CIImage, sky: CIImage?) -> RescueField? {
        let w = low.width, h = low.height
        let guide = low.pixels.map { cbrtf(max(PipelineColor.luminance(RGB($0.x, $0.y, $0.z)), 0)) }
        let radius = max(2, max(w, h) / 48)
        let raw = MaskSampling.field(subject, width: w, height: h)
        var weight = Filters.guided(guide: guide, src: raw, w, h, radius: radius, eps: 0.0025)
        // 引導濾波只能把邊對齊，不能把權重推到遮罩外：背景和主體暗部亮度相近（暗樹叢）時引導圖沒有邊可停，
        // 權重會漏出整個濾波半徑，在主體周圍形成亮暈。上限 = 遮罩外擴 1 格再柔化。
        let reach = Filters.box(Filters.maximum(raw, w, h, 1), w, h, 1)
        for i in weight.indices { weight[i] = min(weight[i], reach[i]) }
        let skyField = sky.map { MaskSampling.field($0, width: w, height: h) }
        for i in weight.indices {
            weight[i] = PipelineColor.clamp01(weight[i]) * (1 - (skyField?[i] ?? 0))
        }
        let inside = weight.indices.filter { weight[$0] > 0.5 }
        guard Float(inside.count) / Float(w * h) >= minSubjectArea else { return nil }
        let median = inside.map { guide[$0] }.sorted()[inside.count / 2]
        guard median < targetLightness else { return nil }
        let need = min(3 * log2f(targetLightness / max(median, 0.02)), maxEV)
        return RescueField(weight: weight, need: need, width: w, height: h, extent: low.extent)
    }

    /// 全遮罩強度下的像素運算：亮度往目標提，到了就停；補一點暖度與飽和度。
    static func rescueOp(ev: Float, amount: Float) -> PixelFunc {
        let target = targetLightness, ceiling = Self.ceiling
        let warm = PipelineColor.whiteBalanceGains(temperature: 0.1 * amount, tint: 0)
        return { c in
            let l = cbrtf(max(PipelineColor.luminance(c), 0))
            let fall = 1 - PipelineColor.smoothstep(target * 0.8, target * 1.25, l)
            // 到目標就停：已經不暗的像素（主體裡的亮衣服、穿過輪框看到的天色）不再往上推。
            let room = 3 * log2f(max(target * ceiling / max(l, 1e-3), 1))
            var v = c * exp2f(min(ev * fall, room))
            v *= RGB(repeating: 1) + (warm - RGB(repeating: 1)) * fall
            var lab = PipelineColor.toOklab(v)
            let k = 1 + 0.15 * amount * fall
            lab.y *= k
            lab.z *= k
            return PipelineColor.fromOklab(lab)
        }
    }
}

/// 遮罩影像的取樣與合成。
enum MaskSampling {
    /// 把遮罩縮放到 w×h 後取第 0 通道（0...1）。
    static func field(_ mask: CIImage, width w: Int, height h: Int) -> [Float] {
        let e = mask.extent
        let t = CGAffineTransform(translationX: -e.minX, y: -e.minY)
            .concatenating(CGAffineTransform(scaleX: Double(w) / e.width, y: Double(h) / e.height))
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        var px = [SIMD4<Float>](repeating: .zero, count: w * h)
        px.withUnsafeMutableBytes {
            LowRes.context.render(mask.clampedToExtent().transformed(by: t).cropped(to: bounds),
                                  toBitmap: $0.baseAddress!, rowBytes: w * 16, bounds: bounds,
                                  format: .RGBAf, colorSpace: nil)
        }
        return px.map { PipelineColor.clamp01($0.x) }
    }

    /// 灰階遮罩 → 涵蓋 `extent` 的 alpha 遮罩。
    static func alphaMask(from mask: CIImage, extent: CGRect, inverted: Bool = false) -> CIImage {
        let e = mask.extent
        let t = CGAffineTransform(translationX: -e.minX, y: -e.minY)
            .concatenating(CGAffineTransform(scaleX: extent.width / e.width, y: extent.height / e.height))
            .concatenating(CGAffineTransform(translationX: extent.minX, y: extent.minY))
        let fitted = mask.clampedToExtent().transformed(by: t).cropped(to: extent)
        let sign: CGFloat = inverted ? -1 : 1
        return fitted.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: sign, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: inverted ? 1 : 0),
        ]).cropped(to: extent)
    }

    static func blend(_ top: CIImage, over base: CIImage, alpha: CIImage) -> CIImage {
        top.applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: base,
            kCIInputMaskImageKey: alpha,
        ])
    }
}
