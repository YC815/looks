import Foundation
import simd

typealias PixelFunc = @Sendable (PipelineColor.RGB) -> PipelineColor.RGB
/// 在 Oklab (L, a, b) 裡作用的運算。相鄰的 Lab 運算合併時只在頭尾各轉換一次。
typealias LabFunc = @Sendable (PipelineColor.RGB) -> PipelineColor.RGB

/// 逐像素的色彩運算（線性 P3 → 線性 P3）。階段之間可以合併成一張查色表。
enum PixelOps {
    typealias RGB = PipelineColor.RGB
    private static func sat(_ x: Double, _ limit: Double = 1) -> Float { Float(min(max(x, -limit), limit)) }

    static func compose(_ ops: [PixelFunc]) -> PixelFunc {
        { c in
            var v = c
            for op in ops { v = op(v) }
            return PipelineColor.finite(v)
        }
    }

    /// 與 `compose` 相同結果，但連續的 Lab 運算之間不再轉回線性 RGB（轉換佔烘表時間的大半）。
    static func composeFused(_ ops: [(fn: PixelFunc, lab: LabFunc?)]) -> PixelFunc {
        var stages: [PixelFunc] = []
        var run: [LabFunc] = []
        func flush(into out: inout [PixelFunc]) {
            guard !run.isEmpty else { return }
            let chain = run
            out.append { c in
                var lab = PipelineColor.toOklab(c)
                for f in chain { lab = f(lab) }
                return PipelineColor.fromOklab(lab)
            }
            run = []
        }
        for op in ops {
            if let lab = op.lab { run.append(lab) } else { flush(into: &stages); stages.append(op.fn) }
        }
        flush(into: &stages)
        let final = stages
        return { c in
            var v = c
            for stage in final { v = stage(v) }
            return PipelineColor.finite(v)
        }
    }

    static func gain(_ g: RGB) -> PixelFunc { { $0 * g } }

    static func exposure(ev: Double) -> PixelFunc {
        let g = exp2f(sat(ev, 8))
        return { $0 * g }
    }

    static func whiteBalance(temperature: Double, tint: Double) -> PixelFunc {
        gain(PipelineColor.whiteBalanceGains(temperature: sat(temperature, 4), tint: sat(tint, 4)))
    }

    /// 黑點：該線性值映到 0；白點：（1 − whitePoint）映到 1。
    static func blackWhite(black: Double, white: Double) -> PixelFunc {
        let b = sat(black, 0.5)
        let top = max(1 - sat(white, 0.9), b + 0.05)
        let scale = 1 / (top - b)
        return { ($0 - RGB(repeating: b)) * scale }
    }

    // MARK: Oklab L 上的運算

    static func labOp(_ f: @escaping LabFunc) -> PixelFunc {
        { c in PipelineColor.fromOklab(f(PipelineColor.toOklab(c))) }
    }

    static func contrast(_ amount: Double) -> PixelFunc { labOp(contrastLab(amount)) }
    static func contrastLab(_ amount: Double) -> LabFunc {
        let k = sat(amount) * 1.5
        return { lab in
            let l = PipelineColor.clamp01(lab.x)
            let s = l * l * (3 - 2 * l)
            return RGB(l + k * (s - l), lab.y, lab.z)
        }
    }

    static func whites(_ amount: Double) -> PixelFunc { labOp(whitesLab(amount)) }
    static func whitesLab(_ amount: Double) -> LabFunc {
        let k = sat(amount) * 0.15
        return { RGB($0.x + k * PipelineColor.smoothstep(0.5, 1, $0.x), $0.y, $0.z) }
    }

    static func blacks(_ amount: Double) -> PixelFunc { labOp(blacksLab(amount)) }
    static func blacksLab(_ amount: Double) -> LabFunc {
        let k = sat(amount) * 0.15
        return { RGB($0.x + k * (1 - PipelineColor.smoothstep(0, 0.5, $0.x)), $0.y, $0.z) }
    }

    static func saturation(_ amount: Double) -> PixelFunc { labOp(saturationLab(amount)) }
    static func saturationLab(_ amount: Double) -> LabFunc {
        let k = 1 + sat(amount)
        return { RGB($0.x, $0.y * k, $0.z * k) }
    }

