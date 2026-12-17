import Foundation

/// 亮部柔和收尾：把超出 1 的線性值平滑壓回範圍內，取代硬切成死白。
/// 只看三通道中的最大值，三通道同乘一個比例，所以色相與色度比例不變。
/// 一組逐像素運算的最大輸出 `peak` ≤ 1 時完全不動，中性運算不改影像。
struct Rolloff: Equatable {
    /// 膝點（線性）。以下的值不動；編碼後約 0.906。
    static let knee: Float = 0.8

    /// 量測用：環境變數 `LOOKS_NO_ROLLOFF=1` 關掉收尾（亮部與暗部），供前後對比。
    static let disabled = ProcessInfo.processInfo.environment["LOOKS_NO_ROLLOFF"] == "1"

    let peak: Float
    private let a: Float

    /// `peak`：這組運算可能輸出的最大線性值。≤ 1 時回傳 nil（不需要收尾）。
    init?(peak: Float) {
        guard peak > 1.002, peak.isFinite, !Self.disabled else { return nil }
        self.peak = peak
        a = Self.solve(u: (peak - Self.knee) / (1 - Self.knee))
    }

    /// 找 a > 0 使 (1 − e^(−a·u)) / a = 1（u > 1）：起點斜率 1、u 剛好落在 1。
    static func solve(u: Float) -> Float {
        var lo: Float = 1e-6, hi: Float = 256
        for _ in 0..<60 {
            let mid = (lo + hi) / 2
            if (1 - exp(-mid * u)) / mid > 1 { lo = mid } else { hi = mid }
        }
        return (lo + hi) / 2
    }

    func callAsFunction(_ c: PipelineColor.RGB) -> PipelineColor.RGB {
        let m = max(c.x, c.y, c.z)
        guard m > Self.knee else { return c }
        let u = (m - Self.knee) / (1 - Self.knee)
        let mapped = Self.knee + (1 - Self.knee) * min((1 - exp(-a * u)) / a, 1)
        return c * (mapped / m)
    }
}

/// 暗部柔和收尾：一組運算把某些顏色推到 0 以下時，把 [floor, toe] 平滑壓到 [0, toe]，取代硬切成死黑。
/// 逐通道處理，形狀與 `Rolloff` 對稱；最小輸出 `floor` ≥ 0 時完全不動。
struct Toe: Equatable {
    /// 線性 0.02（編碼約 0.15）以上不動。
    static let toe: Float = 0.02
    let floor: Float
    private let a: Float

    init?(floor: Float) {
        guard floor < -0.0005, floor.isFinite, !Rolloff.disabled else { return nil }
        self.floor = floor
        a = Rolloff.solve(u: (Self.toe - floor) / Self.toe)
    }

    func callAsFunction(_ c: PipelineColor.RGB) -> PipelineColor.RGB {
        PipelineColor.RGB(map(c.x), map(c.y), map(c.z))
    }

    private func map(_ v: Float) -> Float {
        guard v < Self.toe else { return v }
        let d = (Self.toe - v) / Self.toe
        return Self.toe * (1 - min((1 - exp(-a * d)) / a, 1))
    }
}
