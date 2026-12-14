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

/// 自動校正結果。數值全部以 0 為中性。
public struct Correction: Codable, Sendable, Equatable {
    public var whiteBalance = CorrectionStep(WhiteBalance())
    public var exposure = CorrectionStep(0.0)
    public var blackPoint = CorrectionStep(0.0)
    public var whitePoint = CorrectionStep(0.0)
    /// 0...1
    public var foregroundRescue = CorrectionStep(0.0)
    public var confidence = 0.0
    public var flags: [CorrectionFlag] = []
    public init() {}

    public static var neutral: Correction { Correction() }
}
