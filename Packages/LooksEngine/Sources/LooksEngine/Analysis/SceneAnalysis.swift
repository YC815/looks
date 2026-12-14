import Foundation

/// 場景判定與逆光分析用的純函式。全部在縮圖陣列上算，不碰 Core Image。
enum SceneAnalysis {
    struct Cast {
        var temperature: Double
        var tint: Double
        var fraction: Double
    }

    struct PixelRect {
        var x0: Int, x1: Int, y0: Int, y1: Int
        var area: Int { (x1 - x0) * (y1 - y0) }
    }

    // MARK: 白平衡

    /// 近中性像素估計出的「完整修正」。temperature = ln(gR/gB)，tint = ln(√(gR·gB)/gG)。
    static func estimateCast(_ t: Thumbnail, _ s: PixelStats, rect: PixelRect, tuning: AnalysisTuning) -> Cast? {
        guard rect.area > 0 else { return nil }
        let first = neutralPixels(t, s, rect, tuning) { s.chroma[$0] < tuning.neutralChroma }
        guard let c1 = meanAB(first, s) else { return nil }
        let second = neutralPixels(t, s, rect, tuning) {
            hypot(s.a[$0] - c1.a, s.b[$0] - c1.b) < tuning.neutralRefineRadius
        }
        guard !second.isEmpty else { return nil }
        var sum = (r: 0.0, g: 0.0, b: 0.0)
        for i in second {
            sum.r += Double(t.rgb[i * 3]); sum.g += Double(t.rgb[i * 3 + 1]); sum.b += Double(t.rgb[i * 3 + 2])
        }
        let n = Double(second.count)
        let r = max(sum.r / n, 1e-4), g = max(sum.g / n, 1e-4), b = max(sum.b / n, 1e-4)
        let y = Double(Color.luma(Float(r), Float(g), Float(b)))
        var lg = [log(y / r), log(y / g), log(y / b)]
        let mean = lg.reduce(0, +) / 3
        lg = lg.map { $0 - mean }
        return Cast(temperature: lg[0] - lg[2], tint: (lg[0] + lg[2]) / 2 - lg[1],
                    fraction: Double(second.count) / Double(rect.area))
    }

    private static func neutralPixels(_ t: Thumbnail, _ s: PixelStats, _ rect: PixelRect,
                                      _ tuning: AnalysisTuning, where keep: (Int) -> Bool) -> [Int] {
        var out = [Int]()
        for y in rect.y0..<rect.y1 {
            for x in rect.x0..<rect.x1 {
                let i = y * t.width + x
                if tuning.neutralLightnessRange.contains(s.L[i]) && keep(i) { out.append(i) }
            }
        }
        return out
    }

    private static func meanAB(_ idx: [Int], _ s: PixelStats) -> (a: Float, b: Float)? {
        guard !idx.isEmpty else { return nil }
        let n = Float(idx.count)
        return (idx.reduce(0) { $0 + s.a[$1] } / n, idx.reduce(0) { $0 + s.b[$1] } / n)
    }

    /// 3×3 區塊各自估色偏，回傳有效區塊間的最大差距；有效區塊不足回傳 nil。
    static func lightSpread(_ t: Thumbnail, _ s: PixelStats, tuning: AnalysisTuning) -> Double? {
        var casts = [Cast]()
        for gy in 0..<3 {
            for gx in 0..<3 {
                let rect = PixelRect(x0: gx * t.width / 3, x1: (gx + 1) * t.width / 3,
                                     y0: gy * t.height / 3, y1: (gy + 1) * t.height / 3)
                if let c = estimateCast(t, s, rect: rect, tuning: tuning), c.fraction >= 0.05 { casts.append(c) }
            }
        }
        guard casts.count >= tuning.mixedLightMinBlocks else { return nil }
        let temps = casts.map(\.temperature), tints = casts.map(\.tint)
        return max(temps.max()! - temps.min()!, tints.max()! - tints.min()!)
    }