    static func vibrance(_ amount: Double) -> PixelFunc { labOp(vibranceLab(amount)) }
    static func vibranceLab(_ amount: Double) -> LabFunc {
        let v = sat(amount)
        return { lab in
            let lch = PipelineColor.labToLCh(lab)
            // 近中性像素（彩度 < 0.02 完全不動、0.07 以上全權重）的那一點色是雜訊或反光，放大只會把黑輪胎染色。
            let low = (1 - PipelineColor.smoothstep(0, 0.25, lch.y)) * neutralGuard(chroma: lch.y, lightness: lch.x)
            let skin = 1 - 0.5 * (PipelineColor.smoothstep(15, 30, lch.z) - PipelineColor.smoothstep(75, 90, lch.z))
            let k = max(1 + v * low * skin, 0)
            let c = chromaCeiling(new: darkChromaLimited(new: lch.y * k, old: lch.y, lightness: lch.x), old: lch.y)
            let s = lch.y > 1e-6 ? c / lch.y : k
            return RGB(lab.x, lab.y * s, lab.z * s)
        }
    }

    /// Application 的明暗：中間調 ±0.5 EV，兩端不動。
    static func midtoneBrightness(_ amount: Double) -> PixelFunc {
        let b = sat(amount)
        return { c in
            let l = PipelineColor.clamp01(cbrtf(max(PipelineColor.luminance(c), 0)))
            return c * exp2f(0.5 * b * 4 * l * (1 - l))
        }
    }

    // MARK: 曲線

    static func curves(_ curves: Curves) -> PixelFunc? {
        let luma = CurveTable.build(curves.luma)
        let channels = [curves.red, curves.green, curves.blue].map { CurveTable.build($0) }
        let hasLuma = !curves.luma.isEmpty
        let hasRGB = !(curves.red.isEmpty && curves.green.isEmpty && curves.blue.isEmpty)
        guard hasLuma || hasRGB else { return nil }
        return { c in
            var v = c
            if hasLuma {
                var lab = PipelineColor.toOklab(v)
                lab.x = luma(lab.x)
                v = PipelineColor.fromOklab(lab)
            }
            if hasRGB {
                let e = PipelineColor.encode(v)
                v = PipelineColor.decode(RGB(channels[0](e.x), channels[1](e.y), channels[2](e.z)))
            }
            return v
        }
    }

    // MARK: 混色器

    static let bandCenters: [Float] = [29, 60, 110, 142, 195, 264, 300, 345]

    /// 8 個色帶的平滑權重（餘弦過渡，相鄰兩帶總和為 1，其他為 0）。
    static func bandWeights(hue: Float) -> SIMD8<Float> {
        var weights = SIMD8<Float>(repeating: 0)
        let centers = bandCenters
        var h = hue.truncatingRemainder(dividingBy: 360)
        if h < 0 { h += 360 }
        if h < centers[0] { h += 360 }
        for i in 0..<8 {
            let c0 = centers[i]
            let c1 = i == 7 ? centers[0] + 360 : centers[i + 1]
            guard h >= c0 && h < c1 else { continue }
            let w = 0.5 * (1 + cosf(.pi * (h - c0) / (c1 - c0)))
            weights[i] = w
            weights[(i + 1) % 8] = 1 - w
            break
        }
        return weights
    }

    /// 近中性像素的淡出，混色器與鮮豔度共用：亮處彩度 0.02 以下為 0、0.07 以上為 1；
    /// 暗處（Oklab L ≤ 0.3）門檻上移到 0.035／0.09，因為深色物體（黑輪胎、柏油）的一點色偏在暗處最顯眼，不該被放大。
    static func neutralGuard(chroma c: Float, lightness l: Float) -> Float {
        let dark = 1 - PipelineColor.smoothstep(0.3, 0.6, l)
        return PipelineColor.smoothstep(0.02 + 0.015 * dark, 0.07 + 0.02 * dark, c)
    }

    /// 中暗處低彩度像素的彩度放大上限：深色物體（輪胎、輪框、柏油）帶的那一點色偏多半是天空光，
    /// 被鮮豔度或混色器放大會變成看得見的顏色（IMG_1087 的輪框變飽和藍）。
    /// 這類像素的彩度不放大。不設「最多幾倍」是因為鮮豔度、混色器各自套一次會連乘（各 1.15 倍連乘飽和度後實測 1.39 倍）。
    /// 權重 = 暗（L 0.45 以下全權重、0.65 以上不管）× 低彩度（原彩度 0.12 以下全權重、0.22 以上不管）。
    /// 深而飽和的顏色是內容，照常調；減彩度（new < old）不受影響。
    static func darkChromaLimited(new: Float, old: Float, lightness l: Float) -> Float {
        guard new > old else { return new }
        let dark = 1 - PipelineColor.smoothstep(0.45, 0.65, l)
        let lowChroma = 1 - PipelineColor.smoothstep(0.12, 0.22, old)
        return new + (old - new) * dark * lowChroma
    }

