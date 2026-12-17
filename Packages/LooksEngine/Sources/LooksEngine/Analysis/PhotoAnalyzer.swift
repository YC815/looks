import CoreImage
import Foundation

public struct PhotoAnalyzer: Sendable {
    public var tuning: AnalysisTuning
    let maskProvider: any MaskProviding

    public init(tuning: AnalysisTuning = .standard) {
        self.init(tuning: tuning, maskProvider: VisionMaskProvider())
    }

    init(tuning: AnalysisTuning, maskProvider: any MaskProviding) {
        self.tuning = tuning
        self.maskProvider = maskProvider
    }

    /// 輸入已轉正的影像。分析在長邊 512 的縮圖上做；Vision 失敗時對應遮罩為 nil。
    /// `skyMatte`：照片內嵌的語意天空遮罩（見 `EmbeddedSkyMatte`），有就優先使用，沒有改用顏色＋位置近似。
    public func analyze(_ image: CIImage, metadata: PhotoMetadata = PhotoMetadata(),
                        skyMatte: CIImage? = nil) -> PhotoAnalysis {
        guard let thumb = Thumbnail(image, longEdge: tuning.analysisLongEdge) else {
            return PhotoAnalysis(correction: .neutral, masks: .none, features: .empty)
        }
        let stats = PixelStats(thumb)
        var raw = maskProvider.masks(for: thumb, stats: stats)
        raw.sky = skyMatte.flatMap { EmbeddedSkyMatte.values($0, width: thumb.width, height: thumb.height) }
            ?? raw.sky ?? SkyApproximation.mask(thumb, stats)

        let night = SceneAnalysis.nightScore(metadata, stats, tuning: tuning)
        let sunset = SceneAnalysis.sunsetScore(metadata, stats, tuning: tuning)
        var correction = Correction()
        var flags = Set<CorrectionFlag>()

        let balance = whiteBalance(thumb, stats, night: night, sunset: sunset)
        correction.whiteBalance.value = WhiteBalance(logTemperature: balance.temperature, logTint: balance.tint)
        let gains = Correction.channelGains(temperature: correction.whiteBalance.value.temperature,
                                            tint: correction.whiteBalance.value.tint)
        let balanced = balancedLuma(thumb, gains)

        let region = SceneAnalysis.subjectRegion(raw, thumb, tuning: tuning)
        let backlight = assessBacklight(balanced, region: region, night: night)
        correction.foregroundRescue.value = backlight.rescue
        if backlight.rescue > 0 { flags.insert(.backlit) }
        if backlight.silhouette { flags.insert(.silhouette) }

        // 逆光時背景（天空）交給相機的曝光，全域曝光與白點都不動，只救前景。
        // 沒有主體遮罩（模擬器、Vision 失敗）時無從分辨前景與天空；畫面明暗兩極，就當成可能的逆光：
        // 中央加權會把亮天空誤當主體往下拉，所以只許提亮、不准壓暗（白點只會提亮，照常處理）。
        let rescued = backlight.rescue > 0
        let ambiguousBacklight = region == nil && Self.isBimodal(balanced, tuning: tuning)
        var ev = rescued ? 0 : exposure(balanced, thumb, region: region, measureSubject: !backlight.silhouette, night: night)
        if ambiguousBacklight { ev = max(ev, 0) }
        correction.exposure.value = ev
        var remap = blackWhite(balanced, ev: ev, night: night)
        if rescued { remap.white = 0 }
        correction.blackPoint.value = remap.black
        correction.whitePoint.value = remap.white
        if !rescued && !backlight.silhouette && night < tuning.nightScoreThreshold {
            correction.tone.value = tone(balanced, ev: ev, remap: remap)
        }

        if night >= tuning.nightScoreThreshold { flags.insert(.night) }
        addAssessmentFlags(&flags, thumb, stats, correction: correction, metadata: metadata)
        if isBlurry(thumb, stats, metadata: metadata) { flags.insert(.blurry) }
        correction.flags = Self.flagOrder.filter(flags.contains)
        correction.confidence = max(0, 1 - correction.flags.reduce(0) { $0 + (tuning.flagPenalty[$1] ?? 0) })

        let features = makeFeatures(thumb, gains: gains, correction: correction, raw: raw, metadata: metadata,
                                    illuminant: balance.illuminant, night: night, sunset: sunset)
        var diagnostics = backlight.info
        diagnostics["sharpness"] = SceneAnalysis.sharpness(thumb, stats, rank: tuning.blurTileRank)
        diagnostics["lightSpread"] = SceneAnalysis.lightSpread(thumb, stats, tuning: tuning) ?? -1
        diagnostics["warmFraction"] = sunsetEvidence(stats)
        diagnostics["nightScore"] = night
        diagnostics["sunsetScore"] = sunset
        return PhotoAnalysis(correction: correction, masks: makeMasks(raw, thumb, extent: image.extent),
                             features: features, diagnostics: diagnostics)
    }

