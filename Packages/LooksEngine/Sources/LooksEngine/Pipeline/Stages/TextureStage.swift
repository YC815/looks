import CoreImage
import Foundation
import simd

enum TextureStage {
    typealias RGB = PipelineColor.RGB
    private static let lumaWeights = RGB(0.2289746, 0.6917385, 0.0792869)

    /// 順序：去霧 → 清晰度 → 暗角 → 顆粒。
    static func apply(_ image: CIImage, _ t: Texture, ctx: StageContext) -> CIImage {
        var result = image
        var ctx = ctx
        if t.dehaze != 0 {
            result = dehaze(result, amount: Float(min(max(t.dehaze, -1), 1)), ctx: ctx)
            ctx.key += "/dehaze\(t.dehaze)"
        }
        if t.clarity != 0 { result = clarity(result, amount: Float(min(max(t.clarity, -1), 1)), ctx: ctx) }
        if t.vignette != 0 { result = vignette(result, amount: Float(min(max(t.vignette, -1), 1))) }
        if t.grain != 0 { result = grain(result, amount: Float(min(max(t.grain, 0), 1))) }
        return result
    }

    private static func toEncoded(_ i: CIImage) -> CIImage { i.applyingFilter("CILinearToSRGBToneCurve") }
    private static func toLinear(_ i: CIImage) -> CIImage { i.applyingFilter("CISRGBToneCurveToLinear") }

    // MARK: 清晰度

    /// 編碼空間的 unsharp：引導濾波的大半徑底圖當基底，邊緣處細節趨近 0，所以沒有光暈。
    private struct ClarityField {
        var base: [Float]
        var width: Int
        var height: Int
    }

