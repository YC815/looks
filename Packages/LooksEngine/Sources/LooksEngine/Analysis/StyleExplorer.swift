import Foundation

/// 「用挑的找風格」：不會描述想要什麼樣子的人，靠在幾張候選裡挑一張來收斂。
///
/// 風格用六個軸表示（全是第二段的顏色風格，不碰每張的光線）。每個軸對應真的工具與滑桿，
/// 挑完之後打開工具看得到是哪幾根動了，順便學會工具。
///
/// - 第一輪「方向」：八個彼此差很遠的風格。
/// - 之後「環形對照」（ring-around）：中間是目前的，周圍八格各往兩個軸偏一步；挑了就換成中心，步伐縮小。
public struct StyleVector: Codable, Sendable, Equatable, Hashable {
    /// 冷 -1 … 暖 +1 → 色溫
    public var warmth = 0.0
    /// 低沉 -1 … 明亮 +1 → 曲線中段
    public var mood = 0.0
    /// 柔 -1 … 硬 +1 → 曲線 S 形
    public var contrast = 0.0
    /// 低彩 -1 … 濃 +1 → 鮮豔度、飽和度（-1 是黑白）
    public var vivid = 0.0
    /// 0 … 1 → 曲線兩端（黑不再全黑、白不再全白）
    public var fade = 0.0
    /// 0 … 1 → 色彩分級，暗部與亮部各推一個顏色
    public var split = 0.0
    public var palette = SplitPalette.tealOrange
    /// 0 … 1 → 顆粒
    public var grain = 0.0

    public init(warmth: Double = 0, mood: Double = 0, contrast: Double = 0, vivid: Double = 0,
                fade: Double = 0, split: Double = 0, palette: SplitPalette = .tealOrange, grain: Double = 0) {
        self.warmth = warmth; self.mood = mood; self.contrast = contrast; self.vivid = vivid
        self.fade = fade; self.split = split; self.palette = palette; self.grain = grain
    }

    public static let zero = StyleVector()

    public subscript(axis: StyleAxis) -> Double {
        get {
            switch axis {
            case .warmth: warmth
            case .mood: mood
            case .contrast: contrast
            case .vivid: vivid
            case .fade: fade
            case .split: split
            }
        }
        set {
            let v = min(max(newValue, axis.range.lowerBound), axis.range.upperBound)
            switch axis {
            case .warmth: warmth = v
            case .mood: mood = v
            case .contrast: contrast = v
            case .vivid: vivid = v
            case .fade: fade = v
            case .split: split = v
            }
        }
    }
}

/// 分離色調的配色：暗部色相、亮部色相（度）。
public enum SplitPalette: String, Codable, Sendable, CaseIterable, Hashable {
    /// 暗部青、亮部橙（電影常見）
    case tealOrange
    /// 暗部綠、亮部金（底片）
    case filmGreen
    /// 暗部藍、亮部粉
    case bluePink

    public var hues: (shadows: Double, highlights: Double) {
        switch self {
        case .tealOrange: (195, 35)
        case .filmGreen: (150, 48)
        case .bluePink: (225, 340)
        }
    }
}

public enum StyleAxis: String, Codable, Sendable, CaseIterable, Hashable {
    case warmth, mood, contrast, vivid, fade, split

    public var range: ClosedRange<Double> {
        switch self {
        case .fade, .split: 0...1
        default: -1...1
        }
    }

    /// 軸的名稱（給切換鈕）。
    public var name: String {
        switch self {
        case .warmth: "冷暖"
        case .mood: "明暗"
        case .contrast: "對比"
        case .vivid: "濃淡"
        case .fade: "褪色"
        case .split: "分離色調"
        }
    }

    /// 這個軸動的是哪個工具（業界名稱）。
    public var tool: String {
        switch self {
        case .warmth: "色溫"
        case .mood: "曲線"
        case .contrast: "曲線"
        case .vivid: "鮮豔度"
        case .fade: "曲線"
        case .split: "色彩分級"
        }
    }

    /// 往負、往正兩端的說法（給格子邊的小標籤）。
    public var ends: (minus: String, plus: String) {
        switch self {
        case .warmth: ("冷", "暖")
        case .mood: ("暗", "亮")
        case .contrast: ("柔", "硬")
        case .vivid: ("淡", "濃")
        case .fade: ("實", "霧")
        case .split: ("單純", "分色")
        }
    }

    /// 環形對照第一輪的步伐。
    var step: Double {
        switch self {
        case .fade, .split: 0.3
        default: 0.4
        }
    }
}

/// 一張候選：名字只在第一輪有。
public struct StyleCandidate: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var vector: StyleVector
    public init(id: String, name: String, vector: StyleVector) { self.id = id; self.name = name; self.vector = vector }
}

