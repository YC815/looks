import Foundation

extension Look {
    /// Look 裡的光線參數（曝光、對比、亮部、陰影、白、黑）。光線屬於每張照片的第一段，Look 只留色彩風格。
    public var hasLight: Bool {
        basic.exposure != 0 || basic.contrast != 0 || basic.highlights != 0 || basic.shadows != 0
            || basic.whites != 0 || basic.blacks != 0
    }

    /// 把光線參數換算進亮度曲線，光線歸零。顏色與其他工具不動。
    /// 曝光、對比、白、黑在 Oklab L 上是單變數函數，換算是精確的（在控制點的取樣精度內）；
    /// 亮部、陰影是空間性運算，以「低頻亮度 = 像素亮度」的全域近似換算（平坦區域相同，細節處略有差異）。
    /// 沒有光線參數時原樣回傳。
    public func foldingLight() -> Look {
        guard hasLight else { return self }
        let b = basic
        let oldCurve = CurveTable.build(curves.luma)
        let contrast = PixelOps.contrastLab(b.contrast)
        let whites = PixelOps.whitesLab(b.whites), blacks = PixelOps.blacksLab(b.blacks)
        let hi = Float(min(max(b.highlights, -1), 1)), sh = Float(min(max(b.shadows, -1), 1))
        let expScale = Float(pow(2, b.exposure / 3))
        /// 舊管線在灰階上的總效果：曝光 → 亮部陰影 → 對比 → 白 → 黑 → 亮度曲線。
        func old(_ l: Float) -> Float {
            var x = l * expScale
            let wh = PipelineColor.smoothstep(0.45, 0.95, x), ws = 1 - PipelineColor.smoothstep(0.05, 0.55, x)
            x *= exp2f((hi * wh + 1.5 * sh * ws) / 3)
            x = contrast(PipelineColor.RGB(x, 0, 0)).x
            x = whites(PipelineColor.RGB(x, 0, 0)).x
            x = blacks(PipelineColor.RGB(x, 0, 0)).x
            return oldCurve(x)
        }
        // 新曲線 = 舊總效果（取樣成密集對應）。
        let n = 400
        let pairs: [(u: Float, v: Float)] = (0...n).map { i in
            let l = Float(i) / Float(n)
            return (l, min(max(old(l), 0), 1))
        }
        func lookup(_ u: Float) -> Float {
            guard let hi = pairs.firstIndex(where: { $0.u >= u }) else { return pairs.last!.v }
            guard hi > 0 else { return pairs[0].v }
            let a = pairs[hi - 1], c = pairs[hi]
            let t = c.u - a.u > 1e-6 ? (u - a.u) / (c.u - a.u) : 0
            return a.v + (c.v - a.v) * t
        }
        // 起始 6 點，在樣條誤差最大處補點，直到誤差 < 0.004 或 16 點。
        func point(_ x: Double) -> CurvePoint { CurvePoint(x: x, y: (Double(lookup(Float(x))) * 1000).rounded() / 1000) }
        var points = [0, 0.2, 0.4, 0.6, 0.8, 1].map(point)
        while points.count < 16 {
            let table = CurveTable.build(points)
            var worst = (x: 0.0, err: Float(0))
            for i in 0...200 {
                let x = Double(i) / 200
                let err = abs(table(Float(x)) - lookup(Float(x)))
                if err > worst.err, !points.contains(where: { abs($0.x - x) < 0.02 }) { worst = (x, err) }
            }
            guard worst.err > 0.004 else { break }
            points.append(point(worst.x))
            points.sort { $0.x < $1.x }
        }
        var out = self
        out.curves.luma = points
        out.basic.exposure = 0; out.basic.contrast = 0; out.basic.highlights = 0; out.basic.shadows = 0
        out.basic.whites = 0; out.basic.blacks = 0
        return out
    }
}
