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

/// 階段順序固定（第一段：白平衡 → 曝光 → 黑白點 → 救前景 → 亮部陰影 → 對比 → 白黑 → 遮罩；第二段：Look）；相鄰的逐像素階段合併成一張查色表，空間性階段各自獨立。
/// 每個運算帶一個 `key`（參數的文字簽章），快取用它辨認「同一組參數」。
struct RenderPlan {
    struct Op {
        var fn: PixelFunc
        var key: String
        /// Lab 版本（有的話，相鄰運算合併時不必來回轉換）。
        var lab: LabFunc?
    }

    enum Step {
        case pixel([Op])
        case rescue(amount: Double)
        case shadowsHighlights(highlights: Double, shadows: Double)
        case masks([MaskAdjustment])
        case texture(Texture)

        var label: String {
            switch self {
            case .pixel: "步驟 查色表"
            case .rescue: "步驟 救前景"
            case .shadowsHighlights: "步驟 亮部陰影"
            case .masks: "步驟 遮罩"
            case .texture: "步驟 質感"
            }
        }

        /// 這個階段的參數簽章。
        var key: String {
            switch self {
            case .pixel(let ops): "px[" + ops.map(\.key).joined(separator: ",") + "]"
            case .rescue(let a): "rescue\(a)"
            case .shadowsHighlights(let h, let s): "sh\(h),\(s)"
            case .masks(let m): "masks\(m)"
            case .texture(let t): "tex\(t)"
            }
        }
    }

    private(set) var steps: [Step] = []

    var allPixelOps: [PixelFunc] {
        steps.flatMap { step -> [PixelFunc] in
            if case .pixel(let ops) = step { return ops.map(\.fn) }
            return []
        }
    }

    /// 合併後的逐像素函式（相鄰 Lab 運算只轉換一次）。
    static func fused(_ ops: [Op]) -> PixelFunc { PixelOps.composeFused(ops.map { ($0.fn, $0.lab) }) }

    var fusedPixelOp: PixelFunc {
        PixelOps.composeFused(steps.flatMap { step -> [(fn: PixelFunc, lab: LabFunc?)] in
            if case .pixel(let ops) = step { return ops.map { ($0.fn, $0.lab) } }
            return []
        })
    }

    init(correction: Correction, look: Look, application: LookApplication, delta: PhotoDelta?) {
        addCorrection(correction)
        let extra = delta?.application ?? LookApplication(strength: 0, warmth: 0, brightness: 0)
        let strength = min(max(application.strength + extra.strength, 0), 1)
        addLook(look, strength: strength)
        let warmth = application.warmth + extra.warmth
        add(PixelOps.whiteBalance(temperature: warmth * 0.6, tint: 0), "knobWarm\(warmth)", when: warmth != 0)
        let brightness = application.brightness + extra.brightness
        add(PixelOps.midtoneBrightness(brightness), "knobBright\(brightness)", when: brightness != 0)
        if let deltaLook = delta?.look { addLook(deltaLook, strength: 1) }
    }

    private mutating func add(_ op: PixelFunc?, _ key: @autoclosure () -> String, when condition: Bool = true) {
        guard condition, let op else { return }
        append(Op(fn: op, key: key(), lab: nil))
    }

    private mutating func addLab(_ lab: LabFunc?, _ key: @autoclosure () -> String, when condition: Bool = true) {
        guard condition, let lab else { return }
        append(Op(fn: PixelOps.labOp(lab), key: key(), lab: lab))
    }

    private mutating func append(_ entry: Op) {
        if case .pixel(let ops)? = steps.last {
            steps[steps.count - 1] = .pixel(ops + [entry])
        } else {
            steps.append(.pixel([entry]))
        }
    }

    private mutating func addCorrection(_ c: Correction) {
        let wb = c.whiteBalance
        add(PixelOps.whiteBalance(temperature: wb.value.temperature, tint: wb.value.tint),
            "cwb\(wb.value.temperature),\(wb.value.tint)",
            when: wb.isEnabled && (wb.value.temperature != 0 || wb.value.tint != 0))
        add(PixelOps.exposure(ev: c.exposure.value), "cexp\(c.exposure.value)", when: c.exposure.isEnabled && c.exposure.value != 0)
        let black = c.blackPoint.isEnabled ? c.blackPoint.value : 0
        let white = c.whitePoint.isEnabled ? c.whitePoint.value : 0
        add(PixelOps.blackWhite(black: black, white: white), "cbw\(black),\(white)", when: black != 0 || white != 0)
        if c.foregroundRescue.isEnabled && c.foregroundRescue.value > 0 {
            steps.append(.rescue(amount: min(c.foregroundRescue.value, 1)))
        }
        if c.tone.isEnabled {
            let t = c.tone.value
            if t.highlights != 0 || t.shadows != 0 {
                steps.append(.shadowsHighlights(highlights: t.highlights, shadows: t.shadows))
            }
            addLab(PixelOps.contrastLab(t.contrast), "ccon\(t.contrast)", when: t.contrast != 0)
            addLab(PixelOps.whitesLab(t.whites), "cwhi\(t.whites)", when: t.whites != 0)
            addLab(PixelOps.blacksLab(t.blacks), "cbla\(t.blacks)", when: t.blacks != 0)
        }
        let masks = c.masks.filter { !$0.isNeutral }
        if !masks.isEmpty { steps.append(.masks(masks)) }
    }

    private mutating func addLook(_ source: Look, strength: Double) {
        let look = source.scaled(by: strength)
        let b = look.basic
        if let lut = look.baseLUT {
            add(PixelOps.baseLUT(lut, strength: strength), "lut\(lut.title)|\(lut.size)|\(lut.data.hashValue)|\(strength)")
        }
        add(PixelOps.exposure(ev: b.exposure), "exp\(b.exposure)", when: b.exposure != 0)
        add(PixelOps.whiteBalance(temperature: b.temperature, tint: b.tint), "wb\(b.temperature),\(b.tint)",
            when: b.temperature != 0 || b.tint != 0)
        if b.highlights != 0 || b.shadows != 0 {
            steps.append(.shadowsHighlights(highlights: b.highlights, shadows: b.shadows))
        }
        addLab(PixelOps.contrastLab(b.contrast), "con\(b.contrast)", when: b.contrast != 0)
        addLab(PixelOps.whitesLab(b.whites), "whi\(b.whites)", when: b.whites != 0)
        addLab(PixelOps.blacksLab(b.blacks), "bla\(b.blacks)", when: b.blacks != 0)
        addLab(PixelOps.vibranceLab(b.vibrance), "vib\(b.vibrance)", when: b.vibrance != 0)
        addLab(PixelOps.saturationLab(b.saturation), "sat\(b.saturation)", when: b.saturation != 0)
        add(PixelOps.curves(look.curves), "curves\(look.curves)")
        addLab(PixelOps.mixerLab(look.mixer), "mixer\(look.mixer)")
        addLab(PixelOps.gradingLab(look.grading), "grade\(look.grading)")
        let masks = look.masks.filter { !$0.isNeutral }
        if !masks.isEmpty { steps.append(.masks(masks)) }
        if !look.texture.isNeutral { steps.append(.texture(look.texture)) }
    }
}
