import CoreImage
import Foundation

/// 單張參考圖 → 面板數值。不精確，只是靠近；亮度轉得少、色彩轉得多，避免把參考圖的曝光搬過來。
public enum SimilarLook {
    /// 所有可調常數集中在這裡。「中性基準」是程式內定義的常數，不讀外部檔案：
    /// 它代表「沒調過的手機照片」在 Oklab 的統計。目前的數值是 2026-12-13 在
    /// `samples/photos`（使用者 20 張未調色 HEIC，縮到長邊 256）上取各統計量的中位數；
    /// 假設這 20 張代表使用者的日常照片，換了拍攝習慣要重新校準。
    public struct Tuning: Sendable {
        /// 亮度（曲線、黑點）轉移比例。
        public var lumaTransfer = 0.5
        /// 色彩（色環、混色器、飽和度）轉移比例。
        public var colorTransfer = 0.6
        /// 色環 amount 與整體飽和度的上限。參考圖的主色（紅背景、藍調街景）會讓統計滿格，
        /// 搬到一般照片上就過頭（膚色變橘），所以不讓單一旋鈕走到底。
        public var maxGradingAmount = 0.5
        public var maxSaturation = 0.5
        public var maxSide = 256

        // 中性基準
        /// 亮度分位點與基準照片在這些分位的 Oklab L。
        public var curveQuantiles: [Double] = [0.10, 0.30, 0.50, 0.70, 0.90]
        public var baselineL: [Float] = [0.24, 0.43, 0.60, 0.70, 0.82]
        /// 基準的最暗 1% 亮度。
        public var baselineBlack: Float = 0.04
        /// 暗部最低值差多少算滿格（blacks = ±1）。
        public var blackFullScale: Float = 0.25
        /// 低彩度像素（權重 1/(1+(C/0.08)²)）的平均 a、b。
        public var baselineAB = SIMD2<Float>(0.0, 0.006)
        /// 色環 amount = 1 對應的 a、b 偏移長度。
        public var gradingFullScale: Float = 0.05
        /// 暗／中／亮的 L 分界。
        public var toneSplits: [Float] = [0.40, 0.70]
        /// 整體平均彩度（Oklab C）。
        public var baselineChroma: Float = 0.04
        /// 八個色帶（紅、橙、黃、綠、青、藍、紫、洋紅）的 Oklch 色相中心（度）與基準平均彩度。
        public var bandCenters: [Float] = [29, 65, 110, 142, 195, 264, 305, 350]
        public var bandChroma: [Float] = [0.074, 0.053, 0.057, 0.053, 0.050, 0.050, 0.040, 0.061]
        /// 基準照片各色帶內像素相對色帶中心的平均色相偏移（度）；參考圖超出這個值才算色相偏移。
        public var bandHueOffset: [Float] = [7.8, 5.8, -10.0, -13.8, 50.3, -9.3, -13.1, 11.4]
        /// 色相偏移多少度算滿格（hue = ±1）。
        public var hueFullScaleDegrees: Float = 30
        /// 參與統計的最低彩度與色帶最低占比。
        public var minBandChroma: Float = 0.03
        public var minBandShare: Float = 0.004
        public init() {}
    }

    public static func fit(reference: CIImage, name: String = "", tuning t: Tuning = Tuning()) throws -> Look {
        let (w, h) = PixelGrid.fitSize(reference.extent, maxSide: t.maxSide)
        let grid = try PixelGrid.render(reference, width: w, height: h)
        let lab = (0..<(w * h)).map { ColorMath.oklab(grid.pixel($0)) }

        var look = Look(name: name.isEmpty ? "相近" : "\(name) 相近")
        let sortedL = lab.map(\.x).sorted()
        look.curves.luma = lumaCurve(sortedL, t)
        look.basic.blacks = clamp(Double((ColorMath.percentile(sortedL, 0.01) - t.baselineBlack) / t.blackFullScale)
                                  * t.lumaTransfer, -1, 1)
        look.grading = grading(lab, t)

        let globalChroma = lab.reduce(Float(0)) { $0 + chroma($1) } / Float(lab.count)
        let globalRatio = globalChroma / t.baselineChroma
        look.basic.saturation = clamp(Double(globalRatio - 1) * t.colorTransfer, -t.maxSaturation, t.maxSaturation)
        look.mixer = mixer(lab, globalRatio: globalRatio, t)
        return look
    }

    // MARK: - 各部分

    static func lumaCurve(_ sortedL: [Float], _ t: Tuning) -> [CurvePoint] {
        var points: [CurvePoint] = []
        for (q, base) in zip(t.curveQuantiles, t.baselineL) {
            let ref = ColorMath.percentile(sortedL, q)
            var y = Double(base) + t.lumaTransfer * Double(ref - base)
            if let prev = points.last { y = max(y, prev.y + 0.01) }
            points.append(CurvePoint(x: Double(base), y: clamp(y, 0, 1)))
        }
        return points
    }

