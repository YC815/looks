import Foundation
import LooksEngine

/// 內建 6 個 Look 的起點。之後由使用者的參考圖重調。數值為相對調整，0 為中性。
enum BuiltinLooks {
    private static func id(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))!
    }

    static let all: [Look] = [clean, warmFilm, tealOrange, muted, blackWhite, soft]

    static func isBuiltin(_ id: UUID) -> Bool { all.contains { $0.id == id } }

    private static func wheel(_ hue: Double, _ amount: Double) -> GradingWheel {
        var w = GradingWheel()
        w.hue = hue
        w.amount = amount
        return w
    }

    static var clean: Look {
        var l = Look(id: id(1), name: "乾淨")
        l.basic.contrast = 0.10
        l.basic.vibrance = 0.20
        l.basic.highlights = -0.10
        l.basic.shadows = 0.10
        l.texture.clarity = 0.08
        return l
    }

    static var warmFilm: Look {
        var l = Look(id: id(2), name: "暖底片")
        l.basic.temperature = 0.10
        l.basic.contrast = 0.05
        l.basic.saturation = -0.06
        l.curves.luma = [CurvePoint(x: 0, y: 0.06), CurvePoint(x: 0.5, y: 0.5), CurvePoint(x: 1, y: 0.97)]
        l.grading.highlights = wheel(68, 0.30)
        l.grading.shadows = wheel(215, 0.12)
        l.texture.grain = 0.22
        return l
    }

    static var tealOrange: Look {
        var l = Look(id: id(3), name: "青橙")
        l.basic.contrast = 0.15
        l.basic.vibrance = 0.10
        l.grading.shadows = wheel(205, 0.50)
        l.grading.highlights = wheel(58, 0.42)
        l.mixer.blue.hue = -0.35
        l.mixer.blue.saturation = 0.10
        l.mixer.orange.saturation = 0.08
        return l
    }

    static var muted: Look {
        var l = Look(id: id(4), name: "低飽和")
        l.basic.saturation = -0.28
        l.basic.contrast = 0.08
        l.mixer.green.hue = -0.45
        l.mixer.green.saturation = -0.25
        l.curves.luma = [CurvePoint(x: 0, y: 0.04), CurvePoint(x: 1, y: 0.98)]
        return l
    }

    static var blackWhite: Look {
        var l = Look(id: id(5), name: "黑白")
        l.baseLUT = monochromeLUT(weights: SIMD3(0.46, 0.50, 0.04))
        l.basic.contrast = 0.30
        l.basic.blacks = -0.10
        l.texture.grain = 0.15
        return l
    }

    static var soft: Look {
        var l = Look(id: id(6), name: "淡雅")
        l.basic.exposure = 0.20
        l.basic.contrast = -0.15
        l.basic.blacks = 0.35
        l.basic.whites = -0.10
        l.basic.saturation = -0.10
        l.basic.vibrance = 0.10
        l.grading.highlights = wheel(200, 0.14)
        return l
    }

    /// 以 Display P3 編碼值加權成單色的查色表。紅橙提亮、藍壓暗。
    static func monochromeLUT(weights w: SIMD3<Float>, size n: Int = 17) -> CubeLUT {
        var data: [Float] = []
        data.reserveCapacity(n * n * n * 3)
        let step = 1 / Float(n - 1)
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    let y = min(max(w.x * Float(r) * step + w.y * Float(g) * step + w.z * Float(b) * step, 0), 1)
                    data += [y, y, y]
                }
            }
        }
        return CubeLUT(title: "黑白", size: n, data: data)
    }
}
