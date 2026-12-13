import CoreImage
import Foundation
import Testing
@testable import LooksEngine

/// 分析 → 渲染的端到端驗收（acceptance B1、B3、B4）。
/// 兩邊的單位若不一致（Correction 的定義），這裡會失敗。

private func renderCorrected(_ scene: Scene) -> (analysis: PhotoAnalysis, pixels: [Float], original: [Float]) {
    let analysis = scene.analyze()
    let out = Renderer().render(scene.image, correction: analysis.correction, look: .neutral,
                                application: LookApplication(), delta: nil, masks: analysis.masks)
    return (analysis, floatPixels(out), floatPixels(scene.image))
}

private func luma(_ p: [Float], _ i: Int) -> Float {
    PipelineColor.luminance(SIMD3(p[i * 4], p[i * 4 + 1], p[i * 4 + 2]))
}

/// 區域平均線性亮度。`rows`、`cols` 為像素範圍。
private func meanLuma(_ p: [Float], rows: Range<Int>, cols: Range<Int>) -> Float {
    var sum: Float = 0
    for y in rows { for x in cols { sum += luma(p, y * Synthetic.width + x) } }
    return sum / Float(rows.count * cols.count)
}

/// 灰階斜坡中段的平均色差（Oklab 彩度 ×100）。
private func meanChroma(_ p: [Float]) -> Float {
    var sum: Float = 0
    var n: Float = 0
    for y in 0..<Synthetic.height {
        for x in Synthetic.width / 4..<Synthetic.width {
            let i = (y * Synthetic.width + x) * 4
            let lab = PipelineColor.toOklab(SIMD3(p[i], p[i + 1], p[i + 2]))
            sum += hypotf(lab.y, lab.z) * 100
            n += 1
        }
    }
    return sum / n
}

// B1：色偏灰階圖經「分析 → 渲染」後，中性灰色差 ≤ 3。
@Test(arguments: [0.3, -0.3, 0.4, -0.4])
func endToEndTintCastNeutralised(tint: Double) {
    let a = tint / 3
    let gains = (exp(a), exp(-2 * a), exp(a))
    let scene = Scene(name: "cast", image: Synthetic.gray(lo: 0.05, hi: 0.5, gains: gains),
                      metadata: dayMetadata, provider: FixedMaskProvider())
    let r = renderCorrected(scene)
    #expect(meanChroma(r.original) > 3)
    #expect(meanChroma(r.pixels) <= 3)
}

// B3：夜景渲染後平均亮度提升很小（≤ 0.3 EV）。
@Test func endToEndNightIsNotBrightened() throws {
    let scene = try #require(syntheticScenes().first { $0.name == "night" })
    let r = renderCorrected(scene)
    let all = 0..<Synthetic.height, cols = 0..<Synthetic.width
    let before = meanLuma(r.original, rows: all, cols: cols)
    let after = meanLuma(r.pixels, rows: all, cols: cols)
    #expect(after <= before * powf(2, 0.3))
}

// B4：逆光主體變亮，背景（遠離主體的上緣）亮度變化 ≤ 5%。
@Test func endToEndBacklitSubjectLiftedBackgroundKept() throws {
    let scene = try #require(syntheticScenes().first { $0.name == "backlit" })
    let r = renderCorrected(scene)
    let rect = Synthetic.subjectRect
    let core = (rect.y0 + 10)..<(rect.y1 - 10), coreCols = (rect.x0 + 10)..<(rect.x1 - 10)
    let subjectRatio = meanLuma(r.pixels, rows: core, cols: coreCols) / meanLuma(r.original, rows: core, cols: coreCols)
    #expect(subjectRatio > 1.5)
    let top = 0..<20, cols = 0..<Synthetic.width
    let skyRatio = meanLuma(r.pixels, rows: top, cols: cols) / meanLuma(r.original, rows: top, cols: cols)
    #expect(abs(skyRatio - 1) <= 0.05)
}

// Capture 的查色表是 sRGB 編碼空間；Pipeline 的 baseLUT 階段必須以編碼值套用。
@Test func baseLUTIsAppliedInEncodedSpace() {
    func transform(_ c: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(0.1 + 0.8 * c.x, c.y * c.y * 0.5 + c.y * 0.5, min(1, 0.7 * c.z + 0.3 * c.x))
    }
    var lut = CubeLUT.identity(size: 33)
    for i in stride(from: 0, to: lut.data.count, by: 3) {
        let out = transform(SIMD3(lut.data[i], lut.data[i + 1], lut.data[i + 2]))
        lut.data[i] = out.x; lut.data[i + 1] = out.y; lut.data[i + 2] = out.z
    }
    var look = Look.neutral
    look.baseLUT = lut
    let input = gradientImage()
    let rendered = bitmap(Renderer().render(input, correction: .neutral, look: look,
                                            application: LookApplication(), delta: nil))
    let source = bitmap(input)
    var worst = 0
    for i in 0..<(source.width * source.height) {
        let c = SIMD3(Float(source.bytes[i * 4]), Float(source.bytes[i * 4 + 1]), Float(source.bytes[i * 4 + 2])) / 255
        let expected = transform(c) * 255
        for k in 0..<3 { worst = max(worst, abs(Int(rendered.bytes[i * 4 + k]) - Int(expected[k].rounded()))) }
    }
    #expect(worst <= 2)
}

