import Foundation
import LooksEngine

/// 曲線純函式。無 UI 依賴，可直接單元測試。
enum CurveMath {
    static let maxPoints = 8
    static let epsilon = 0.01

    /// 單調三次樣條（Fritsch–Carlson）。點以 x 嚴格遞增排列。輸出夾在 0...1。
    struct Spline: Equatable {
        let xs: [Double]
        let ys: [Double]
        let slopes: [Double]

        init(points: [CurvePoint]) {
            let sorted = points.sorted { $0.x < $1.x }
            xs = sorted.map(\.x)
            ys = sorted.map(\.y)
            slopes = Spline.tangents(xs: xs, ys: ys)
        }

        func value(at x: Double) -> Double {
            let n = xs.count
            if n == 0 { return min(max(x, 0), 1) }
            if n == 1 { return ys[0] }
            if x <= xs[0] { return ys[0] }
            if x >= xs[n - 1] { return ys[n - 1] }
            var i = 0
            while i < n - 2 && x > xs[i + 1] { i += 1 }
            let h = xs[i + 1] - xs[i]
            let t = (x - xs[i]) / h
            let t2 = t * t, t3 = t2 * t
            let h00: Double = 2 * t3 - 3 * t2 + 1
            let h10: Double = t3 - 2 * t2 + t
            let h01: Double = -2 * t3 + 3 * t2
            let h11: Double = t3 - t2
            let left: Double = h00 * ys[i] + h10 * h * slopes[i]
            let right: Double = h01 * ys[i + 1] + h11 * h * slopes[i + 1]
            let y = left + right
            return min(max(y, 0), 1)
        }

        func samples(count: Int) -> [Double] {
            (0..<count).map { value(at: Double($0) / Double(count - 1)) }
        }

        private static func tangents(xs: [Double], ys: [Double]) -> [Double] {
            let n = xs.count
            guard n > 1 else { return Array(repeating: 0, count: n) }
            var d = [Double]()
            for i in 0..<(n - 1) {
                let dy: Double = ys[i + 1] - ys[i]
                let dx: Double = xs[i + 1] - xs[i]
                d.append(dy / dx)
            }
            var m = [Double](repeating: 0, count: n)
            m[0] = d[0]
            m[n - 1] = d[n - 2]
            for i in 1..<(n - 1) {
                m[i] = d[i - 1] * d[i] <= 0 ? 0 : (d[i - 1] + d[i]) / 2
            }
            for i in 0..<(n - 1) {
                if d[i] == 0 { m[i] = 0; m[i + 1] = 0; continue }
                let a = m[i] / d[i], b = m[i + 1] / d[i]
                let s = a * a + b * b
                if s > 9 {
                    let tau: Double = 3.0 / s.squareRoot()
                    let di: Double = d[i]
                    m[i] = Double(tau * a * di)
                    m[i + 1] = Double(tau * b * di)
                }
            }
            return m
        }
    }

    /// 手勢區比方框每邊多出的圈，端點在方框角上，外半邊也要按得到。
    static let handleInset: CGFloat = 16

    /// 方框座標（左上為原點）裡，離 `loc` 最近且在 `radius` 內的控制點索引。
    static func nearestPoint(_ points: [CurvePoint], to loc: CGPoint, size: CGSize, radius: CGFloat) -> Int? {
        let hit = points.enumerated().map { i, p -> (Int, CGFloat) in
            (i, hypot(p.x * size.width - loc.x, (1 - p.y) * size.height - loc.y))
        }.min { $0.1 < $1.1 }
        guard let hit, hit.1 <= radius else { return nil }
        return hit.0
    }

    static let identity = [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)]

    /// 空陣列代表直線；編輯時一律展開成含兩端點的完整點列。
    /// 端點沒給時和引擎一樣補 (0,0)、(1,1)，畫出來才與實際輸出一致。
    static func expanded(_ points: [CurvePoint]) -> [CurvePoint] {
        guard !points.isEmpty else { return identity }
        var out = points.sorted { $0.x < $1.x }
        if out[0].x > 1e-4 { out.insert(CurvePoint(x: 0, y: 0), at: 0) }
        if out[out.count - 1].x < 1 - 1e-4 { out.append(CurvePoint(x: 1, y: 1)) }
        return out
    }

    /// 與直線等價的點列存成空陣列。
    static func compacted(_ points: [CurvePoint]) -> [CurvePoint] {
        let isIdentity = points.allSatisfy { abs($0.x - $0.y) < 1e-6 }
        return isIdentity ? [] : points
    }

    /// 移動第 index 個點。x 夾在鄰點之間，y 夾在鄰點 y 之間，曲線因此不會回折。兩端點的 x 固定。
    static func moved(_ points: [CurvePoint], index: Int, to target: CurvePoint) -> [CurvePoint] {
        var p = points
        guard p.indices.contains(index) else { return p }
        let last = p.count - 1
        let loX = index == 0 ? 0 : p[index - 1].x + epsilon
        let hiX = index == last ? 1 : p[index + 1].x - epsilon
        let loY = index == 0 ? 0 : p[index - 1].y
        let hiY = index == last ? 1 : p[index + 1].y
        let x = index == 0 ? 0 : index == last ? 1 : min(max(target.x, loX), hiX)
        p[index] = CurvePoint(x: x, y: min(max(target.y, loY), hiY))
        return p
    }

    /// 插入新點，回傳新點列與新點的索引。已滿 8 點或離既有點太近時回傳 nil。
    static func inserted(_ points: [CurvePoint], at point: CurvePoint) -> (points: [CurvePoint], index: Int)? {
        guard points.count < maxPoints else { return nil }
        let x = min(max(point.x, epsilon), 1 - epsilon)
        guard !points.contains(where: { abs($0.x - x) < epsilon }) else { return nil }
        var p = points
        let index = p.firstIndex { $0.x > x } ?? p.count
        p.insert(CurvePoint(x: x, y: 0), at: index)
        return (moved(p, index: index, to: CurvePoint(x: x, y: point.y)), index)
    }

    /// 刪除內部點；兩端點不能刪。
    static func removed(_ points: [CurvePoint], index: Int) -> [CurvePoint] {
        guard index > 0, index < points.count - 1 else { return points }
        var p = points
        p.remove(at: index)
        return p
    }

    /// 起手形狀。
    enum Preset: CaseIterable {
        case line, sCurve, invertedS, liftBlacks

        var points: [CurvePoint] {
            switch self {
            case .line: return identity
            case .sCurve: return [.init(x: 0, y: 0), .init(x: 0.25, y: 0.18), .init(x: 0.75, y: 0.82), .init(x: 1, y: 1)]
            case .invertedS: return [.init(x: 0, y: 0), .init(x: 0.25, y: 0.33), .init(x: 0.75, y: 0.67), .init(x: 1, y: 1)]
            case .liftBlacks: return [.init(x: 0, y: 0.16), .init(x: 1, y: 1)]
            }
        }
    }

    /// 檢查曲線單調遞增（供測試用）。
    static func isMonotonic(_ points: [CurvePoint]) -> Bool {
        zip(points, points.dropFirst()).allSatisfy { $0.x < $1.x && $0.y <= $1.y }
    }
}
