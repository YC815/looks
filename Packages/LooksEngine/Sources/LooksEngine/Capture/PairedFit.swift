import CoreImage
import Foundation

/// 由成對的前後圖擬合出 33 格查色表。
///
/// 模型：after ≈ before + Σ w·δ，w 為 before 顏色在格點上的三線性權重，δ 為各格點相對 identity 的位移。
/// 最小化 Σ(殘差)² + λ·Σ(相鄰格點 δ 差)²，用預處理共軛梯度解（三個通道各解一次）。
/// 沒有資料的格點只受平滑項約束，值由鄰近格點平均而來（即外插）。
public enum PairedFit {
    public struct Tuning: Sendable {
        public var gridSize = CubeLUT.standardSize
        public var maxSide = 256
        public var maxTotalSamples = 80_000
        public var smoothness = 0.05
        public var aspectTolerance = 0.1
        public var minCorrelation = 0.3
        public var blockSize = 16
        public var blockFolds = 5
        public var coverageWeight = 0.25
        public var patchesPerPair = 12
        public init() {}
    }

    @_optimize(speed)
    public static func fit(pairs: [(before: CIImage, after: CIImage)],
                           tuning: Tuning = Tuning()) throws -> (lut: CubeLUT, report: FitReport) {
        guard !pairs.isEmpty else { throw FitError.noPairs }
        let samples = try collect(pairs, tuning)
        guard samples.count >= 64 else { throw FitError.tooFewSamples }

        let system = FitSystem(samples: samples, n: tuning.gridSize, lambda: tuning.smoothness)
        let full = system.solve(excluding: nil, warm: nil, maxIterations: 150)
        let lut = system.makeLUT(full)

        let foldIDs = Set(samples.fold)
        var held: [Float] = []
        for fold in foldIDs.sorted() {
            let sol = system.solve(excluding: fold, warm: full, maxIterations: 60)
            let partial = system.makeLUT(sol)
            for s in 0..<samples.count where samples.fold[s] == fold {
                held.append(ColorMath.deltaE(partial.sample(samples.before[s]), samples.after[s]))
            }
        }
        held.sort()
        let train = (0..<samples.count).map { ColorMath.deltaE(lut.sample(samples.before[$0]), samples.after[$0]) }
        let report = FitReport(
            validation: pairs.count >= 2 ? .leaveOnePairOut : .leaveOneBlockOut,
            leaveOutMeanDeltaE: held.reduce(0, +) / Float(held.count),
            leaveOutP95DeltaE: ColorMath.percentile(held, 0.95),
            trainMeanDeltaE: train.reduce(0, +) / Float(train.count),
            coverage: system.coverage(threshold: Float(tuning.coverageWeight)),
            pairs: (0..<pairs.count).map { patchResult(pair: $0, samples: samples, lut: lut, tuning: tuning) })
        return (lut, report)
    }

    // MARK: - 取樣

    struct Samples {
        var before: [SIMD3<Float>] = []
        var after: [SIMD3<Float>] = []
        var pair: [Int] = []
        var fold: [Int] = []
        var count: Int { before.count }
        var correlations: [Float] = []
    }

    @_optimize(speed)
    static func collect(_ pairs: [(before: CIImage, after: CIImage)], _ t: Tuning) throws -> Samples {
        var out = Samples()
        let stride = max(1, Int((Double(pairs.count * t.maxSide * t.maxSide) / Double(t.maxTotalSamples)).rounded(.up)))
        for (index, pair) in pairs.enumerated() {
            let be = pair.before.extent, ae = pair.after.extent
            let ratio = (be.width / be.height) / (ae.width / ae.height)
            guard abs(ratio - 1) <= t.aspectTolerance else { throw FitError.aspectMismatch(pair: index, ratio: ratio) }
            let (w, h) = PixelGrid.fitSize(be, maxSide: t.maxSide)
            let b = try PixelGrid.render(pair.before, width: w, height: h)
            let a = try PixelGrid.render(pair.after, width: w, height: h)
            let corr = lumaCorrelation(b, a)
            guard Double(corr) >= t.minCorrelation else { throw FitError.lowCorrelation(pair: index, value: Double(corr)) }
            out.correlations.append(Float(corr))
            for y in 0..<h {
                for x in 0..<w where (y * w + x) % stride == 0 {
                    out.before.append(b.pixel(y * w + x))
                    out.after.append(a.pixel(y * w + x))
                    out.pair.append(index)
                    let block = (y / t.blockSize) * 31 + (x / t.blockSize) * 17
                    out.fold.append(pairs.count >= 2 ? index : block % t.blockFolds)
                }
            }
        }
        return out
    }