    static func grading(_ lab: [SIMD3<Float>], _ t: Tuning) -> ColorGrading {
        // 低彩度像素最能反映色偏，高彩度的內容色（草地、天空）權重小。
        var sum = [SIMD2<Float>](repeating: .zero, count: 3)
        var weight = [Float](repeating: 0, count: 3)
        for p in lab {
            let c = chroma(p)
            let w = 1 / (1 + (c / 0.08) * (c / 0.08))
            let bin = p.x < t.toneSplits[0] ? 0 : (p.x < t.toneSplits[1] ? 1 : 2)
            sum[bin] += w * SIMD2(p.y, p.z)
            weight[bin] += w
        }
        var g = ColorGrading()
        let wheels = (0..<3).map { i -> GradingWheel in
            var wheel = GradingWheel()
            guard weight[i] > 1 else { return wheel }
            let d = (sum[i] / weight[i] - t.baselineAB) * Float(t.colorTransfer)
            let length = (d * d).sum().squareRoot()
            var hue = Double(atan2f(d.y, d.x)) * 180 / .pi
            if hue < 0 { hue += 360 }
            wheel.hue = hue
            wheel.amount = clamp(Double(length / t.gradingFullScale), 0, t.maxGradingAmount)
            return wheel
        }
        g.shadows = wheels[0]
        g.midtones = wheels[1]
        g.highlights = wheels[2]
        return g
    }

    static func mixer(_ lab: [SIMD3<Float>], globalRatio: Float, _ t: Tuning) -> ColorMixer {
        let bands = t.bandCenters.count
        var weight = [Float](repeating: 0, count: bands)
        var chromaSum = [Float](repeating: 0, count: bands)
        var offsetSum = [Float](repeating: 0, count: bands)
        for p in lab {
            let c = chroma(p)
            guard c >= t.minBandChroma else { continue }
            var hue = atan2f(p.z, p.y) * 180 / .pi
            if hue < 0 { hue += 360 }
            let (i, f) = bandPosition(hue, t.bandCenters)
            let j = (i + 1) % bands
            weight[i] += 1 - f; chromaSum[i] += (1 - f) * c
            weight[j] += f; chromaSum[j] += f * c
            offsetSum[i] += (1 - f) * wrap(hue - t.bandCenters[i])
            offsetSum[j] += f * wrap(hue - t.bandCenters[j])
        }
        let minWeight = t.minBandShare * Float(lab.count)
        var adjustments = [BandAdjustment](repeating: BandAdjustment(), count: bands)
        for i in 0..<bands where weight[i] >= minWeight {
            let ratio = chromaSum[i] / weight[i] / t.bandChroma[i]
            adjustments[i].saturation = clamp(Double(ratio / globalRatio - 1) * t.colorTransfer, -1, 1)
            let shift = offsetSum[i] / weight[i] - t.bandHueOffset[i]
            adjustments[i].hue = clamp(Double(shift / t.hueFullScaleDegrees) * t.colorTransfer, -1, 1)
        }
        var m = ColorMixer()
        m.red = adjustments[0]; m.orange = adjustments[1]; m.yellow = adjustments[2]; m.green = adjustments[3]
        m.aqua = adjustments[4]; m.blue = adjustments[5]; m.purple = adjustments[6]; m.magenta = adjustments[7]
        return m
    }

    /// hue 落在 centers[i] 與下一個中心之間，回傳 i 與 0...1 的內插位置。
    static func bandPosition(_ hue: Float, _ centers: [Float]) -> (Int, Float) {
        let n = centers.count
        var i = n - 1
        for k in 0..<n where hue >= centers[k] { i = k }
        let start = centers[i]
        let end = centers[(i + 1) % n]
        let span = (end - start + 360).truncatingRemainder(dividingBy: 360)
        let pos = (hue - start + 360).truncatingRemainder(dividingBy: 360)
        return (i, span > 0 ? min(pos / span, 1) : 0)
    }

    static func wrap(_ degrees: Float) -> Float {
        var d = degrees.truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }

    static func chroma(_ lab: SIMD3<Float>) -> Float { (lab.y * lab.y + lab.z * lab.z).squareRoot() }

    static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(max(v, lo), hi) }

    // MARK: - 合法性檢查

    /// 回傳超出範圍的欄位名稱；空陣列表示合法。
    public static func violations(_ look: Look) -> [String] {
        var bad: [String] = []
        func check(_ name: String, _ v: Double, _ range: ClosedRange<Double>) {
            if !v.isFinite || !range.contains(v) { bad.append("\(name)=\(v)") }
        }
        let b = look.basic
        for (n, v) in [("exposure", b.exposure), ("contrast", b.contrast), ("highlights", b.highlights),
                       ("shadows", b.shadows), ("whites", b.whites), ("blacks", b.blacks),
                       ("temperature", b.temperature), ("tint", b.tint), ("vibrance", b.vibrance),
                       ("saturation", b.saturation)] { check("basic.\(n)", v, -1...1) }
        let m = look.mixer
        let bands = [m.red, m.orange, m.yellow, m.green, m.aqua, m.blue, m.purple, m.magenta]
        for (i, band) in bands.enumerated() {
            check("mixer[\(i)].hue", band.hue, -1...1)
            check("mixer[\(i)].saturation", band.saturation, -1...1)
            check("mixer[\(i)].luminance", band.luminance, -1...1)
        }
        for (n, w) in [("shadows", look.grading.shadows), ("midtones", look.grading.midtones),
                       ("highlights", look.grading.highlights)] {
            check("grading.\(n).hue", w.hue, 0...360)
            check("grading.\(n).amount", w.amount, 0...1)
            check("grading.\(n).luminance", w.luminance, -1...1)
        }
        check("grading.balance", look.grading.balance, -1...1)
        let curve = look.curves.luma
        for (i, p) in curve.enumerated() {
            check("curve[\(i)].x", p.x, 0...1)
            check("curve[\(i)].y", p.y, 0...1)
            if i > 0, p.x <= curve[i - 1].x { bad.append("curve[\(i)].x 未遞增") }
            if i > 0, p.y < curve[i - 1].y { bad.append("curve[\(i)].y 非單調") }
        }
        return bad
    }
}