    static let flagOrder: [CorrectionFlag] = [
        .blurry, .backlit, .silhouette, .night, .mixedLight, .largeAdjustment, .clipped, .noMetadata,
    ]

    func sunsetEvidence(_ s: PixelStats) -> Double { SceneAnalysis.warmFraction(s) }

    // MARK: 白平衡

    struct Balance { var temperature = 0.0, tint = 0.0, illuminant = 0.0 }

    func whiteBalance(_ t: Thumbnail, _ s: PixelStats, night: Double, sunset: Double) -> Balance {
        let full = SceneAnalysis.PixelRect(x0: 0, x1: t.width, y0: 0, y1: t.height)
        guard let cast = SceneAnalysis.estimateCast(t, s, rect: full, tuning: tuning),
              cast.fraction >= tuning.minNeutralFraction else { return Balance() }
        let normal = lerp(tuning.warmthCorrectionNormal, tuning.warmthCorrectionSunset, sunset)
        // 暖色像素占大宗（青苔牆、枯草）時，「近中性」的像素多半是內容色而不是色偏，藍黃軸少修。
        let (lo, hi) = (tuning.contentWarmFraction.lowerBound, tuning.contentWarmFraction.upperBound)
        let content = lerp(1, tuning.contentWarmthKeep, (SceneAnalysis.warmFraction(s) - lo) / (hi - lo))
        let warmth = lerp(normal, tuning.warmthCorrectionNight, night) * content
        return Balance(temperature: clamp(cast.temperature * warmth, 0.35),
                       tint: clamp(cast.tint * tuning.tintCorrection, 0.25),
                       illuminant: -cast.temperature)
    }

    func balancedLuma(_ t: Thumbnail, _ g: (r: Double, g: Double, b: Double)) -> [Float] {
        let gr = Float(g.r), gg = Float(g.g), gb = Float(g.b)
        return (0..<t.count).map { Color.luma(t.rgb[$0 * 3] * gr, t.rgb[$0 * 3 + 1] * gg, t.rgb[$0 * 3 + 2] * gb) }
    }

    // MARK: 逆光

    struct Backlight { var rescue = 0.0, silhouette = false, info: [String: Double] = [:] }

    static func isBimodal(_ y: [Float], tuning: AnalysisTuning) -> Bool {
        isBimodal(SceneAnalysis.bimodality(y), tuning: tuning)
    }

    static func isBimodal(_ bi: (lowMass: Double, highMass: Double, separation: Double), tuning: AnalysisTuning) -> Bool {
        min(bi.lowMass, bi.highMass) >= tuning.bimodalMinMass && bi.separation >= tuning.bimodalSeparationEV
    }

    func assessBacklight(_ y: [Float], region: [Bool]?, night: Double) -> Backlight {
        guard let region,
              let subject = SceneAnalysis.median(y, in: region, keep: true),
              let background = SceneAnalysis.median(y, in: region, keep: false) else { return Backlight() }
        let gap = SceneAnalysis.ev(background) - SceneAnalysis.ev(subject)
        let detail = SceneAnalysis.evStd(y, in: region)
        let bi = SceneAnalysis.bimodality(y)
        let info = ["subjectMedian": subject, "backgroundMedian": background, "gapEV": gap,
                    "subjectEVStd": detail, "lowMass": bi.lowMass, "highMass": bi.highMass,
                    "separationEV": bi.separation]
        let silhouette = subject < tuning.silhouetteMedian && gap >= tuning.silhouetteGapEV
            && detail < tuning.silhouetteDetailEVStd
        if silhouette { return Backlight(rescue: 0, silhouette: true, info: info) }
        let bimodal = Self.isBimodal(bi, tuning: tuning)
        guard bimodal, gap >= tuning.backlitGapEV, night < tuning.nightScoreThreshold else { return Backlight(info: info) }
        return Backlight(rescue: clamp(0.4 + 0.3 * (gap - tuning.backlitGapEV), 1, lower: 0.4), info: info)
    }

    // MARK: 曝光、黑白點