    /// 高彩度像素的放大遞減（鮮豔度、混色器共用）：放大後的彩度超過 `chromaKnee` 的部分以 tanh 壓向
    /// `chromaKnee + chromaSoftness`。彩度本來就高的像素（淺藍車衣 0.08 放大 1.6 倍變電光藍）不再被推向螢光色。
    /// 只管放大：new ≤ old 原樣；放大後不低於原值；中性值（new == old）不動。
    static let chromaKnee: Float = 0.07
    static let chromaSoftness: Float = 0.04
    static func chromaCeiling(new: Float, old: Float) -> Float {
        guard new > old, new > chromaKnee else { return new }
        let over = new - chromaKnee
        let limited = chromaKnee + chromaSoftness * tanhf(over / chromaSoftness)
        return max(old, limited)
    }

    static func mixer(_ mixer: ColorMixer) -> PixelFunc? { mixerLab(mixer).map(labOp) }
    static func mixerLab(_ mixer: ColorMixer) -> LabFunc? {
        let bands = [mixer.red, mixer.orange, mixer.yellow, mixer.green,
                     mixer.aqua, mixer.blue, mixer.purple, mixer.magenta]
        guard bands.contains(where: { $0.hue != 0 || $0.saturation != 0 || $0.luminance != 0 }) else { return nil }
        let hue = SIMD8<Float>((0..<8).map { sat(bands[$0].hue) * 30 })
        let satur = SIMD8<Float>((0..<8).map { sat(bands[$0].saturation) })
        let lum = SIMD8<Float>((0..<8).map { sat(bands[$0].luminance) * 0.25 })
        return { lab in
            let lch = PipelineColor.labToLCh(lab)
            let w = bandWeights(hue: lch.z) * neutralGuard(chroma: lch.y, lightness: lch.x)
            let dh = (w * hue).sum(), ds = (w * satur).sum(), dl = (w * lum).sum()
            if dh == 0 && ds == 0 && dl == 0 { return lab }
            let boosted = darkChromaLimited(new: lch.y * max(1 + ds, 0), old: lch.y, lightness: lch.x)
            let c = chromaCeiling(new: boosted, old: lch.y)
            let out = RGB(lch.x + dl, c, lch.z + dh)
            return PipelineColor.lchToLab(out)
        }
    }

    // MARK: 色環

    /// 暗／中／亮三個平滑權重；balance 正值讓亮部區往暗處延伸。
    static func zoneWeights(l: Float, balance: Float) -> RGB {
        let e = l + 0.2 * balance
        let shadow = 1 - PipelineColor.smoothstep(0.2, 0.55, e)
        let high = PipelineColor.smoothstep(0.45, 0.8, e)
        return RGB(shadow, max(1 - shadow - high, 0), high)
    }

    static func grading(_ g: ColorGrading) -> PixelFunc? { gradingLab(g).map(labOp) }
    static func gradingLab(_ g: ColorGrading) -> LabFunc? {
        let wheels = [g.shadows, g.midtones, g.highlights]
        guard wheels.contains(where: { $0.amount != 0 || $0.luminance != 0 }) else { return nil }
        let offsets = wheels.map { w -> SIMD2<Float> in
            let r = Float(w.hue) * .pi / 180
            let a = sat(w.amount) * 0.08
            return SIMD2(a * cosf(r), a * sinf(r))
        }
        let lums = RGB(wheels.map { sat($0.luminance) * 0.15 })
        let balance = sat(g.balance)
        return { lab in
            let w = zoneWeights(l: lab.x, balance: balance)
            var ab = SIMD2<Float>(lab.y, lab.z)
            for i in 0..<3 { ab += offsets[i] * w[i] }
            return RGB(lab.x + (w * lums).sum(), ab.x, ab.y)
        }
    }

    // MARK: baseLUT

    static func baseLUT(_ lut: CubeLUT, strength: Double) -> PixelFunc? {
        let s = Float(min(max(strength, 0), 1))
        guard s > 0, lut.size > 1, lut.data.count == lut.size * lut.size * lut.size * 3 else { return nil }
        return { c in
            let e = PipelineColor.encode(c)
            let out = PipelineColor.decode(lut.sample(e))
            if s >= 1 { return out }
            let a = PipelineColor.toOklab(c), b = PipelineColor.toOklab(out)
            return PipelineColor.fromOklab(a + (b - a) * s)
        }
    }

    // MARK: 遮罩局部調整

    static func local(_ m: MaskAdjustment) -> PixelFunc? {
        var ops: [PixelFunc] = []
        if m.temperature != 0 { ops.append(whiteBalance(temperature: m.temperature, tint: 0)) }
        if m.exposure != 0 { ops.append(exposure(ev: m.exposure)) }
        if m.contrast != 0 { ops.append(contrast(m.contrast)) }
        if m.saturation != 0 { ops.append(saturation(m.saturation)) }
        return ops.isEmpty ? nil : compose(ops)
    }
}