public enum StyleExplorer {
    /// 第一輪的八個方向。彼此在六個軸上至少差一個整步，縮圖一眼看得出不同。
    public static let directions: [StyleCandidate] = [
        .init(id: "clean", name: "清透", vector: .init(warmth: 0.1, mood: 0.6, contrast: -0.2, vivid: 0.3)),
        .init(id: "film", name: "暖調底片", vector: .init(warmth: 0.5, contrast: -0.1, vivid: -0.2, fade: 0.5,
                                                          split: 0.4, palette: .filmGreen, grain: 0.25)),
        .init(id: "moody", name: "冷調低沉", vector: .init(warmth: -0.5, mood: -0.6, contrast: 0.4, vivid: -0.3)),
        .init(id: "cinema", name: "電影青橙", vector: .init(mood: -0.2, contrast: 0.3, split: 0.6, palette: .tealOrange)),
        .init(id: "soft", name: "柔和低彩", vector: .init(mood: 0.2, contrast: -0.4, vivid: -0.6, fade: 0.35)),
        .init(id: "vivid", name: "濃郁", vector: .init(warmth: 0.2, contrast: 0.4, vivid: 0.7)),
        .init(id: "pastel", name: "粉嫩", vector: .init(warmth: -0.15, mood: 0.5, vivid: -0.2, fade: 0.2,
                                                       split: 0.35, palette: .bluePink)),
        .init(id: "mono", name: "黑白", vector: .init(contrast: 0.2, vivid: -1, grain: 0.2)),
    ]

    /// 環形對照能配對的軸。每對是 (橫, 直)。
    public static let axisPairs: [(StyleAxis, StyleAxis)] = [
        (.warmth, .mood), (.vivid, .contrast), (.split, .fade),
    ]

    /// 中心 `v`，橫軸 `x`、直軸 `y` 各偏 ±`step` 倍步伐的 3×3。`[row][col]`，row 0 是正端（上），col 2 是正端（右）。
    /// 碰到軸的邊界時那一格就等於中心（不會超出範圍）。
    public static func ring(around v: StyleVector, x: StyleAxis, y: StyleAxis, scale: Double) -> [[StyleVector]] {
        [1, 0, -1].map { dy in
            [-1, 0, 1].map { dx in
                var n = v
                n[x] = v[x] + Double(dx) * x.step * scale
                n[y] = v[y] + Double(dy) * y.step * scale
                return n
            }
        }
    }

    /// 挑了周圍一格之後的下一個步伐：越挑越細，最細到原本的 30%。
    public static func nextScale(_ scale: Double) -> Double { max(scale * 0.7, 0.3) }

    /// 把風格疊在 `base` 上。中性向量回傳的就是 `base`。
    public static func apply(_ v: StyleVector, to base: Look) -> Look {
        var l = base
        l.basic.temperature += 0.4 * v.warmth
        l.basic.vibrance += 0.45 * v.vivid
        // 往淡走到底是黑白：飽和度在負端加速，正端只輕推（鮮豔度負責主要的濃）。
        let d = v.vivid
        let satPush: Double = d < 0 ? d * (0.25 + 0.75 * d * d) : 0.08 * d
        l.basic.saturation = max(l.basic.saturation + satPush, -1)

        if v.split > 0 {
            let h = v.palette.hues
            l.grading.shadows = blend(l.grading.shadows, hue: h.shadows, amount: 0.5 * v.split)
            l.grading.highlights = blend(l.grading.highlights, hue: h.highlights, amount: 0.4 * v.split)
        }
        l.texture.grain = min(l.texture.grain + 0.3 * v.grain, 1)

        if let curve = toneCurve(v) {
            l.curves.luma = compose(curve, after: l.curves.luma)
        }
        return l
    }

    /// 明暗、對比、褪色合成一條亮度曲線（顯示值 0–1）。三個都是 0 時沒有曲線。
    static func toneCurve(_ v: StyleVector) -> [CurvePoint]? {
        guard v.mood != 0 || v.contrast != 0 || v.fade != 0 else { return nil }
        let m = v.mood, c = v.contrast, f = v.fade
        let pts: [(Double, Double)] = [
            (0, 0.13 * f),
            (0.25, 0.25 + 0.07 * m - 0.07 * c + 0.05 * f),
            (0.5, 0.5 + 0.11 * m),
            (0.75, 0.75 + 0.06 * m + 0.06 * c - 0.01 * f),
            (1, 1 - 0.06 * f),
        ]
        var out: [CurvePoint] = []
        var top = 0.0
        for (x, y) in pts {
            top = max(top, min(max(y, 0), 1))
            out.append(CurvePoint(x: x, y: top))
        }
        return out
    }

    /// 先過 `base` 曲線，再過 `style` 曲線。`base` 空的就直接用 `style`。
    static func compose(_ style: [CurvePoint], after base: [CurvePoint]) -> [CurvePoint] {
        guard !base.isEmpty else { return style }
        let b = CurveTable.build(base), s = CurveTable.build(style)
        return stride(from: 0.0, through: 1.0, by: 0.125).map { x in
            CurvePoint(x: x, y: Double(s(b(Float(x)))))
        }
    }

    /// 色輪疊加：在色度平面上相加，保持色相連續。
    static func blend(_ w: GradingWheel, hue: Double, amount: Double) -> GradingWheel {
        let a0 = w.hue * .pi / 180, a1 = hue * .pi / 180
        let x = w.amount * cos(a0) + amount * cos(a1)
        let y = w.amount * sin(a0) + amount * sin(a1)
        var out = w
        out.amount = min((x * x + y * y).squareRoot(), 1)
        var deg = atan2(y, x) * 180 / .pi
        if deg < 0 { deg += 360 }
        out.hue = out.amount < 1e-9 ? w.hue : deg
        return out
    }

    /// 兩個向量差在哪幾個軸，給「動了什麼」的提示：(軸, 往正或負)。
    public static func changes(from a: StyleVector, to b: StyleVector) -> [(StyleAxis, Int)] {
        StyleAxis.allCases.compactMap { axis in
            let d = b[axis] - a[axis]
            return abs(d) < 1e-6 ? nil : (axis, d > 0 ? 1 : -1)
        }
    }
}
