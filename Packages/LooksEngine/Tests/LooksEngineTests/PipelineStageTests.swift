import CoreImage
import simd
import Foundation
import Testing
@testable import LooksEngine

private func render(_ image: CIImage, look: Look = .neutral, correction: Correction = .neutral,
                    application: LookApplication = LookApplication(), delta: PhotoDelta? = nil,
                    masks: MaskSet = .none) -> CIImage {
    Renderer().render(image, correction: correction, look: look, application: application,
                      delta: delta, masks: masks)
}

private func meanAbsDiff(_ a: [UInt8], _ b: [UInt8]) -> Double {
    Double(zip(a, b).map { abs(Int($0) - Int($1)) }.reduce(0, +)) / Double(a.count)
}

private func randomColors(_ n: Int, seed: UInt64 = 7) -> [PipelineColor.RGB] {
    var g = SeededGenerator(state: seed)
    return (0..<n).map { _ in
        PipelineColor.RGB(Float.random(in: 0...1, using: &g), Float.random(in: 0...1, using: &g),
                          Float.random(in: 0...1, using: &g))
    }
}

// MARK: A1

@Test func a1_neutralValuesDoNotChangeImage() {
    let image = gradientImage()
    let reference = bitmap(image).bytes
    var look = Look.neutral
    look.curves.luma = [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)]
    look.curves.red = [CurvePoint(x: 0.3, y: 0.3), CurvePoint(x: 0.7, y: 0.7)]
    look.mixer.blue.hue = 0
    look.grading.shadows.hue = 200
    look.masks = [MaskAdjustment(kind: .linear), MaskAdjustment(kind: .radial)]
    let n = 9
    var identity = [Float]()
    for b in 0..<n { for g in 0..<n { for r in 0..<n {
        identity += [Float(r), Float(g), Float(b)].map { $0 / Float(n - 1) }
    } } }
    look.baseLUT = CubeLUT(size: n, data: identity)
    var correction = Correction.neutral
    correction.whiteBalance = CorrectionStep(WhiteBalance())
    let result = bitmap(render(image, look: look, correction: correction)).bytes
    #expect(zip(reference, result).map { abs(Int($0) - Int($1)) }.max()! <= 2)
}

@Test func a1_everyPixelOpIsIdentityAtZero() {
    let ops: [(String, PixelFunc)] = [
        ("exposure", PixelOps.exposure(ev: 0)), ("wb", PixelOps.whiteBalance(temperature: 0, tint: 0)),
        ("bw", PixelOps.blackWhite(black: 0, white: 0)), ("contrast", PixelOps.contrast(0)),
        ("whites", PixelOps.whites(0)), ("blacks", PixelOps.blacks(0)),
        ("saturation", PixelOps.saturation(0)), ("vibrance", PixelOps.vibrance(0)),
        ("brightness", PixelOps.midtoneBrightness(0)),
    ]
    for (name, op) in ops {
        for c in randomColors(300) {
            let d = simd_reduce_max(simd_abs(op(c) - c))
            #expect(d < 0.002, "\(name)")
        }
    }
}

@Test func a1_stageStepsAreSkippedWhenNeutral() {
    let plan = RenderPlan(correction: .neutral, look: .neutral, application: LookApplication(), delta: nil)
    #expect(plan.steps.isEmpty)
}

// MARK: A2