    /// 以主體（沒有就中央加權）中位亮度為準；剪影改量背景，不把刻意的暗拉亮。
    func exposure(_ y: [Float], _ t: Thumbnail, region: [Bool]?, measureSubject: Bool, night: Double) -> Double {
        var measured: Double
        if let region, let m = SceneAnalysis.median(y, in: region, keep: measureSubject) {
            measured = m
        } else {
            measured = SceneAnalysis.centerWeightedMedian(y, t)
        }
        measured = max(measured, 1e-4)
        let lo = lerp(tuning.exposureTarget.lowerBound, tuning.nightExposureTarget.lowerBound, night)
        let hi = lerp(tuning.exposureTarget.upperBound, tuning.nightExposureTarget.upperBound, night)
        var ev = measured < lo ? log2(lo / measured) : (measured > hi ? log2(hi / measured) : 0)
        let up = night >= tuning.nightScoreThreshold ? 0 : lerp(tuning.maxExposureUp, 0, night)
        let ceiling = max(0, log2(tuning.highlightCeiling / max(percentile(y, 0.99), 1e-4)))
        ev = min(ev, min(up, ceiling))
        let down = night >= tuning.nightScoreThreshold ? tuning.nightMaxExposureDown : tuning.maxExposureDown
        return max(ev, -down)
    }

    func blackWhite(_ y: [Float], ev: Double, night: Double) -> (black: Double, white: Double) {
        let gain = Float(pow(2, ev))
        let scaled = y.map { $0 * gain }
        let p0 = percentile(scaled, tuning.blackPercentile)
        let p1 = percentile(scaled, tuning.whitePercentile)
        let black = min(tuning.maxBlackPoint, p0 * tuning.blackWhiteMaxMove)
        guard p1 < 0.98 else { return (black, 0) }
        let target = min(p1 + tuning.blackWhiteMaxMove * (1 - p1), p1 * tuning.maxWhiteGain, 1)
        let whiteLevel = black + (p1 - black) / max(target, 1e-3)
        return (black, max(0, 1 - whiteLevel) * (1 - night))
    }

    // MARK: 光線

    /// 校正後的亮度範圍超出時，給亮部、陰影一個起始值；範圍內不動。
    func tone(_ y: [Float], ev: Double, remap: (black: Double, white: Double)) -> ToneAdjust {
        let gain = Float(pow(2, ev)), black = Float(remap.black)
        let span = Float(max(1 - remap.white - remap.black, 0.05))
        let L = y.map { cbrtf(max(0, ($0 * gain - black) / span)) }
        let low = percentile(L, 0.02), high = percentile(L, 0.98)
        var out = ToneAdjust()
        if low < tuning.toneShadowFloor {
            out.shadows = min((tuning.toneShadowFloor - low) / tuning.toneShadowFloor, 1) * tuning.toneShadowMax
        }
        if high > tuning.toneHighlightCeiling {
            out.highlights = -min((high - tuning.toneHighlightCeiling) / 0.03, 1) * tuning.toneHighlightMax
        }
        out.shadows = (out.shadows * 100).rounded() / 100
        out.highlights = (out.highlights * 100).rounded() / 100
        return out
    }

    // MARK: 標記

    func addAssessmentFlags(_ flags: inout Set<CorrectionFlag>, _ t: Thumbnail, _ s: PixelStats,
                            correction: Correction, metadata: PhotoMetadata) {
        if let spread = SceneAnalysis.lightSpread(t, s, tuning: tuning), spread > tuning.mixedLightSpread {
            flags.insert(.mixedLight)
        }
        if abs(correction.exposure.value) > tuning.largeExposureEV
            || correction.whiteBalance.value.logMagnitude > tuning.largeWhiteBalance {
            flags.insert(.largeAdjustment)
        }
        let clipped = (0..<t.count).filter { max(t.rgb[$0 * 3], t.rgb[$0 * 3 + 1], t.rgb[$0 * 3 + 2]) >= 0.97 }.count
        if Double(clipped) / Double(t.count) > tuning.clippedFraction { flags.insert(.clipped) }
        if metadata.isEmpty { flags.insert(.noMetadata) }
    }

