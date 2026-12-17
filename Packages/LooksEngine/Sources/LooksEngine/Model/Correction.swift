import Foundation

public enum CorrectionFlag: String, Codable, Sendable, Equatable {
    case backlit, silhouette, night, mixedLight, largeAdjustment, clipped, noMetadata, blurry
}

public struct CorrectionStep<Value: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
    public var value: Value
    public var isEnabled: Bool
    public init(_ value: Value, isEnabled: Bool = true) {
        self.value = value
        self.isEnabled = isEnabled
    }
}

public struct WhiteBalance: Codable, Sendable, Equatable {
    public var temperature = 0.0
    public var tint = 0.0
    public init(temperature: Double = 0, tint: Double = 0) {
        self.temperature = temperature
        self.tint = tint
    }
}

/// 這張照片的光線：亮部、陰影自動給起始值；對比、白、黑由使用者調。單位與舊版 Look 的同名滑桿相同（−1…1）。
public struct ToneAdjust: Codable, Sendable, Equatable {
    public var contrast = 0.0
    public var highlights = 0.0
    public var shadows = 0.0
    public var whites = 0.0
    public var blacks = 0.0
    public init(contrast: Double = 0, highlights: Double = 0, shadows: Double = 0, whites: Double = 0, blacks: Double = 0) {
        self.contrast = contrast
        self.highlights = highlights; self.shadows = shadows; self.whites = whites; self.blacks = blacks
    }

    private enum CodingKeys: String, CodingKey { case contrast, highlights, shadows, whites, blacks }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v(_ k: CodingKeys) throws -> Double { try c.decodeIfPresent(Double.self, forKey: k) ?? 0 }
        self.init(contrast: try v(.contrast), highlights: try v(.highlights), shadows: try v(.shadows),
                  whites: try v(.whites), blacks: try v(.blacks))
    }
    public var isNeutral: Bool { self == ToneAdjust() }
}

/// 第一段：每張照片各自的平衡與修正。自動產生，可手改。數值全部以 0 為中性。
/// 光線（曝光、亮部陰影、白黑）與遮罩都在這一段，所以換 Look、把 Look 套到別張都不會帶走它們。
public struct Correction: Codable, Sendable, Equatable {
    public var whiteBalance = CorrectionStep(WhiteBalance())
    public var exposure = CorrectionStep(0.0)
    public var blackPoint = CorrectionStep(0.0)
    public var whitePoint = CorrectionStep(0.0)
    /// 0...1
    public var foregroundRescue = CorrectionStep(0.0)
    public var tone = CorrectionStep(ToneAdjust())
    /// 這張的局部調整（主體、背景、天空、線性、放射）。
    public var masks: [MaskAdjustment] = []
    public var confidence = 0.0
    public var flags: [CorrectionFlag] = []
    public init() {}

    public static var neutral: Correction { Correction() }

    private enum CodingKeys: String, CodingKey {
        case whiteBalance, exposure, blackPoint, whitePoint, foregroundRescue, tone, masks, confidence, flags
    }

    /// 舊版存檔沒有 `tone`、`masks`，讀成中性。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        whiteBalance = try c.decodeIfPresent(CorrectionStep<WhiteBalance>.self, forKey: .whiteBalance) ?? whiteBalance
        exposure = try c.decodeIfPresent(CorrectionStep<Double>.self, forKey: .exposure) ?? exposure
        blackPoint = try c.decodeIfPresent(CorrectionStep<Double>.self, forKey: .blackPoint) ?? blackPoint
        whitePoint = try c.decodeIfPresent(CorrectionStep<Double>.self, forKey: .whitePoint) ?? whitePoint
        foregroundRescue = try c.decodeIfPresent(CorrectionStep<Double>.self, forKey: .foregroundRescue) ?? foregroundRescue
        tone = try c.decodeIfPresent(CorrectionStep<ToneAdjust>.self, forKey: .tone) ?? tone
        masks = try c.decodeIfPresent([MaskAdjustment].self, forKey: .masks) ?? []
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence) ?? 0
        flags = try c.decodeIfPresent([CorrectionFlag].self, forKey: .flags) ?? []
    }
}
