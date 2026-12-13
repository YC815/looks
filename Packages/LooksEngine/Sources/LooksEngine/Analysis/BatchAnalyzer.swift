import Foundation

public struct BatchInput: Sendable {
    public var id: UUID
    public var analysis: PhotoAnalysis
    public init(id: UUID, analysis: PhotoAnalysis) {
        self.id = id
        self.analysis = analysis
    }
}

/// 整批共同的目標範圍。每張的校正超出才往範圍內靠。
public struct BatchTargets: Sendable, Equatable {
    /// 校正後黑點（0.5% 分位的線性亮度）。
    public var blackLevel: ClosedRange<Double>
    /// 膚色 Oklch 色相（弧度）；整批沒有人臉為 nil。供 Look 階段的膚色保護使用。
    public var skinHue: ClosedRange<Double>?
    /// 校正後 Oklab 彩度第 95 百分位的上限。供 Look 階段限制飽和度使用。
    public var saturationCeiling: Double
}

public struct BatchAnalysisResult: Sendable {
    public var groups: [PhotoGroup]
    public var representativeIDs: [UUID]
    public var targets: BatchTargets
    /// 套用共同目標範圍後的校正（目前只有黑點會被調整）。
    public var corrections: [UUID: Correction]

    public func apply(to session: inout BatchSession) {
        session.groups = groups
        session.representativeIDs = representativeIDs
    }
}

public struct BatchAnalyzer: Sendable {
    public var tuning: AnalysisTuning
    public init(tuning: AnalysisTuning = .standard) { self.tuning = tuning }

    public func analyze(_ inputs: [BatchInput]) -> BatchAnalysisResult {
        let targets = sharedTargets(inputs)
        let groups = makeGroups(inputs)
        let named = labelAndScale(groups, inputs)
        return BatchAnalysisResult(
            groups: named,
            representativeIDs: representatives(inputs, groups: groups),
            targets: targets,
            corrections: harmonize(inputs, targets))
    }

    // MARK: 距離

    func distance(_ a: [Double], _ b: [Double]) -> Double {
        var sum = 0.0, weights = 0.0
        for i in a.indices {
            let d = (a[i] - b[i]) / tuning.featureScales[i]
            sum += tuning.featureWeights[i] * d * d
            weights += tuning.featureWeights[i]
        }
        return (sum / weights).squareRoot()
    }

    func centroid(_ vectors: [[Double]]) -> [Double] {
        guard let first = vectors.first else { return [] }
        return first.indices.map { i in vectors.reduce(0) { $0 + $1[i] } / Double(vectors.count) }
    }

    // MARK: 分組

    /// 回傳每組的輸入索引。2–3 張不分組。
    func makeGroups(_ inputs: [BatchInput]) -> [[Int]] {
        guard inputs.count >= tuning.minPhotosToGroup else { return [Array(inputs.indices)] }
        let order = inputs.indices.sorted { lhs, rhs in
            let l = inputs[lhs].analysis.features.time, r = inputs[rhs].analysis.features.time
            guard let l, let r else { return lhs < rhs }
            return l == r ? lhs < rhs : l < r
        }
        var groups = [[order[0]]]
        for (prev, next) in zip(order, order.dropFirst()) {
            if shouldCut(inputs[prev].analysis.features, inputs[next].analysis.features) {
                groups.append([next])
            } else {
                groups[groups.count - 1].append(next)
            }
        }
        return mergeClosest(groups, inputs)
    }

    func shouldCut(_ a: PhotoFeatures, _ b: PhotoFeatures) -> Bool {
        if let ta = a.time, let tb = b.time, tb - ta > tuning.groupTimeGap { return true }
        return distance(a.vector, b.vector) > tuning.groupCutDistance
    }

    func mergeClosest(_ initial: [[Int]], _ inputs: [BatchInput]) -> [[Int]] {
        var groups = initial
        while groups.count > 1 {
            let centers = groups.map { centroid($0.map { inputs[$0].analysis.features.vector }) }
            var best = (d: Double.infinity, i: 0, j: 1)
            for i in groups.indices {
                for j in groups.indices where j > i {
                    let d = distance(centers[i], centers[j])
                    if d < best.d { best = (d, i, j) }
                }
            }
            guard best.d < tuning.groupMergeDistance || groups.count > tuning.maxGroups else { break }
            groups[best.i] += groups[best.j]
            groups.remove(at: best.j)
        }
        return groups
    }

    // MARK: 標籤與強度