@Test func a2_extremeParametersStayFinite() {
    let (image, subject, sky) = backlitScene(64)
    let masks = MaskSet(subject: subject, sky: sky)
    var g = SeededGenerator(state: 99)
    for sign in [-1.0, 1.0, 50.0, -50.0] {
        var look = Look(name: "extreme")
        look.basic.exposure = sign * 8
        look.basic.contrast = sign; look.basic.highlights = sign; look.basic.shadows = sign
        look.basic.whites = sign; look.basic.blacks = sign; look.basic.temperature = sign
        look.basic.tint = sign; look.basic.vibrance = sign; look.basic.saturation = sign
        look.curves.luma = (0..<8).map { _ in CurvePoint(x: .random(in: -0.5...1.5, using: &g), y: .random(in: -1...2, using: &g)) }
        look.curves.red = (0..<8).map { _ in CurvePoint(x: .random(in: 0...1, using: &g), y: .random(in: 0...1, using: &g)) }
        let band = { () -> BandAdjustment in var b = BandAdjustment(); b.hue = sign; b.saturation = sign; b.luminance = sign; return b }
        look.mixer.red = band(); look.mixer.orange = band(); look.mixer.yellow = band(); look.mixer.green = band()
        look.mixer.aqua = band(); look.mixer.blue = band(); look.mixer.purple = band(); look.mixer.magenta = band()
        for k in 0..<3 {
            var w = GradingWheel(); w.hue = 400 * sign; w.amount = sign; w.luminance = sign
            switch k { case 0: look.grading.shadows = w; case 1: look.grading.midtones = w; default: look.grading.highlights = w }
        }
        look.grading.balance = sign
        look.texture.grain = sign; look.texture.vignette = sign; look.texture.clarity = sign; look.texture.dehaze = sign
        for kind in [MaskKind.subject, .background, .sky, .linear, .radial] {
            var m = MaskAdjustment(kind: kind)
            m.exposure = sign * 3; m.contrast = sign; m.saturation = sign; m.temperature = sign
            m.feather = sign; m.radiusX = sign; m.radiusY = 0
            look.masks.append(m)
        }
        var correction = Correction.neutral
        correction.whiteBalance = CorrectionStep(WhiteBalance(temperature: sign, tint: sign))
        correction.exposure = CorrectionStep(sign * 5)
        correction.blackPoint = CorrectionStep(sign * 0.3)
        correction.whitePoint = CorrectionStep(sign * 0.3)
        correction.foregroundRescue = CorrectionStep(1)
        let out = render(image, look: look, correction: correction,
                         application: LookApplication(strength: 1, warmth: sign, brightness: sign), masks: masks)
        let px = floatPixels(out)
        #expect(px.allSatisfy { $0.isFinite }, "NaN／Inf，sign \(sign)")
        #expect(px.min()! >= -0.0001, "出現負值，sign \(sign)")
    }
}

// MARK: A3

