import Foundation

/// 批次分組用的特徵。顏色統計在校正後的縮圖上算。
public struct PhotoFeatures: Sendable, Equatable {
    public var oklabMean: [Double]       // L, a, b
    public var oklabStd: [Double]        // L, a, b
    /// 光源的 ln(R/B)：正值＝暖光，負值＝冷光。
    public var estimatedTemperature: Double
    /// 校正後編碼亮度的中位數，0...1。
    public var medianLuma: Double
    public var nightScore: Double
    public var sunsetScore: Double
    /// 校正後 0.5% 分位的線性亮度。
    public var blackLevel: Double
    /// 校正後 Oklab 彩度第 95 百分位。
    public var saturationP95: Double
    /// 人臉區域的平均 Oklch 色相（弧度）；沒有人臉為 nil。
    public var skinHue: Double?
    public var skyFraction: Double
    public var hasFaces: Bool
    /// 拍攝時間，Unix 秒；沒有為 nil。
    public var time: TimeInterval?

    /// 距離用的向量，順序同 `AnalysisTuning.featureWeights`。
    public var vector: [Double] {
        oklabMean + oklabStd + [estimatedTemperature, medianLuma, nightScore, sunsetScore]
    }
}

public struct PhotoAnalysis: Sendable {
    public var correction: Correction
    public var masks: MaskSet
    public var features: PhotoFeatures
    /// 除錯與調門檻用的中間量（gap、spread 等）。不參與任何決策。
    public var diagnostics: [String: Double] = [:]
}

extension Correction {
    /// 白平衡的通道增益（線性光），與 Pipeline 實際套用的完全相同。
    public static func channelGains(temperature: Double, tint: Double) -> (r: Double, g: Double, b: Double) {
        let g = PipelineColor.whiteBalanceGains(temperature: Float(temperature), tint: Float(tint))
        return (Double(g.x), Double(g.y), Double(g.z))
    }

    /// 曝光 EV 的線性倍率。
    public var exposureGain: Double { pow(2, exposure.isEnabled ? exposure.value : 0) }

    /// blackPoint：線性光要減掉的量。whitePoint：白色位準從 1 往下降的量；
    /// 輸出 = (x − black) / (1 − white − black)。兩者都在曝光之後套用。
    public var linearRemap: (black: Double, white: Double) {
        (blackPoint.isEnabled ? blackPoint.value : 0, whitePoint.isEnabled ? whitePoint.value : 0)
    }

    public func needsReview(_ tuning: AnalysisTuning = .standard) -> Bool {
        confidence < tuning.reviewConfidence
    }
}

extension WhiteBalance {
    // Pipeline：R/B 增益比 = 2^(0.8·temperature)；G ／ √(R·B) = 2^(−0.25·tint)。
    // Analysis 內部用對數增益：temperature = ln(gR/gB)，tint = ln(√(gR·gB)/gG)。
    private static let temperaturePerLog = 1 / (0.8 * log(2.0))
    private static let tintPerLog = 1 / (0.25 * log(2.0))

    /// 由對數增益（Analysis 內部單位）轉成 Pipeline 單位（1 = 100 mired，正值偏暖；tint 正值偏洋紅）。
    init(logTemperature: Double, logTint: Double) {
        self.init(temperature: logTemperature * Self.temperaturePerLog, tint: logTint * Self.tintPerLog)
    }

    /// 修正量的大小，以對數增益計。
    var logMagnitude: Double {
        hypot(temperature / Self.temperaturePerLog, tint / Self.tintPerLog)
    }
}
