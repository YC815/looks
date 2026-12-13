import Foundation

extension Look {
    /// 去色不隨強度縮放：飽和度在 −0.9…−1 之間，縮放係數由 s 平滑地回到 1，−1（完全去色）時恆為 1。
    /// 其餘範圍維持線性乘 s，因此 s = 1、s = 0 的輸出與舊行為一致。
    static func scaledSaturation(_ saturation: Double, strength s: Double) -> Double {
        let t = min(max((-saturation - 0.9) / 0.1, 0), 1)
        let keep = t * t * (3 - 2 * t)
        return saturation * (s + (1 - s) * keep)
    }

    /// 強度 s：每個參數乘 s（完全去色的飽和度除外，見 `scaledSaturation`）；曲線控制點往對角線內插；色環 amount 乘 s。baseLUT 的內插在像素運算內處理。
    func scaled(by strength: Double) -> Look {
        let s = min(max(strength, 0), 1)
        var out = self
        out.basic.exposure *= s; out.basic.contrast *= s; out.basic.highlights *= s
        out.basic.shadows *= s; out.basic.whites *= s; out.basic.blacks *= s
        out.basic.temperature *= s; out.basic.tint *= s; out.basic.vibrance *= s
        out.basic.saturation = Look.scaledSaturation(basic.saturation, strength: s)
        func curve(_ pts: [CurvePoint]) -> [CurvePoint] {
            pts.map { CurvePoint(x: $0.x, y: $0.x + s * ($0.y - $0.x)) }
        }
        out.curves.luma = curve(curves.luma); out.curves.red = curve(curves.red)
        out.curves.green = curve(curves.green); out.curves.blue = curve(curves.blue)
        func band(_ b: BandAdjustment) -> BandAdjustment {
            var r = b; r.hue *= s; r.saturation *= s; r.luminance *= s
            return r
        }
        out.mixer.red = band(mixer.red); out.mixer.orange = band(mixer.orange)
        out.mixer.yellow = band(mixer.yellow); out.mixer.green = band(mixer.green)
        out.mixer.aqua = band(mixer.aqua); out.mixer.blue = band(mixer.blue)
        out.mixer.purple = band(mixer.purple); out.mixer.magenta = band(mixer.magenta)
        func wheel(_ w: GradingWheel) -> GradingWheel {
            var r = w; r.amount *= s; r.luminance *= s
            return r
        }
        out.grading.shadows = wheel(grading.shadows); out.grading.midtones = wheel(grading.midtones)
        out.grading.highlights = wheel(grading.highlights); out.grading.balance *= s
        out.texture.grain *= s; out.texture.vignette *= s; out.texture.clarity *= s; out.texture.dehaze *= s
        out.masks = masks.map { m in
            var r = m
            r.exposure *= s; r.contrast *= s; r.saturation *= s; r.temperature *= s
            return r
        }
        return out
    }
}

extension Texture {
    var isNeutral: Bool { grain == 0 && vignette == 0 && clarity == 0 && dehaze == 0 }
}

extension MaskAdjustment {
    var isNeutral: Bool { exposure == 0 && contrast == 0 && saturation == 0 && temperature == 0 }
}

/// 階段順序固定；相鄰的逐像素階段合併成一張查色表，空間性階段各自獨立。
struct RenderPlan {
    enum Step {
        case pixel([PixelFunc])
        case rescue(amount: Double)
        case shadowsHighlights(highlights: Double, shadows: Double)
        case masks([MaskAdjustment])
        case texture(Texture)
    }

    private(set) var steps: [Step] = []

    var allPixelOps: [PixelFunc] {
        steps.flatMap { step -> [PixelFunc] in
            if case .pixel(let ops) = step { return ops }
            return []
        }
    }

    init(correction: Correction, look: Look, application: LookApplication, delta: PhotoDelta?) {
        addCorrection(correction)
        let extra = delta?.application ?? LookApplication(strength: 0, warmth: 0, brightness: 0)
        let strength = min(max(application.strength + extra.strength, 0), 1)
        addLook(look, strength: strength)
        add(PixelOps.whiteBalance(temperature: (application.warmth + extra.warmth) * 0.6, tint: 0),
            when: application.warmth + extra.warmth != 0)
        add(PixelOps.midtoneBrightness(application.brightness + extra.brightness),
            when: application.brightness + extra.brightness != 0)
        if let deltaLook = delta?.look { addLook(deltaLook, strength: 1) }
    }

    private mutating func add(_ op: PixelFunc?, when condition: Bool = true) {
        guard condition, let op else { return }
        if case .pixel(let ops)? = steps.last {
            steps[steps.count - 1] = .pixel(ops + [op])
        } else {
            steps.append(.pixel([op]))
        }
    }

    private mutating func addCorrection(_ c: Correction) {
        let wb = c.whiteBalance
        add(PixelOps.whiteBalance(temperature: wb.value.temperature, tint: wb.value.tint),
            when: wb.isEnabled && (wb.value.temperature != 0 || wb.value.tint != 0))
        add(PixelOps.exposure(ev: c.exposure.value), when: c.exposure.isEnabled && c.exposure.value != 0)
        let hasBW = (c.blackPoint.isEnabled && c.blackPoint.value != 0) || (c.whitePoint.isEnabled && c.whitePoint.value != 0)
        add(PixelOps.blackWhite(black: c.blackPoint.isEnabled ? c.blackPoint.value : 0,
                                white: c.whitePoint.isEnabled ? c.whitePoint.value : 0), when: hasBW)
        if c.foregroundRescue.isEnabled && c.foregroundRescue.value > 0 {
            steps.append(.rescue(amount: min(c.foregroundRescue.value, 1)))
        }
    }

    private mutating func addLook(_ source: Look, strength: Double) {
        let look = source.scaled(by: strength)
        let b = look.basic
        if let lut = look.baseLUT { add(PixelOps.baseLUT(lut, strength: strength)) }
        add(PixelOps.exposure(ev: b.exposure), when: b.exposure != 0)
        add(PixelOps.whiteBalance(temperature: b.temperature, tint: b.tint), when: b.temperature != 0 || b.tint != 0)
        if b.highlights != 0 || b.shadows != 0 {
            steps.append(.shadowsHighlights(highlights: b.highlights, shadows: b.shadows))
        }
        add(PixelOps.contrast(b.contrast), when: b.contrast != 0)
        add(PixelOps.whites(b.whites), when: b.whites != 0)
        add(PixelOps.blacks(b.blacks), when: b.blacks != 0)
        add(PixelOps.vibrance(b.vibrance), when: b.vibrance != 0)
        add(PixelOps.saturation(b.saturation), when: b.saturation != 0)
        add(PixelOps.curves(look.curves))
        add(PixelOps.mixer(look.mixer))
        add(PixelOps.grading(look.grading))
        let masks = look.masks.filter { !$0.isNeutral }
        if !masks.isEmpty { steps.append(.masks(masks)) }
        if !look.texture.isNeutral { steps.append(.texture(look.texture)) }
    }
}