    func label(_ members: [PhotoFeatures]) -> String {
        func mean(_ f: (PhotoFeatures) -> Double) -> Double { members.reduce(0) { $0 + f($1) } / Double(members.count) }
        if mean(\.nightScore) >= tuning.nightScoreThreshold { return "夜" }
        if mean(\.sunsetScore) >= tuning.sunsetScoreThreshold { return "黃昏" }
        let enclosed = mean(\.skyFraction) < tuning.enclosedSkyFraction && mean(\.medianLuma) < tuning.enclosedMedianLuma
        guard enclosed else { return "白天" }
        return mean(\.estimatedTemperature) < tuning.shadeIlluminant ? "陰影" : "室內"
    }

    func labelAndScale(_ groups: [[Int]], _ inputs: [BatchInput]) -> [PhotoGroup] {
        let features = groups.map { $0.map { inputs[$0].analysis.features } }
        let labels = features.map(label)
        let centers = features.map { centroid($0.map(\.vector)) }
        let day = groups.indices.filter { labels[$0] == "白天" }
        let pool = day.isEmpty ? Array(groups.indices) : day
        let ref = pool.max { groups[$0].count < groups[$1].count } ?? 0
        return groups.indices.map { g in
            let floor = labels[g] == "夜" ? tuning.nightStrengthFloor : tuning.otherStrengthFloor
            let scale = g == ref ? 1 : max(floor, 1 - tuning.strengthFalloff * distance(centers[g], centers[ref]))
            return PhotoGroup(label: labels[g], photoIDs: groups[g].map { inputs[$0].id }, strengthScale: scale)
        }
    }

    // MARK: 代表照

    /// 每組一張（最接近重心）→ 最遠點取樣補到目標張數 → 確保至少一張有人臉。
    func representatives(_ inputs: [BatchInput], groups: [[Int]]) -> [UUID] {
        guard !inputs.isEmpty else { return [] }
        let vectors = inputs.map { $0.analysis.features.vector }
        let base = min(tuning.representativeRange.upperBound,
                       max(tuning.representativeRange.lowerBound, (inputs.count + 4) / 5))
        let count = min(inputs.count, max(base, groups.count))
        var chosen = groups.map { members -> Int in
            let center = centroid(members.map { vectors[$0] })
            return members.min { distance(vectors[$0], center) < distance(vectors[$1], center) }!
        }
        while chosen.count < count {
            let rest = inputs.indices.filter { !chosen.contains($0) }
            chosen.append(farthest(rest, from: chosen, vectors)!)
        }
        ensureFace(&chosen, inputs, groups, vectors)
        return chosen.sorted().map { inputs[$0].id }
    }

    func farthest(_ candidates: [Int], from chosen: [Int], _ vectors: [[Double]]) -> Int? {
        candidates.max { a, b in
            chosen.map { distance(vectors[a], vectors[$0]) }.min()! < chosen.map { distance(vectors[b], vectors[$0]) }.min()!
        }
    }

    func ensureFace(_ chosen: inout [Int], _ inputs: [BatchInput], _ groups: [[Int]], _ vectors: [[Double]]) {
        let faces = inputs.indices.filter { inputs[$0].analysis.features.hasFaces }
        guard !faces.isEmpty, !chosen.contains(where: { faces.contains($0) }),
              let pick = farthest(faces, from: chosen, vectors) else { return }
        if chosen.count < tuning.representativeRange.upperBound {
            chosen.append(pick)
            return
        }
        // 已滿：換掉同組的代表，組別覆蓋不變。
        guard let group = groups.first(where: { $0.contains(pick) }),
              let old = chosen.firstIndex(where: { group.contains($0) }) else { return }
        chosen[old] = pick
    }

    // MARK: 共同目標範圍

    func sharedTargets(_ inputs: [BatchInput]) -> BatchTargets {
        let f = inputs.map(\.analysis.features)
        let (lo, hi) = tuning.targetPercentiles
        let black = f.map(\.blackLevel)
        let hues = f.compactMap(\.skinHue)
        return BatchTargets(
            blackLevel: percentile(black, lo)...percentile(black, hi),
            skinHue: hues.isEmpty ? nil : percentile(hues, lo)...percentile(hues, hi),
            saturationCeiling: percentile(f.map(\.saturationP95), hi))
    }

    /// 黑點超出共同範圍的照片，把黑點往範圍內移回去；範圍內的照片不動。
    func harmonize(_ inputs: [BatchInput], _ targets: BatchTargets) -> [UUID: Correction] {
        var out = [UUID: Correction]()
        for input in inputs {
            var c = input.analysis.correction
            let level = input.analysis.features.blackLevel
            let delta = level > targets.blackLevel.upperBound ? level - targets.blackLevel.upperBound
                : (level < targets.blackLevel.lowerBound ? level - targets.blackLevel.lowerBound : 0)
            c.blackPoint.value = min(tuning.maxBlackPoint, max(0, c.blackPoint.value + delta))
            out[input.id] = c
        }
        return out
    }
}