    // MARK: 場景

    static func nightScore(_ meta: PhotoMetadata, _ s: PixelStats, tuning: AnalysisTuning) -> Double {
        let enc = s.luma.map { Float(Color.encode(Double($0))) }
        let median = percentile(enc, 0.5)
        let dark = min(1, max(0, (0.30 - median) / 0.15))
        let bright = Double(enc.filter { $0 > 0.6 }.count) / Double(max(1, enc.count))
        let image = dark * ((0.001...0.12).contains(bright) ? 1 : 0.4)
        guard let darkness = exifDarkness(meta, tuning) else { return image * 0.8 }
        return darkness * (0.6 + 0.4 * image)
    }

    /// EXIF 的暗度 0...1。BrightnessValue 低於門檻 3 檔以內線性上升；沒有就看 ISO 與曝光時間；都沒有為 nil。
    private static func exifDarkness(_ meta: PhotoMetadata, _ tuning: AnalysisTuning) -> Double? {
        if let bv = meta.brightnessValue { return min(1, max(0, (tuning.nightBrightnessValue - bv) / 3)) }
        if let iso = meta.iso, let exposure = meta.exposureTime {
            return iso >= tuning.nightISO && exposure >= tuning.nightExposureTime ? 1 : 0
        }
        return nil
    }

    static func warmFraction(_ s: PixelStats) -> Double {
        let warm = s.a.indices.filter { s.a[$0] > 0.012 && s.b[$0] > 0.03 && s.L[$0] > 0.35 }.count
        return Double(warm) / Double(max(1, s.a.count))
    }

    static func sunsetScore(_ meta: PhotoMetadata, _ s: PixelStats, tuning: AnalysisTuning) -> Double {
        let fraction = warmFraction(s)
        let evidence = min(1, fraction / tuning.sunsetWarmFraction)
        guard let date = meta.captureDate else { return evidence * 0.6 }
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        let hour = Double(c.hour ?? 12) + Double(c.minute ?? 0) / 60
        let inWindow = tuning.sunsetHours.contains { $0.contains(hour) }
        return inWindow ? 0.4 + 0.6 * evidence : 0.3 * evidence
    }

    // MARK: 區域與逆光

    /// 主體區域：遮罩面積在可用範圍內用遮罩，否則用人臉矩形聯集，都沒有就 nil。
    static func subjectRegion(_ raw: RawMasks, _ t: Thumbnail, tuning: AnalysisTuning) -> [Bool]? {
        let n = Double(t.count)
        if let m = raw.subject {
            let region = m.map { $0 > 0.5 }
            if tuning.subjectAreaRange.contains(Double(region.filter { $0 }.count) / n) { return region }
        }
        guard !raw.faces.isEmpty else { return nil }
        var region = [Bool](repeating: false, count: t.count)
        for f in raw.faces {
            let x0 = max(0, Int(f.minX * Double(t.width))), x1 = min(t.width, Int(f.maxX * Double(t.width)))
            let y0 = max(0, Int((1 - f.maxY) * Double(t.height))), y1 = min(t.height, Int((1 - f.minY) * Double(t.height)))
            guard x1 > x0, y1 > y0 else { continue }
            for y in y0..<y1 { for x in x0..<x1 { region[y * t.width + x] = true } }
        }
        return tuning.subjectAreaRange.contains(Double(region.filter { $0 }.count) / n) ? region : nil
    }

    static func median(_ y: [Float], in region: [Bool], keep: Bool) -> Double? {
        let v = y.indices.filter { region[$0] == keep }.map { y[$0] }
        return v.isEmpty ? nil : percentile(v, 0.5)
    }