    static func clarity(_ image: CIImage, amount: Float, ctx: StageContext) -> CIImage {
        let field = ctx.upstreamField("clarbase") { () -> ClarityField in
            let low = ctx.sample(image)
            let w = low.width, h = low.height
            let luma = low.pixels.map { px -> Float in
                let e = PipelineColor.encode(RGB(px.x, px.y, px.z))
                return simd_dot(e, lumaWeights)
            }
            let base = Filters.guided(guide: luma, src: luma, w, h, radius: max(8, max(w, h) / 12), eps: 0.02)
            return ClarityField(base: base, width: w, height: h)
        }
        let w = field.width, h = field.height, base = field.base
        let extent = image.extent
        let k = amount * 0.8
        let negBase = LowRes.image(width: w, height: h, pixels: base.map { SIMD4(-k * $0, -k * $0, -k * $0, 0) },
                                   extent: extent)
        let c = lumaWeights * k
        let boosted = toEncoded(image).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: CGFloat(1 + c.x), y: CGFloat(c.y), z: CGFloat(c.z), w: 0),
            "inputGVector": CIVector(x: CGFloat(c.x), y: CGFloat(1 + c.y), z: CGFloat(c.z), w: 0),
            "inputBVector": CIVector(x: CGFloat(c.x), y: CGFloat(c.y), z: CGFloat(1 + c.z), w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        ])
        let sum = boosted.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: negBase])
        return toLinear(sum)
    }

    // MARK: 去霧

    /// 去霧的上游統計：空氣光、暗通道、亮度。不隨去霧量變。
    private struct HazeField {
        var airlight: RGB
        var dark: [Float]
        var luma: [Float]
        var width: Int
        var height: Int
    }

    static func dehaze(_ image: CIImage, amount d: Float, ctx: StageContext) -> CIImage {
        guard d > 0 else { return addHaze(image, amount: -d) }
        let field = ctx.upstreamField("hazefield") { () -> HazeField in
            let low = ctx.sample(image)
            let w = low.width, h = low.height
            let airlight = estimateAirlight(low)
            let ratio = low.pixels.map { px in min(px.x / airlight.x, px.y / airlight.y, px.z / airlight.z) }
            let dark = Filters.minimum(ratio, w, h, max(2, max(w, h) / 128))
            let luma = low.pixels.map { simd_dot(PipelineColor.encode(RGB($0.x, $0.y, $0.z)), lumaWeights) }
            return HazeField(airlight: airlight, dark: dark, luma: luma, width: w, height: h)
        }
        let w = field.width, h = field.height
        let extent = image.extent
        let airlight = field.airlight, dark = field.dark, luma = field.luma
        let omega = 0.6 * d
        // 透射率圖：只取決於上游欄位與去霧量。拖動其他參數時（草稿渲染）沿用上一次完整品質的結果。
        let t = ctx.upstreamField("hazet\(d)") { () -> [Float] in
            let rough = dark.map { 1 - omega * min(max($0, 0), 1) }
            return Filters.guided(guide: luma, src: rough, w, h, radius: max(4, max(w, h) / 20), eps: 0.001)
                .map { min(max($0, 0.5), 1) }
        }
        let gain = LowRes.image(width: w, height: h, pixels: t.map { SIMD4(1 / $0, 1 / $0, 1 / $0, 1) },
                                extent: extent)
        let offset = LowRes.image(width: w, height: h, pixels: t.map {
            let k = 1 - 1 / $0
            return SIMD4(airlight.x * k, airlight.y * k, airlight.z * k, 0)
        }, extent: extent)
        return image.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: gain])
            .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: offset])
    }

    private static func estimateAirlight(_ low: LowRes) -> RGB {
        let minChannel = low.pixels.map { min($0.x, $0.y, $0.z) }
        let dark = Filters.minimum(minChannel, low.width, low.height, max(2, max(low.width, low.height) / 128))
        // 暗通道最亮的 1‰ 像素的平均色。只要前 k 名：依值由大到小、同值依索引由小到大（與完整排序同序），不排整張圖。
        let k = max(1, dark.count / 1000)
        var best: [(value: Float, index: Int)] = []
        best.reserveCapacity(k + 1)
        for (i, v) in dark.enumerated() {
            if best.count == k, v <= best[k - 1].value { continue }
            var at = best.count
            while at > 0 && best[at - 1].value < v { at -= 1 }
            best.insert((v, i), at: at)
            if best.count > k { best.removeLast() }
        }
        var sum = RGB.zero
        for entry in best { sum += RGB(low.pixels[entry.index].x, low.pixels[entry.index].y, low.pixels[entry.index].z) }
        let a = sum / Float(best.count)
        return simd_clamp(a, RGB(repeating: 0.2), RGB(repeating: 1))
    }

    /// 負的去霧：往空氣光方向均勻混合。
    private static func addHaze(_ image: CIImage, amount: Float) -> CIImage {
        let t = CGFloat(1 - 0.4 * amount)
        let bias = 0.8 * (1 - t)
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: t, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: t, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: t, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 0),
        ])
    }

    // MARK: 暗角

    /// 正值變暗。中心不動，往四角以平滑曲線衰減到 −1.5 EV × amount。
    static func vignette(_ image: CIImage, amount: Float) -> CIImage {
        let n = 128
        var px = [SIMD4<Float>](repeating: .zero, count: n * n)
        for j in 0..<n {
            for i in 0..<n {
                let x = (Float(i) + 0.5) / Float(n) * 2 - 1, y = (Float(j) + 0.5) / Float(n) * 2 - 1
                let r = hypotf(x, y) / sqrtf(2)
                let g = exp2f(-1.5 * amount * PipelineColor.smoothstep(0.3, 1, r))
                px[j * n + i] = SIMD4(g, g, g, 1)
            }
        }
        let map = LowRes.image(width: n, height: n, pixels: px, extent: image.extent)
        return image.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: map])
    }

    // MARK: 顆粒

    /// 固定種子（CIRandomGenerator）的單色雜訊，以柔光疊在編碼空間；柔光讓中間調最強、兩端最弱。
    static func grain(_ image: CIImage, amount: Float) -> CIImage {
        let amp = CGFloat(0.6 * amount)
        let bias = 0.5 - 0.5 * amp
        let noise = CIFilter(name: "CIRandomGenerator")!.outputImage!.cropped(to: image.extent)
            .settingAlphaOne(in: image.extent)
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: amp, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: amp, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: amp, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 1),
            ])
        let mixed = noise.applyingFilter("CISoftLightBlendMode", parameters: [
            kCIInputBackgroundImageKey: toEncoded(image),
        ])
        return toLinear(mixed.cropped(to: image.extent))
    }
}
