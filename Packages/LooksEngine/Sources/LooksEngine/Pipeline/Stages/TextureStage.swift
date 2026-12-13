import CoreImage
import Foundation
import simd

enum TextureStage {
    typealias RGB = PipelineColor.RGB
    private static let lumaWeights = RGB(0.2289746, 0.6917385, 0.0792869)

    /// 順序：去霧 → 清晰度 → 暗角 → 顆粒。
    static func apply(_ image: CIImage, _ t: Texture) -> CIImage {
        var result = image
        if t.dehaze != 0 { result = dehaze(result, amount: Float(min(max(t.dehaze, -1), 1))) }
        if t.clarity != 0 { result = clarity(result, amount: Float(min(max(t.clarity, -1), 1))) }
        if t.vignette != 0 { result = vignette(result, amount: Float(min(max(t.vignette, -1), 1))) }
        if t.grain != 0 { result = grain(result, amount: Float(min(max(t.grain, 0), 1))) }
        return result
    }

    private static func toEncoded(_ i: CIImage) -> CIImage { i.applyingFilter("CILinearToSRGBToneCurve") }
    private static func toLinear(_ i: CIImage) -> CIImage { i.applyingFilter("CISRGBToneCurveToLinear") }

    // MARK: 清晰度

    /// 編碼空間的 unsharp：引導濾波的大半徑底圖當基底，邊緣處細節趨近 0，所以沒有光暈。
    static func clarity(_ image: CIImage, amount: Float) -> CIImage {
        let low = LowRes.sample(image)
        let w = low.width, h = low.height
        let luma = low.pixels.map { px -> Float in
            let e = PipelineColor.encode(RGB(px.x, px.y, px.z))
            return simd_dot(e, lumaWeights)
        }
        let base = Filters.guided(guide: luma, src: luma, w, h, radius: max(8, max(w, h) / 12), eps: 0.02)
        let k = amount * 0.8
        let negBase = LowRes.image(width: w, height: h, pixels: base.map { SIMD4(-k * $0, -k * $0, -k * $0, 0) },
                                   extent: low.extent)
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

    static func dehaze(_ image: CIImage, amount d: Float) -> CIImage {
        guard d > 0 else { return addHaze(image, amount: -d) }
        let low = LowRes.sample(image)
        let w = low.width, h = low.height
        let airlight = estimateAirlight(low)
        let ratio = low.pixels.map { px in min(px.x / airlight.x, px.y / airlight.y, px.z / airlight.z) }
        let dark = Filters.minimum(ratio, w, h, max(2, max(w, h) / 128))
        let luma = low.pixels.map { simd_dot(PipelineColor.encode(RGB($0.x, $0.y, $0.z)), lumaWeights) }
        let omega = 0.6 * d
        let rough = dark.map { 1 - omega * min(max($0, 0), 1) }
        let t = Filters.guided(guide: luma, src: rough, w, h, radius: max(4, max(w, h) / 20), eps: 0.001)
            .map { min(max($0, 0.5), 1) }
        let gain = LowRes.image(width: w, height: h, pixels: t.map { SIMD4(1 / $0, 1 / $0, 1 / $0, 1) },
                                extent: low.extent)
        let offset = LowRes.image(width: w, height: h, pixels: t.map {
            let k = 1 - 1 / $0
            return SIMD4(airlight.x * k, airlight.y * k, airlight.z * k, 0)
        }, extent: low.extent)
        return image.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: gain])
            .applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: offset])
    }

    private static func estimateAirlight(_ low: LowRes) -> RGB {
        let minChannel = low.pixels.map { min($0.x, $0.y, $0.z) }
        let dark = Filters.minimum(minChannel, low.width, low.height, max(2, max(low.width, low.height) / 128))
        let order = dark.indices.sorted { dark[$0] > dark[$1] }.prefix(max(1, dark.count / 1000))
        var sum = RGB.zero
        for i in order { sum += RGB(low.pixels[i].x, low.pixels[i].y, low.pixels[i].z) }
        let a = sum / Float(order.count)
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