    /// 中央加權中位數（高斯權重，σ＝短邊的 1/3）。
    static func centerWeightedMedian(_ y: [Float], _ t: Thumbnail) -> Double {
        let sigma = Double(min(t.width, t.height)) / 3
        var pairs = [(Float, Double)]()
        pairs.reserveCapacity(y.count)
        for py in 0..<t.height {
            for px in 0..<t.width {
                let dx = Double(px) - Double(t.width) / 2, dy = Double(py) - Double(t.height) / 2
                pairs.append((y[py * t.width + px], exp(-(dx * dx + dy * dy) / (2 * sigma * sigma))))
            }
        }
        pairs.sort { $0.0 < $1.0 }
        let half = pairs.reduce(0) { $0 + $1.1 } / 2
        var acc = 0.0
        for (v, w) in pairs {
            acc += w
            if acc >= half { return Double(v) }
        }
        return Double(pairs.last?.0 ?? 0)
    }

    static func ev(_ y: Double) -> Double { log2(max(y, 1e-4)) }

    /// 對數亮度的 Otsu 二分。回傳兩類的占比與平均 EV 差。
    static func bimodality(_ y: [Float]) -> (lowMass: Double, highMass: Double, separation: Double) {
        let bins = 56
        var hist = [Double](repeating: 0, count: bins)
        for v in y {
            let e = min(0.999, max(-13.999, ev(Double(v))))
            hist[min(bins - 1, Int((e + 14) * 4))] += 1
        }
        let total = hist.reduce(0, +)
        let sumAll = hist.enumerated().reduce(0) { $0 + Double($1.offset) * $1.element }
        var best = (score: -1.0, k: 0)
        var w0 = 0.0, sum0 = 0.0
        for k in 0..<bins - 1 {
            w0 += hist[k]; sum0 += Double(k) * hist[k]
            let w1 = total - w0
            guard w0 > 0, w1 > 0 else { continue }
            let m0 = sum0 / w0, m1 = (sumAll - sum0) / w1
            let score = w0 * w1 * (m0 - m1) * (m0 - m1)
            if score > best.score { best = (score, k) }
        }
        var low = 0.0, lowSum = 0.0, highSum = 0.0
        for k in 0..<bins {
            if k <= best.k { low += hist[k]; lowSum += Double(k) * hist[k] } else { highSum += Double(k) * hist[k] }
        }
        let high = total - low
        guard low > 0, high > 0 else { return (1, 0, 0) }
        return (low / total, high / total, (highSum / high - lowSum / low) / 4)
    }

    static func evStd(_ y: [Float], in region: [Bool]) -> Double {
        let v = y.indices.filter { region[$0] }.map { ev(Double(y[$0])) }
        guard v.count > 1 else { return 0 }
        let m = v.reduce(0, +) / Double(v.count)
        return (v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(v.count)).squareRoot()
    }

    /// 清晰度：縮圖編碼亮度分成 8×8 格，每格取相鄰像素差的第 95 百分位，回傳由大到小排第 `rank` 格的值。
    /// 只要畫面上有幾塊地方是銳利的（主體、天際線）分數就高；動態模糊或失焦時每一格都沒有銳利邊緣。
    /// 不用整張圖的百分位：藍天、淺景深背景占大半的照片整體梯度本來就小。
    static func sharpness(_ t: Thumbnail, _ s: PixelStats, rank: Int) -> Double {
        let w = t.width, h = t.height
        let n = 8
        guard w >= n * 4, h >= n * 4 else { return 1 }
        let enc = s.luma.map { Float(Color.encode(Double($0))) }
        var scores: [Double] = []
        for ty in 0..<n {
            for tx in 0..<n {
                var grads: [Float] = []
                for y in (ty * h / n)..<min(h - 1, (ty + 1) * h / n) {
                    for x in (tx * w / n)..<min(w - 1, (tx + 1) * w / n) {
                        let i = y * w + x
                        grads.append(max(abs(enc[i + 1] - enc[i]), abs(enc[i + w] - enc[i])))
                    }
                }
                scores.append(percentile(grads, 0.95))
            }
        }
        scores.sort(by: >)
        return scores[min(max(rank, 1), scores.count) - 1]
    }
}