    @_optimize(speed)
    static func lumaCorrelation(_ a: PixelGrid, _ b: PixelGrid) -> Float {
        let n = a.width * a.height
        func luma(_ g: PixelGrid, _ i: Int) -> Double {
            let p = g.pixel(i)
            return Double(0.2126 * p.x + 0.7152 * p.y + 0.0722 * p.z)
        }
        var sa = 0.0, sb = 0.0, saa = 0.0, sbb = 0.0, sab = 0.0
        for i in 0..<n {
            let x = luma(a, i), y = luma(b, i)
            sa += x; sb += y; saa += x * x; sbb += y * y; sab += x * y
        }
        let m = Double(n)
        let cov = sab / m - sa * sb / (m * m)
        let va = saa / m - sa * sa / (m * m), vb = sbb / m - sb * sb / (m * m)
        guard va > 1e-9, vb > 1e-9 else { return 0 }
        return Float(cov / (va * vb).squareRoot())
    }

    // MARK: - 色塊對照

    @_optimize(speed)
    static func patchResult(pair: Int, samples: Samples, lut: CubeLUT, tuning t: Tuning) -> FitReport.PairResult {
        struct Bin { var before = SIMD3<Float>(repeating: 0); var after = SIMD3<Float>(repeating: 0); var count = 0 }
        var bins: [Int: Bin] = [:]
        var total = 0
        for s in 0..<samples.count where samples.pair[s] == pair {
            let p = samples.before[s]
            let key = Int(p.x * 5.99) * 36 + Int(p.y * 5.99) * 6 + Int(p.z * 5.99)
            bins[key, default: Bin()].before += p
            bins[key, default: Bin()].after += samples.after[s]
            bins[key, default: Bin()].count += 1
            total += 1
        }
        let top = bins.values.sorted { $0.count > $1.count }.prefix(t.patchesPerPair)
        let patches = top.map { bin -> FitReport.Patch in
            let before = bin.before / Float(bin.count), target = bin.after / Float(bin.count)
            let predicted = lut.sample(before.x, before.y, before.z)
            return FitReport.Patch(before: before, target: target, predicted: predicted,
                                   deltaE: ColorMath.deltaE(predicted, target))
        }
        let mean = patches.isEmpty ? 0 : patches.map(\.deltaE).reduce(0, +) / Float(patches.count)
        return FitReport.PairResult(patches: patches, patchMeanDeltaE: mean,
                                    correlation: samples.correlations[pair], sampleCount: total)
    }
}

extension CubeLUT {
    public func sample(_ rgb: SIMD3<Float>) -> SIMD3<Float> { sample(rgb.x, rgb.y, rgb.z) }
}

// MARK: - 最小平方系統

/// 樣本的三線性權重加格點圖的平滑項。格點順序與 `CubeLUT.data` 相同（紅最快）。
struct FitSystem {
    let n: Int
    let lambda: Double
    let sampleCount: Int
    let folds: [Int]
    var nodeIndex: [Int32]     // 每樣本 8 個
    var weight: [Double]       // 每樣本 8 個
    var delta: [[Double]]      // 三個通道，每樣本一個：after - before

    @_optimize(speed)
    init(samples: PairedFit.Samples, n: Int, lambda: Double) {
        self.n = n
        self.lambda = lambda
        sampleCount = samples.count
        folds = samples.fold
        nodeIndex = []
        weight = []
        nodeIndex.reserveCapacity(samples.count * 8)
        weight.reserveCapacity(samples.count * 8)
        delta = [[Double]](repeating: [], count: 3)
        let last = Float(n - 1)
        for s in 0..<samples.count {
            let p = samples.before[s]
            var i0 = [0, 0, 0], f = [Float](repeating: 0, count: 3)
            for k in 0..<3 {
                let u = min(max(p[k], 0), 1) * last
                i0[k] = min(Int(u), n - 2)
                f[k] = u - Float(i0[k])
            }
            for corner in 0..<8 {
                let dr = corner & 1, dg = (corner >> 1) & 1, db = (corner >> 2) & 1
                let w = (dr == 1 ? f[0] : 1 - f[0]) * (dg == 1 ? f[1] : 1 - f[1]) * (db == 1 ? f[2] : 1 - f[2])
                nodeIndex.append(Int32(((i0[2] + db) * n + i0[1] + dg) * n + i0[0] + dr))
                weight.append(Double(w))
            }
            let d = samples.after[s] - p
            for k in 0..<3 { delta[k].append(Double(d[k])) }
        }
    }