    /// 嚴重模糊：快門慢到手持會糊（EXIF 曝光時間 ≥ `blurSlowShutter`），而且畫面找不到銳利的地方。
    /// 沒有 EXIF 或快門夠快一律不標；三腳架長曝光的畫面仍有銳利邊緣，也不會標。
    func isBlurry(_ t: Thumbnail, _ s: PixelStats, metadata: PhotoMetadata) -> Bool {
        guard let time = metadata.exposureTime, time >= tuning.blurSlowShutter else { return false }
        return SceneAnalysis.sharpness(t, s, rank: tuning.blurTileRank) < tuning.blurMaxSharpness
    }

    // MARK: 特徵與遮罩

    func makeFeatures(_ t: Thumbnail, gains: (r: Double, g: Double, b: Double), correction: Correction,
                      raw: RawMasks, metadata: PhotoMetadata, illuminant: Double,
                      night: Double, sunset: Double) -> PhotoFeatures {
        let k = correction.exposureGain
        let remap = correction.linearRemap
        let scale = Float(k / max(1 - remap.white - remap.black, 0.05))
        let g = (Float(gains.r) * scale, Float(gains.g) * scale, Float(gains.b) * scale)
        let black = Float(remap.black) * Float(1 / max(1 - remap.white - remap.black, 0.05))
        var corrected = t
        for i in 0..<t.count {
            corrected.rgb[i * 3] = max(0, t.rgb[i * 3] * g.0 - black)
            corrected.rgb[i * 3 + 1] = max(0, t.rgb[i * 3 + 1] * g.1 - black)
            corrected.rgb[i * 3 + 2] = max(0, t.rgb[i * 3 + 2] * g.2 - black)
        }
        let s = PixelStats(corrected)
        let n = Double(t.count)
        let means = [s.L, s.a, s.b].map { Double($0.reduce(0, +)) / n }
        let stds = zip([s.L, s.a, s.b], means).map { ch, m in
            (ch.reduce(0.0) { $0 + (Double($1) - m) * (Double($1) - m) } / n).squareRoot()
        }
        let enc = s.luma.map { Float(Color.encode(Double($0))) }
        let skyMean = raw.sky.map { Double($0.reduce(0, +)) / n } ?? 0
        return PhotoFeatures(
            oklabMean: means, oklabStd: stds, estimatedTemperature: illuminant,
            medianLuma: percentile(enc, 0.5), nightScore: night, sunsetScore: sunset,
            blackLevel: percentile(s.luma, tuning.blackPercentile),
            saturationP95: percentile(s.chroma, 0.95),
            skinHue: skinHue(raw.faces, s, t), skyFraction: skyMean, hasFaces: !raw.faces.isEmpty,
            time: metadata.captureDate?.timeIntervalSince1970)
    }

    func skinHue(_ faces: [CGRect], _ s: PixelStats, _ t: Thumbnail) -> Double? {
        var sumA = 0.0, sumB = 0.0, count = 0
        for f in faces {
            let x0 = max(0, Int(f.minX * Double(t.width))), x1 = min(t.width, Int(f.maxX * Double(t.width)))
            let y0 = max(0, Int((1 - f.maxY) * Double(t.height))), y1 = min(t.height, Int((1 - f.minY) * Double(t.height)))
            guard x1 > x0, y1 > y0 else { continue }
            for y in y0..<y1 {
                for x in x0..<x1 { sumA += Double(s.a[y * t.width + x]); sumB += Double(s.b[y * t.width + x]); count += 1 }
            }
        }
        return count > 0 ? atan2(sumB, sumA) : nil
    }

    func makeMasks(_ raw: RawMasks, _ t: Thumbnail, extent: CGRect) -> MaskSet {
        func image(_ v: [Float]?) -> CIImage? {
            v.map { MaskImage.ciImage($0, width: t.width, height: t.height, extent: extent) }
        }
        let skyUsable = (raw.sky.map { Double($0.reduce(0, +)) / Double(t.count) } ?? 0) > 0.01
        return MaskSet(subject: image(raw.subject), sky: skyUsable ? image(raw.sky) : nil, faces: raw.faces)
    }

    private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * min(1, max(0, t)) }
    private func clamp(_ v: Double, _ limit: Double) -> Double { min(limit, max(-limit, v)) }
    private func clamp(_ v: Double, _ upper: Double, lower: Double) -> Double { min(upper, max(lower, v)) }
}

extension PhotoFeatures {
    static let empty = PhotoFeatures(
        oklabMean: [0, 0, 0], oklabStd: [0, 0, 0], estimatedTemperature: 0, medianLuma: 0, nightScore: 0,
        sunsetScore: 0, blackLevel: 0, saturationP95: 0, skinHue: nil, skyFraction: 0, hasFaces: false, time: nil)
}
