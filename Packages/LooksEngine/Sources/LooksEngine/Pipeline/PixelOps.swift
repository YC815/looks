import Foundation
import simd

typealias PixelFunc = @Sendable (PipelineColor.RGB) -> PipelineColor.RGB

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

    private static func labOp(_ f: @escaping @Sendable (RGB) -> RGB) -> PixelFunc {
        { c in PipelineColor.fromOklab(f(PipelineColor.toOklab(c))) }
    }

    static func contrast(_ amount: Double) -> PixelFunc {
        let k = sat(amount) * 1.5
        return labOp { lab in
            let l = PipelineColor.clamp01(lab.x)
            let s = l * l * (3 - 2 * l)
            return RGB(l + k * (s - l), lab.y, lab.z)
        }
    }

    static func whites(_ amount: Double) -> PixelFunc {
        let k = sat(amount) * 0.15
        return labOp { RGB($0.x + k * PipelineColor.smoothstep(0.5, 1, $0.x), $0.y, $0.z) }
    }

    static func blacks(_ amount: Double) -> PixelFunc {
        let k = sat(amount) * 0.15
        return labOp { RGB($0.x + k * (1 - PipelineColor.smoothstep(0, 0.5, $0.x)), $0.y, $0.z) }
    }

    static func saturation(_ amount: Double) -> PixelFunc {
        let k = 1 + sat(amount)
        return labOp { RGB($0.x, $0.y * k, $0.z * k) }
    }

    static func vibrance(_ amount: Double) -> PixelFunc {
        let v = sat(amount)
        return labOp { lab in
            let lch = PipelineColor.labToLCh(lab)
            let low = 1 - PipelineColor.smoothstep(0, 0.25, lch.y)
            let skin = 1 - 0.5 * (PipelineColor.smoothstep(15, 30, lch.z) - PipelineColor.smoothstep(75, 90, lch.z))
            let k = max(1 + v * low * skin, 0)
            return RGB(lab.x, lab.y * k, lab.z * k)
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

    static func chromaWeight(_ c: Float) -> Float { PipelineColor.smoothstep(0.01, 0.06, c) }

    static func mixer(_ mixer: ColorMixer) -> PixelFunc? {
        let bands = [mixer.red, mixer.orange, mixer.yellow, mixer.green,
                     mixer.aqua, mixer.blue, mixer.purple, mixer.magenta]
        guard bands.contains(where: { $0.hue != 0 || $0.saturation != 0 || $0.luminance != 0 }) else { return nil }
        let hue = SIMD8<Float>((0..<8).map { sat(bands[$0].hue) * 30 })
        let satur = SIMD8<Float>((0..<8).map { sat(bands[$0].saturation) })
        let lum = SIMD8<Float>((0..<8).map { sat(bands[$0].luminance) * 0.25 })
        return { c in
            let lch = PipelineColor.toOklch(c)
            let w = bandWeights(hue: lch.z) * chromaWeight(lch.y)
            let dh = (w * hue).sum(), ds = (w * satur).sum(), dl = (w * lum).sum()
            if dh == 0 && ds == 0 && dl == 0 { return c }
            let out = RGB(lch.x + dl, lch.y * max(1 + ds, 0), lch.z + dh)
            return PipelineColor.fromOklch(out)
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

    static func grading(_ g: ColorGrading) -> PixelFunc? {
        let wheels = [g.shadows, g.midtones, g.highlights]
        guard wheels.contains(where: { $0.amount != 0 || $0.luminance != 0 }) else { return nil }
        let offsets = wheels.map { w -> SIMD2<Float> in
            let r = Float(w.hue) * .pi / 180
            let a = sat(w.amount) * 0.08
            return SIMD2(a * cosf(r), a * sinf(r))
        }
        let lums = RGB(wheels.map { sat($0.luminance) * 0.15 })
        let balance = sat(g.balance)
        return labOp { lab in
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
        let lo = RGB(lut.domainMin), hi = RGB(lut.domainMax)
        return { c in
            let e = PipelineColor.encode(c)
            let u = simd_clamp((e - lo) / (hi - lo), RGB(repeating: 0), RGB(repeating: 1))
            let out = PipelineColor.decode(lut.sample(u))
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


extension CubeLUT {
    /// 三線性取樣。`u` 為 0...1 的正規化座標。
    func sample(_ u: SIMD3<Float>) -> SIMD3<Float> {
        let n = size
        let p = u * Float(n - 1)
        let i0 = SIMD3<Int>(Int(p.x), Int(p.y), Int(p.z))
        let i1 = SIMD3<Int>(min(i0.x + 1, n - 1), min(i0.y + 1, n - 1), min(i0.z + 1, n - 1))
        let f = p - SIMD3<Float>(Float(i0.x), Float(i0.y), Float(i0.z))
        func at(_ r: Int, _ g: Int, _ b: Int) -> SIMD3<Float> {
            let i = ((b * n + g) * n + r) * 3
            return SIMD3(data[i], data[i + 1], data[i + 2])
        }
        let c00 = at(i0.x, i0.y, i0.z) * (1 - f.x) + at(i1.x, i0.y, i0.z) * f.x
        let c10 = at(i0.x, i1.y, i0.z) * (1 - f.x) + at(i1.x, i1.y, i0.z) * f.x
        let c01 = at(i0.x, i0.y, i1.z) * (1 - f.x) + at(i1.x, i0.y, i1.z) * f.x
        let c11 = at(i0.x, i1.y, i1.z) * (1 - f.x) + at(i1.x, i1.y, i1.z) * f.x
        let c0 = c00 * (1 - f.y) + c10 * f.y
        let c1 = c01 * (1 - f.y) + c11 * f.y
        return c0 * (1 - f.z) + c1 * f.z
    }
}