    var nodeCount: Int { n * n * n }

    @_optimize(speed)
    func coverage(threshold: Float) -> Float {
        var acc = [Float](repeating: 0, count: nodeCount)
        for i in 0..<nodeIndex.count { acc[Int(nodeIndex[i])] += Float(weight[i]) }
        return Float(acc.filter { $0 >= threshold }.count) / Float(nodeCount)
    }

    @_optimize(speed)
    func makeLUT(_ solution: [[Double]]) -> CubeLUT {
        var lut = CubeLUT.identity(size: n, title: "成對擬合")
        for node in 0..<nodeCount {
            for k in 0..<3 {
                lut.data[node * 3 + k] = min(max(lut.data[node * 3 + k] + Float(solution[k][node]), 0), 1)
            }
        }
        return lut
    }

    func solve(excluding fold: Int?, warm: [[Double]]?, maxIterations: Int) -> [[Double]] {
        (0..<3).map { k in
            solveChannel(delta[k], excluding: fold, warm: warm?[k], maxIterations: maxIterations)
        }
    }

    @_optimize(speed)
    private func solveChannel(_ d: [Double], excluding fold: Int?, warm: [Double]?, maxIterations: Int) -> [Double] {
        let count = nodeCount
        let eps = 1e-6
        // 右手邊與預處理對角線
        var rhs = [Double](repeating: 0, count: count)
        var diag = [Double](repeating: eps, count: count)
        for s in 0..<sampleCount where fold == nil || folds[s] != fold {
            for c in 0..<8 {
                let node = Int(nodeIndex[s * 8 + c]), w = weight[s * 8 + c]
                rhs[node] += w * d[s]
                diag[node] += w * w
            }
        }
        for node in 0..<count { diag[node] += lambda * Double(degree(node)) }

        var x = warm ?? [Double](repeating: 0, count: count)
        var r = rhs
        var ax = apply(x, excluding: fold)
        for i in 0..<count { r[i] -= ax[i] }
        var z = [Double](repeating: 0, count: count)
        for i in 0..<count { z[i] = r[i] / diag[i] }
        var p = z
        var rz = dot(r, z)
        let stop = 1e-8 * max(dot(rhs, rhs), 1e-12)
        for _ in 0..<maxIterations {
            if dot(r, r) < stop { break }
            ax = apply(p, excluding: fold)
            let alpha = rz / max(dot(p, ax), 1e-300)
            for i in 0..<count {
                x[i] += alpha * p[i]
                r[i] -= alpha * ax[i]
                z[i] = r[i] / diag[i]
            }
            let rzNew = dot(r, z)
            let beta = rzNew / rz
            rz = rzNew
            for i in 0..<count { p[i] = z[i] + beta * p[i] }
        }
        return x
    }

    private func degree(_ node: Int) -> Int {
        let r = node % n, g = (node / n) % n, b = node / (n * n)
        return (r > 0 ? 1 : 0) + (r < n - 1 ? 1 : 0) + (g > 0 ? 1 : 0) + (g < n - 1 ? 1 : 0)
            + (b > 0 ? 1 : 0) + (b < n - 1 ? 1 : 0)
    }

    /// (WᵀW + λL + εI) x
    @_optimize(speed)
    private func apply(_ x: [Double], excluding fold: Int?) -> [Double] {
        var out = [Double](repeating: 1e-6, count: nodeCount)
        for i in 0..<nodeCount { out[i] *= x[i] }
        for s in 0..<sampleCount where fold == nil || folds[s] != fold {
            var v = 0.0
            for c in 0..<8 { v += weight[s * 8 + c] * x[Int(nodeIndex[s * 8 + c])] }
            for c in 0..<8 { out[Int(nodeIndex[s * 8 + c])] += weight[s * 8 + c] * v }
        }
        let n = self.n, nn = n * n
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    let node = (b * n + g) * n + r
                    let v = x[node]
                    var acc = 0.0
                    if r > 0 { acc += v - x[node - 1] }
                    if r < n - 1 { acc += v - x[node + 1] }
                    if g > 0 { acc += v - x[node - n] }
                    if g < n - 1 { acc += v - x[node + n] }
                    if b > 0 { acc += v - x[node - nn] }
                    if b < n - 1 { acc += v - x[node + nn] }
                    out[node] += lambda * acc
                }
            }
        }
        return out
    }

    private func dot(_ a: [Double], _ b: [Double]) -> Double {
        var s = 0.0
        for i in 0..<a.count { s += a[i] * b[i] }
        return s
    }
}