@Test func a3_curvesAreAlwaysMonotone() {
    var g = SeededGenerator(state: 2024)
    for _ in 0..<300 {
        let n = Int.random(in: 1...8, using: &g)
        let points = (0..<n).map { _ in CurvePoint(x: .random(in: 0...1, using: &g), y: .random(in: 0...1, using: &g)) }
        let table = CurveTable.build(points)
        #expect(table.values.count == 256)
        for i in 1..<256 { #expect(table.values[i] >= table.values[i - 1] - 1e-6) }
        #expect(table.values.allSatisfy { $0 >= 0 && $0 <= 1 })
    }
}

@Test func a3_curvePassesThroughControlPointsOfMonotoneData() {
    let table = CurveTable.build([CurvePoint(x: 0, y: 0), CurvePoint(x: 0.25, y: 0.15),
                                  CurvePoint(x: 0.75, y: 0.9), CurvePoint(x: 1, y: 1)])
    #expect(abs(table(0.25) - 0.15) < 0.01)
    #expect(abs(table(0.75) - 0.9) < 0.01)
    #expect(CurveTable.build([]).values == CurveTable.identity.values)
}

// MARK: A4、A5

@Test func a4_mixerOnlyAffectsTargetBand() {
    let patches: [Patch] = [(230, 30, 30), (240, 140, 25), (25, 80, 230), (128, 128, 128)]
    let image = patchImage(patches)
    var look = Look.neutral
    look.mixer.blue.hue = 1
    look.mixer.blue.saturation = 0.8
    look.mixer.blue.luminance = 0.5
    let before = patchColors(image, count: 4), after = patchColors(render(image, look: look), count: 4)
    #expect(maxDiff(before[0], after[0]) <= 1, "紅")
    #expect(maxDiff(before[1], after[1]) <= 1, "橙")
    #expect(maxDiff(before[3], after[3]) <= 1, "灰")
    #expect(maxDiff(before[2], after[2]) >= 10, "藍應該改變")
}

@Test func a5_gradingShadowsLeaveHighlightsAlone() {
    let patches: [Patch] = [(250, 250, 250), (245, 235, 140), (245, 205, 215), (30, 30, 35), (70, 60, 60)]
    for p in patches.prefix(3) {
        let lab = PipelineColor.toOklab(PipelineColor.decode(PipelineColor.RGB(Float(p.r), Float(p.g), Float(p.b)) / 255))
        #expect(lab.x > 0.8)
    }
    let image = patchImage(patches)
    var look = Look.neutral
    look.grading.shadows.hue = 230
    look.grading.shadows.amount = 1
    let before = patchColors(image, count: 5), after = patchColors(render(image, look: look), count: 5)
    for k in 0..<3 { #expect(maxDiff(before[k], after[k]) <= 1, "亮色塊 \(k)") }
    #expect(maxDiff(before[3], after[3]) >= 8, "暗色塊應該改變")
}

// MARK: A6

private func richLook() -> Look {
    var look = Look(name: "rich")
    look.basic.exposure = 0.4; look.basic.contrast = 0.3; look.basic.saturation = 0.3
    look.basic.vibrance = 0.4; look.basic.temperature = 0.3
    look.curves.luma = [CurvePoint(x: 0.25, y: 0.18), CurvePoint(x: 0.75, y: 0.85)]
    look.mixer.orange.hue = 0.4; look.mixer.blue.saturation = -0.4
    look.grading.shadows.hue = 220; look.grading.shadows.amount = 0.5
    look.grading.highlights.hue = 50; look.grading.highlights.amount = 0.4
    var n = 5
    var data = [Float]()
    for b in 0..<n { for g in 0..<n { for r in 0..<n { data += [Float(r), Float(g), Float(b)].map { min($0 / 4 * 1.1, 1) } } } }
    look.baseLUT = CubeLUT(size: n, data: data)
    n = 0
    return look
}

@Test func a6_strengthZeroIsNoLookAndOneIsFullLook() {
    let image = gradientImage()
    let look = richLook()
    let original = bitmap(image).bytes
    let none = bitmap(render(image, application: LookApplication())).bytes
    let zero = bitmap(render(image, look: look, application: LookApplication(strength: 0))).bytes
    #expect(zip(none, zero).map { abs(Int($0) - Int($1)) }.max()! <= 1)
    #expect(zip(original, zero).map { abs(Int($0) - Int($1)) }.max()! <= 2)
    #expect(look.scaled(by: 1) == look)
    let full = bitmap(render(image, look: look)).bytes
    #expect(meanAbsDiff(original, full) > 3)
}

@Test func a6_strengthIsMonotone() {
    let image = gradientImage()
    let look = richLook()
    let original = bitmap(image).bytes
    var last = -1.0
    for s in [0.0, 0.25, 0.5, 0.75, 1.0] {
        let out = bitmap(render(image, look: look, application: LookApplication(strength: s))).bytes
        let d = meanAbsDiff(original, out)
        #expect(d > last, "強度 \(s)")
        last = d
    }
}

// MARK: 其他像素階段

@Test func warmthAndBrightnessKnobs() {
    let image = patchImage([(128, 128, 128)])
    let warm = patchColors(render(image, application: LookApplication(warmth: 1)), count: 1)[0]
    let cool = patchColors(render(image, application: LookApplication(warmth: -1)), count: 1)[0]
    #expect(warm[0] > warm[2] && cool[2] > cool[0])
    let bright = patchColors(render(image, application: LookApplication(brightness: 1)), count: 1)[0]
    #expect(bright[1] > 128)
    let ends = patchImage([(0, 0, 0), (255, 255, 255)])
    let c = patchColors(render(ends, application: LookApplication(brightness: 1)), count: 2)
    #expect(c[0] == [0, 0, 0] && c[1] == [255, 255, 255])
}

@Test func correctionStepsRespectToggle() {
    let image = patchImage([(100, 100, 100)])
    var c = Correction.neutral
    c.exposure = CorrectionStep(1.0)
    let on = patchColors(render(image, correction: c), count: 1)[0][0]
    c.exposure.isEnabled = false
    let off = patchColors(render(image, correction: c), count: 1)[0][0]
    #expect(on > off && off == 100)
    var bw = Correction.neutral
    bw.blackPoint = CorrectionStep(0.02)
    #expect(patchColors(render(patchImage([(40, 40, 40)]), correction: bw), count: 1)[0][0] < 40)
}

@Test func basicSlidersMoveInExpectedDirection() {
    let image = patchImage([(60, 60, 60), (128, 128, 128), (200, 200, 200), (200, 120, 90)])
    func result(_ edit: (inout Look) -> Void) -> [[Int]] {
        var look = Look.neutral
        edit(&look)
        return patchColors(render(image, look: look), count: 4)
    }
    let base = patchColors(image, count: 4)
    #expect(result { $0.basic.whites = 1 }[2][0] > base[2][0])
    #expect(result { $0.basic.blacks = 1 }[0][0] > base[0][0])
    #expect(result { $0.basic.contrast = 1 }[0][0] < base[0][0])
    #expect(result { $0.basic.contrast = 1 }[2][0] > base[2][0])
    let sat = result { $0.basic.saturation = -1 }[3]
    #expect(maxDiff([sat[0]], [sat[2]]) < 6)
    let tint = result { $0.basic.tint = 1 }[1]
    #expect(tint[1] < tint[0])
}

@Test func baseLUTInterpolatesInOklabByStrength() {
    // 把所有顏色映到一個固定的暗色
    let n = 2
    let lut = CubeLUT(size: n, data: Array(repeating: 0.1, count: n * n * n * 3))
    var look = Look.neutral
    look.baseLUT = lut
    let image = patchImage([(200, 200, 200)])
    let full = patchColors(render(image, look: look), count: 1)[0][0]
    let half = patchColors(render(image, look: look, application: LookApplication(strength: 0.5)), count: 1)[0][0]
    #expect(abs(full - 26) <= 2)
    #expect(half > full && half < 200)
}

// MARK: 空間性階段

@Test func shadowsHighlightsAreLocalAndSafe() {
    let (image, _, _) = backlitScene(128)
    var look = Look.neutral
    look.basic.shadows = 1
    let out = render(image, look: look)
    let a = bitmap(image), b = bitmap(out)
    let center = (64 * 128 + 64) * 4
    #expect(b.bytes[center] > a.bytes[center])
    look.basic.shadows = 0; look.basic.highlights = -1
    let c = bitmap(render(image, look: look))
    let sky = (8 * 128 + 20) * 4
    #expect(c.bytes[sky] < a.bytes[sky])
}

@Test func foregroundRescueLiftsSubjectAndKeepsSky() {
    let (image, subject, sky) = backlitScene(128)
    var c = Correction.neutral
    c.foregroundRescue = CorrectionStep(1)
    let masks = MaskSet(subject: subject, sky: sky)
    let out = bitmap(render(image, correction: c, masks: masks))
    let src = bitmap(image)
    let center = (n3(128) * 128 + 64) * 4
    #expect(out.bytes[center + 1] > src.bytes[center + 1] + 25, "主體應該提亮")
    let skyPx = (10 * 128 + 10) * 4
    #expect(abs(Int(out.bytes[skyPx]) - Int(src.bytes[skyPx])) <= 2, "天空不動")
    let ground = (120 * 128 + 5) * 4
    #expect(abs(Int(out.bytes[ground]) - Int(src.bytes[ground])) <= 2, "遠離主體的背景不動")
    // 沒有遮罩時整個階段略過。
    let none = bitmap(render(image, correction: c))
    #expect(none.bytes == src.bytes)
}

private func n3(_ n: Int) -> Int { n * 3 / 5 }

@Test func rescueStopsAtTarget() {
    // 主體已經夠亮就不動。
    let (_, subject, _) = backlitScene(64)
    let bright = patchImage([(200, 200, 200)], size: 64)
    var c = Correction.neutral
    c.foregroundRescue = CorrectionStep(1)
    let out = bitmap(render(bright, correction: c, masks: MaskSet(subject: subject)))
    #expect(out.bytes == bitmap(bright).bytes)
}

@Test func localMasksAdjustOnlyTheirRegion() {
    let image = patchImage([(128, 128, 128)], size: 128)
    var m = MaskAdjustment(kind: .linear)
    m.centerX = 0.5; m.centerY = 0.5; m.angle = 0; m.feather = 0.05; m.exposure = 1.5
    var look = Look.neutral
    look.masks = [m]
    let out = bitmap(render(image, look: look))
    let left = (64 * 128 + 5) * 4, right = (64 * 128 + 122) * 4
    #expect(abs(Int(out.bytes[left]) - 128) <= 2)
    #expect(out.bytes[right] > 160)
    var radial = MaskAdjustment(kind: .radial)
    radial.radiusX = 0.2; radial.radiusY = 0.2; radial.feather = 0.2; radial.exposure = 1.5
    look.masks = [radial]
    let r = bitmap(render(image, look: look))
    #expect(r.bytes[(64 * 128 + 64) * 4] > 160)
    #expect(abs(Int(r.bytes[(5 * 128 + 5) * 4]) - 128) <= 2)
}

@Test func subjectAndBackgroundMasksAreComplementary() {
    let (image, subject, _) = backlitScene(64)
    var s = MaskAdjustment(kind: .subject); s.exposure = 1
    var b = MaskAdjustment(kind: .background); b.exposure = 1
    var l1 = Look.neutral; l1.masks = [s]
    var l2 = Look.neutral; l2.masks = [b]
    let masks = MaskSet(subject: subject)
    let src = bitmap(image).bytes
    let o1 = bitmap(render(image, look: l1, masks: masks)).bytes
    let o2 = bitmap(render(image, look: l2, masks: masks)).bytes
    let center = (38 * 64 + 32) * 4, corner = (60 * 64 + 2) * 4
    #expect(o1[center] > src[center] && abs(Int(o1[corner]) - Int(src[corner])) <= 1)
    #expect(o2[corner] > src[corner] && abs(Int(o2[center]) - Int(src[center])) <= 1)
    // 缺遮罩資料：略過，不當掉。
    #expect(bitmap(render(image, look: l1)).bytes == src)
}

@Test func textureStagesBehave() {
    let image = patchImage([(128, 128, 128)], size: 96)
    func out(_ edit: (inout Texture) -> Void) -> [UInt8] {
        var look = Look.neutral
        edit(&look.texture)
        return bitmap(render(image, look: look)).bytes
    }
    let src = bitmap(image).bytes
    let vignette = out { $0.vignette = 1 }
    #expect(vignette[(48 * 96 + 48) * 4] >= src[0] - 1)
    #expect(vignette[0] < src[0] - 20)
    let grain = out { $0.grain = 0.8 }
    #expect(Set(grain.enumerated().filter { $0.offset % 4 == 0 }.map { $0.element }).count > 10)
    #expect(grain == out { $0.grain = 0.8 }, "顆粒固定種子")
    let values = grain.enumerated().filter { $0.offset % 4 == 0 }.map { Double($0.element) }
    let mean = values.reduce(0, +) / Double(values.count)
    let sd = (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count)).squareRoot()
    #expect(abs(mean - 128) < 4 && sd > 4 && sd < 30, "顆粒平均 \(mean)、標準差 \(sd)")
    let flat = out { $0.clarity = 1 }
    #expect(zip(src, flat).map { abs(Int($0) - Int($1)) }.max()! <= 2, "平面不該因清晰度改變")
    let dehazed = out { $0.dehaze = 1 }
    #expect(zip(src, dehazed).map { abs(Int($0) - Int($1)) }.max()! <= 40)
    #expect(out { $0.dehaze = -1 }[0] > src[0], "負去霧加霧")
}

@Test func clarityIncreasesLocalContrastWithoutHalos() {
    let n = 128
    var bytes = [UInt8](repeating: 255, count: n * n * 4)
    for y in 0..<n { for x in 0..<n {
        let v: UInt8 = x < n / 2 ? 90 : 170
        let wiggle = UInt8(((x / 2 + y / 2) % 2) * 10)
        let i = (y * n + x) * 4
        bytes[i] = v + wiggle; bytes[i + 1] = v + wiggle; bytes[i + 2] = v + wiggle
    } }
    let image = CIImage(bitmapData: Data(bytes), bytesPerRow: n * 4, size: CGSize(width: n, height: n),
                        format: .RGBA8, colorSpace: p3Space)
    var look = Look.neutral
    look.texture.clarity = 1
    let out = bitmap(render(image, look: look)).bytes
    // 平台內的紋理對比增加
    func spread(_ b: [UInt8], x0: Int) -> Int {
        let vals = (0..<8).map { Int(b[((20) * n + x0 + $0) * 4]) }
        return vals.max()! - vals.min()!
    }
    #expect(spread(out, x0: 20) > spread(bytes, x0: 20))
    // 邊緣兩側沒有過衝：暗側最暗值不低於原本太多
    let darkSide = (0..<n).map { y in Int(out[(y * n + n / 2 - 6) * 4]) }.min()!
    #expect(darkSide >= 70)
}
