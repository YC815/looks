import Foundation

/// 成對擬合的回報。色差一律是 Oklab 距離 ×100（約 1 為剛可察覺）。
public struct FitReport: Sendable {
    public struct Patch: Sendable {
        public let before: SIMD3<Float>
        public let target: SIMD3<Float>
        public let predicted: SIMD3<Float>
        public let deltaE: Float
    }

    public struct PairResult: Sendable {
        /// 該組最常出現的顏色，擬合後預測與實際「後」圖的對照。
        public let patches: [Patch]
        public let patchMeanDeltaE: Float
        public let correlation: Float
        public let sampleCount: Int
    }

    public enum Validation: String, Sendable {
        /// 兩組以上：輪流留一組不參與擬合。
        case leaveOnePairOut
        /// 只有一組：把畫面切成 16×16 的方塊，輪流留一批。
        case leaveOneBlockOut
    }

    public let validation: Validation
    public let leaveOutMeanDeltaE: Float
    public let leaveOutP95DeltaE: Float
    public let trainMeanDeltaE: Float
    /// 有資料支撐的格點占全部 33³ 格點的比例。
    public let coverage: Float
    public let pairs: [PairResult]
}

public enum FitError: Error, Equatable {
    case noPairs
    case aspectMismatch(pair: Int, ratio: Double)
    case lowCorrelation(pair: Int, value: Double)
    case tooFewSamples
}