// B5：遮罩比主體大幾個像素（Vision 的遮罩常常如此）時，主體外 2–10 像素的背景不能被提亮（光暈）。
@Test(arguments: [0, 3, 6])
func rescueLeavesNoHaloAroundSubject(maskGrowth: Int) {
    let n = 128
    let scene = backlitScene(n)
    let center = (Double(n) / 2, Double(n) * 3 / 5), radius = Double(n) * 0.22
    var mask = [UInt8](repeating: 0, count: n * n * 4)
    for y in 0..<n {
        for x in 0..<n {
            let d = hypot(Double(x) - center.0, Double(y) - center.1)
            let v: UInt8 = d < radius + Double(maskGrowth) ? 255 : 0
            let i = (y * n + x) * 4
            mask[i] = v; mask[i + 1] = v; mask[i + 2] = v; mask[i + 3] = 255
        }
    }
    let subject = CIImage(bitmapData: Data(mask), bytesPerRow: n * 4, size: CGSize(width: n, height: n),
                          format: .RGBA8, colorSpace: nil)
    var correction = Correction.neutral
    correction.foregroundRescue.value = 1
    let out = Renderer().render(scene.image, correction: correction, look: .neutral, application: LookApplication(),
                                delta: nil, masks: MaskSet(subject: subject))
    let before = floatPixels(scene.image), after = floatPixels(out)
    var worst: Float = 0
    for y in (n / 3 + 4)..<n {   // 天空以下
        for x in 0..<n {
            let d = hypot(Double(x) - center.0, Double(y) - center.1) - radius
            guard d >= 2, d <= 10 else { continue }
            let i = (y * n + x) * 4
            let b = PipelineColor.luminance(SIMD3(before[i], before[i + 1], before[i + 2]))
            let a = PipelineColor.luminance(SIMD3(after[i], after[i + 1], after[i + 2]))
            worst = max(worst, a / b)
        }
    }
    #expect(worst <= 1.05, "最大亮度比 \(worst)")
}

// B6：背景是和主體暗部亮度相近的暗樹叢（IMG_0779 的情形）。引導濾波沒有邊可以停，提亮不能漏到主體外。
// 512 像素 = LowRes 的完整解析度，引導濾波半徑 10。
@Test(arguments: [0, 2])
func rescueDoesNotLeakIntoSimilarlyDarkBackground(maskGrowth: Int) {
    let n = 512
    let center = (Double(n) / 2, Double(n) * 0.6), radius = Double(n) * 0.2
    var img = [UInt8](repeating: 255, count: n * n * 4)
    var mask = [UInt8](repeating: 0, count: n * n * 4)
    var seed: UInt32 = 12345
    func noise() -> Int { seed = seed &* 1664525 &+ 1013904223; return Int(seed >> 24) % 13 - 6 }
    for y in 0..<n {
        for x in 0..<n {
            let i = (y * n + x) * 4
            let d = hypot(Double(x) - center.0, Double(y) - center.1)
            let c: (Int, Int, Int) = d < radius ? (40, 32, 28) : (y < n / 5 ? (150, 190, 245) : (38, 42, 30))
            let j = noise()
            img[i] = UInt8(clamp(c.0 + j)); img[i + 1] = UInt8(clamp(c.1 + j)); img[i + 2] = UInt8(clamp(c.2 + j))
            let v: UInt8 = d < radius + Double(maskGrowth) ? 255 : 0
            mask[i] = v; mask[i + 1] = v; mask[i + 2] = v; mask[i + 3] = 255
        }
    }
    func make(_ b: [UInt8], _ cs: CGColorSpace?) -> CIImage {
        CIImage(bitmapData: Data(b), bytesPerRow: n * 4, size: CGSize(width: n, height: n), format: .RGBA8, colorSpace: cs)
    }
    let image = make(img, p3Space)
    var correction = Correction.neutral
    correction.foregroundRescue.value = 1
    let out = Renderer().render(image, correction: correction, look: .neutral, application: LookApplication(),
                                delta: nil, masks: MaskSet(subject: make(mask, nil)))
    let before = floatPixels(image), after = floatPixels(out)
    // 受影響的是 CIImage 座標（原點左下）→ 位元圖列 0 在上方，和 img 同向。
    var sum: Float = 0, count: Float = 0
    for y in (n / 5 + 4)..<n {
        for x in 0..<n {
            let d = hypot(Double(x) - center.0, Double(y) - center.1) - radius
            guard d >= Double(maskGrowth) + 6, d <= Double(maskGrowth) + 24 else { continue }
            let i = (y * n + x) * 4
            let b = PipelineColor.luminance(SIMD3(before[i], before[i + 1], before[i + 2]))
            let a = PipelineColor.luminance(SIMD3(after[i], after[i + 1], after[i + 2]))
            sum += a / b; count += 1
        }
    }
    #expect(sum / count <= 1.05, "主體外 6–24 像素的平均亮度比 \(sum / count)")
}

private func clamp(_ v: Int) -> Int { min(max(v, 0), 255) }
