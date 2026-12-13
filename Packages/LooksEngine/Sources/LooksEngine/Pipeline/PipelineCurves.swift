import Foundation

/// 256 格 1D 查表。線性內插，單調性在建表時保證。
struct CurveTable: Sendable {
    static let count = 256
    var values: [Float]

    static let identity = CurveTable(values: (0..<count).map { Float($0) / Float(count - 1) })

    func callAsFunction(_ x: Float) -> Float {
        let p = min(max(x, 0), 1) * Float(Self.count - 1)
        let i = min(Int(p), Self.count - 2)
        let f = p - Float(i)
        return values[i] * (1 - f) + values[i + 1] * f
    }

    /// 控制點 → Fritsch–Carlson 單調三次樣條 → 查表。空陣列代表直線。
    /// 控制點的 y 先取累積最大值（保證資料單調），端點沒給時補 (0,0)、(1,1)。
    static func build(_ points: [CurvePoint]) -> CurveTable {
        guard !points.isEmpty else { return .identity }
        var pts = points.map { (x: min(max($0.x, 0), 1), y: min(max($0.y, 0), 1)) }
            .sorted { $0.x < $1.x }
        var merged: [(x: Double, y: Double)] = []
        for p in pts {
            if let last = merged.last, p.x - last.x < 1e-4 { merged[merged.count - 1].y = p.y } else { merged.append(p) }
        }
        pts = merged
        if pts[0].x > 1e-4 { pts.insert((0, 0), at: 0) }
        if pts[pts.count - 1].x < 1 - 1e-4 { pts.append((1, 1)) }
        var top = 0.0
        for i in pts.indices {
            top = max(top, pts[i].y)
            pts[i].y = top
        }
        let slopes = tangents(pts)
        let table = (0..<count).map { i -> Float in
            Float(evaluate(pts, slopes, x: Double(i) / Double(count - 1)))
        }
        return CurveTable(values: table)
    }

    private static func tangents(_ p: [(x: Double, y: Double)]) -> [Double] {
        let n = p.count
        guard n > 1 else { return [0] }
        var d = [Double](repeating: 0, count: n - 1)
        for k in 0..<(n - 1) { d[k] = (p[k + 1].y - p[k].y) / (p[k + 1].x - p[k].x) }
        var m = [Double](repeating: 0, count: n)
        m[0] = d[0]
        m[n - 1] = d[n - 2]
        for k in 1..<max(n - 1, 1) { m[k] = d[k - 1] * d[k] <= 0 ? 0 : (d[k - 1] + d[k]) / 2 }
        for k in 0..<(n - 1) {
            if d[k] == 0 { m[k] = 0; m[k + 1] = 0; continue }
            let a = m[k] / d[k], b = m[k + 1] / d[k]
            let s = a * a + b * b
            if s > 9 {
                let t = 3 / s.squareRoot()
                m[k] = t * a * d[k]
                m[k + 1] = t * b * d[k]
            }
        }
        return m
    }

    private static func evaluate(_ p: [(x: Double, y: Double)], _ m: [Double], x: Double) -> Double {
        var k = 0
        while k < p.count - 2 && x > p[k + 1].x { k += 1 }
        let h = p[k + 1].x - p[k].x
        let t = (x - p[k].x) / h
        let t2 = t * t, t3 = t2 * t
        let v = (2 * t3 - 3 * t2 + 1) * p[k].y + (t3 - 2 * t2 + t) * h * m[k]
            + (-2 * t3 + 3 * t2) * p[k + 1].y + (t3 - t2) * h * m[k + 1]
        return min(max(v, p[0].y), p[p.count - 1].y)
    }
}
