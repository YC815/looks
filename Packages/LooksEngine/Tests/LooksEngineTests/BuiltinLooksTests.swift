import CoreImage
import Foundation
import Testing
@testable import LooksEngine

private let expectedNames = ["清透", "林蔭", "藍調", "霧面", "暮色", "墨影"]

/// 固定不變的 id。改了會讓使用者的庫與批次工作階段找不到內建 Look。
private let expectedIDs = (1...6).map { UUID(uuidString: "4C00C5E0-0000-4000-8000-00000000000\($0)")! }

@Suite("內建 Look")
struct BuiltinLooksTests {
    @Test func sixLooksLoadInFixedOrder() {
        let all = BuiltinLooks.all
        #expect(all.map(\.name) == expectedNames)
        #expect(all.map(\.id) == expectedIDs)
        #expect(BuiltinLooks.look(id: expectedIDs[0])?.name == "清透")
    }

    @Test func inkStaysMonochromeAtLowStrength() {
        let ink = BuiltinLooks.all.last!
        let chart: [Patch] = [(224, 172, 140), (110, 160, 235), (60, 110, 50), (200, 40, 40), (235, 200, 40)]
        func chroma(_ s: Double) -> Int {
            var plain = ink
            plain.texture = Texture()
            let out = Renderer().render(patchImage(chart), correction: .neutral, look: plain,
                                        application: LookApplication(strength: s), delta: nil)
            return patchColors(out, count: chart.count).map { $0.max()! - $0.min()! }.max()!
        }
        #expect(chroma(1) <= 40)
        #expect(chroma(0.4) <= 20, "墨影 40% 仍應接近黑白")
    }

    @Test func partialDesaturationStaysContinuousAndLinearInStrength() {
        #expect(Look.scaledSaturation(-0.5, strength: 0.4) == -0.2)
        #expect(Look.scaledSaturation(0.5, strength: 0) == 0)
        #expect(Look.scaledSaturation(-1, strength: 0) == -1)
        #expect(Look.scaledSaturation(-0.7, strength: 1) == -0.7)
        var prev = Look.scaledSaturation(-0.8, strength: 0.4)
        for i in 1...200 {
            let v = Look.scaledSaturation(-0.8 - Double(i) * 0.001, strength: 0.4)
            #expect(abs(v - prev) < 0.01)
            prev = v
        }
    }

    @Test func namesAreUniqueAndShort() {
        let names = BuiltinLooks.all.map(\.name)
        #expect(Set(names).count == names.count)
        #expect(names.allSatisfy { (2...3).contains($0.count) })
    }

    @Test func noBaseLUTAndNoMasks() {
        for look in BuiltinLooks.all {
            #expect(look.baseLUT == nil, "\(look.name)")
            #expect(look.masks.isEmpty, "\(look.name)")
        }
    }

    @Test func allParametersAreInRange() {
        for look in BuiltinLooks.all {
            let b = look.basic
            for v in [b.exposure, b.contrast, b.highlights, b.shadows, b.whites, b.blacks,
                      b.temperature, b.tint, b.vibrance, b.saturation] {
                #expect((-1.0...1.0).contains(v), "\(look.name) basic \(v)")
            }
            let c = look.curves
            for points in [c.luma, c.red, c.green, c.blue] {
                #expect(points.map(\.x) == points.map(\.x).sorted(), "\(look.name) 曲線 x 要遞增")
                #expect(points.allSatisfy { (0.0...1.0).contains($0.x) && (0.0...1.0).contains($0.y) })
            }
            let m = look.mixer
            for band in [m.red, m.orange, m.yellow, m.green, m.aqua, m.blue, m.purple, m.magenta] {
                #expect([band.hue, band.saturation, band.luminance].allSatisfy { (-1.0...1.0).contains($0) },
                        "\(look.name) 混色器")
            }
            let g = look.grading
            for w in [g.shadows, g.midtones, g.highlights] {
                #expect((0.0...360.0).contains(w.hue) && (0.0...1.0).contains(w.amount)
                        && (-1.0...1.0).contains(w.luminance), "\(look.name) 色環")
            }
            #expect((-1.0...1.0).contains(g.balance))
            let t = look.texture
            #expect((0.0...1.0).contains(t.grain) && (-1.0...1.0).contains(t.vignette)
                    && (-1.0...1.0).contains(t.clarity) && (-1.0...1.0).contains(t.dehaze), "\(look.name) 質感")
        }
    }

    @Test func eachLookSurvivesJSONRoundTrip() throws {
        for look in BuiltinLooks.all {
            #expect(try LookFile.decode(LookFile.encode(look)) == look)
        }
    }

    @Test func looksAreVisiblyDifferentFromEachOther() {
        let results = BuiltinLooks.all.map { render($0, chart: syntheticChart) }
        for i in results.indices {
            for j in results.indices where j > i {
                let diff = zip(results[i], results[j]).map { maxDiff($0, $1) }.max() ?? 0
                #expect(diff >= 20, "\(expectedNames[i]) 與 \(expectedNames[j]) 差太少")
            }
        }
    }

    /// 黑白 Look 輸出每個色塊必須接近無彩色（色環只有極小的調色）。
    @Test func inkLookStaysNearNeutral() {
        let ink = render(BuiltinLooks.all[5], chart: syntheticChart)
        for rgb in ink { #expect(max(rgb[0], rgb[1], rgb[2]) - min(rgb[0], rgb[1], rgb[2]) <= 12, "\(rgb)") }
    }

    /// 從黑到白的灰階，套每個 Look 後各級的 Oklab 彩度上限。清透與霧面必須接近中性；有分色調的 Look 給含蓄的上限。
    /// 上限 = 實測最大值加一點餘裕（8-bit 量化本身會帶 0.002 左右）。
    @Test func grayRampStaysNearNeutral() {
        let caps: [String: Float] = ["清透": 0.006, "林蔭": 0.04, "藍調": 0.06, "霧面": 0.03, "暮色": 0.065, "墨影": 0.01]
        let ramp: [Patch] = stride(from: 0, through: 255, by: 15).map { (UInt8($0), UInt8($0), UInt8($0)) }
        for look in BuiltinLooks.all {
            let worst = render(look, chart: ramp).map(oklabChroma).max() ?? 0
            #expect(worst <= caps[look.name]!, "\(look.name) 灰階最大彩度 \(worst)")
        }
    }

    /// 近中性的深色（黑輪胎、柏油：帶一點點藍或黃的暗灰）：清透與霧面不該把那點色放大。
    @Test func nearNeutralDarksAreNotAmplifiedByCleanLooks() {
        let darks: [Patch] = [(36, 38, 44), (28, 30, 36), (48, 50, 56), (60, 58, 52), (40, 42, 50), (70, 74, 82), (24, 26, 32)]
        for name in ["清透", "霧面"] {
            let look = BuiltinLooks.all.first { $0.name == name }!
            let before = render(.neutral, chart: darks).map(oklabChroma)
            let after = render(look, chart: darks).map(oklabChroma)
            for (k, (b, a)) in zip(before, after).enumerated() {
                #expect(a <= b * 1.25 + 0.004, "\(name) 暗灰 \(darks[k])：彩度 \(b) → \(a)")
            }
        }
    }

    /// 回歸（獨立測試：清透把輪胎邊緣、前叉的淡藍染成明顯藍紫）：有一點藍、但不算中性的深色，
    /// 鮮豔度與混色器藍色帶不能把彩度放大超過暗處天花板（`darkChromaLimited`）。
    @Test func slightlyBlueDarkEdgesAreNotTurnedPurple() {
        let edges: [Patch] = [(30, 34, 52), (38, 44, 66), (44, 50, 76), (26, 30, 48), (34, 36, 58)]
        let before = render(.neutral, chart: edges).map(oklabChroma)
        let clean = BuiltinLooks.all.first { $0.name == "清透" }!
        let after = render(clean, chart: edges).map(oklabChroma)
        for (k, (b, a)) in zip(before, after).enumerated() {
            #expect(a <= b * 1.25 + 0.002, "清透 暗藍邊緣 \(edges[k])：彩度 \(b) → \(a)")
        }
    }

    /// 暗處天花板本身：減彩度不受限、亮處不限、原本就高的不被壓低。
    @Test func darkChromaLimitIsOnlyAnUpperBoundForBoostedDarks() {
        #expect(PixelOps.darkChromaLimited(new: 0.2, old: 0.05, lightness: 0.3) < 0.065)
        #expect(PixelOps.darkChromaLimited(new: 0.2, old: 0.05, lightness: 0.8) == 0.2)
        #expect(PixelOps.darkChromaLimited(new: 0.2, old: 0.06, lightness: 0.25) <= 0.06 + 1e-6)
        #expect(PixelOps.darkChromaLimited(new: 0.4, old: 0.25, lightness: 0.25) == 0.4, "深而飽和的顏色是內容，照常放大")
        // 連套三次（鮮豔度、混色器、再一次）也不會連乘：IMG_1087 的輪框（L 0.4、彩度 0.05）曾被放大 1.39 倍變成飽和藍。
        let thrice = (0..<3).reduce(Float(0.05)) { c, _ in PixelOps.darkChromaLimited(new: c * 1.3, old: c, lightness: 0.4) }
        #expect(thrice <= 0.05 + 1e-6)
        #expect(PixelOps.darkChromaLimited(new: 0.01, old: 0.05, lightness: 0.2) == 0.01)
    }

    /// 黃金圖：程式產生的色卡，每個 Look 套 100% 後的色塊中心值與 Fixtures 比對。
    /// 質感（顆粒、暗角）依空間與隨機，另外不入黃金圖。重新產生：`UPDATE_GOLDEN=1 swift test --filter golden`。
    @Test func goldenChartMatchesFixture() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/builtin-looks-golden.json")
        var actual: [String: [[Int]]] = [:]
        for look in BuiltinLooks.all { actual[look.id.uuidString] = render(look, chart: syntheticChart) }
        if ProcessInfo.processInfo.environment["UPDATE_GOLDEN"] != nil {
            let data = try JSONEncoder.sorted.encode(actual)
            try data.write(to: url)
            return
        }
        let expected = try JSONDecoder().decode([String: [[Int]]].self, from: Data(contentsOf: url))
        #expect(Set(expected.keys) == Set(actual.keys))
        for (id, colors) in actual {
            let name = BuiltinLooks.all.first { $0.id.uuidString == id }?.name ?? id
            let ref = expected[id] ?? []
            #expect(ref.count == colors.count, "\(name)")
            for (k, (a, e)) in zip(colors, ref).enumerated() {
                #expect(maxDiff(a, e) <= 3, "\(name) 色塊 \(k)：實際 \(a) 預期 \(e)")
            }
        }
    }
}

private func oklabChroma(_ rgb: [Int]) -> Float {
    let lab = PipelineColor.toOklab(PipelineColor.decode(PipelineColor.RGB(rgb.map { Float($0) / 255 })))
    return hypotf(lab.y, lab.z)
}

private extension JSONEncoder {
    static var sorted: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
    /// 回歸（獨立測試：藍調的淺藍車衣變電光藍）：已經有色的淺藍不該被鮮豔度、混色器放大成螢光，
    /// 彩度放大受 `PixelOps.chromaCeiling` 限制。上限 = 原彩度 × 1.45（實測修後約 1.4 倍；修前這類像素約 1.6–1.7 倍）。
    @Test func paleBlueClothingIsNotTurnedElectric() {
        let shirts: [Patch] = [(150, 170, 235), (140, 160, 215), (165, 180, 225), (120, 150, 215)]
        let before = render(.neutral, chart: shirts).map(oklabChroma)
        for name in ["清透", "藍調"] {
            let look = BuiltinLooks.all.first { $0.name == name }!
            var flat = look
            flat.grading = ColorGrading()
            let after = render(flat, chart: shirts).map(oklabChroma)
            for (k, (b, a)) in zip(before, after).enumerated() {
                #expect(a <= b * 1.45, "\(name) 淺藍 \(shirts[k])：彩度 \(b) → \(a)")
            }
        }
    }

    /// 回歸（獨立測試：林蔭整批偏暗、人與車近剪影）：中暗主體比修前的參數（曝光 −0.2、陰影 −0.1、黑點 −0.2、
    /// 曲線 0.22／0.52／0.82）亮，每個色塊的編碼值平均至少高 6。
    @Test func forestKeepsDarkSubjectsReadable() {
        let forest = BuiltinLooks.all.first { $0.name == "林蔭" }!
        var old = forest
        old.basic.exposure = -0.2; old.basic.shadows = -0.1; old.basic.blacks = -0.2
        old.curves.luma = [CurvePoint(x: 0.3, y: 0.22), CurvePoint(x: 0.6, y: 0.52), CurvePoint(x: 0.85, y: 0.82)]
        let subjects: [Patch] = [(64, 64, 68), (80, 78, 76), (96, 96, 100), (120, 100, 90)]
        let now = render(forest, chart: subjects), before = render(old, chart: subjects)
        for (k, (n, o)) in zip(now, before).enumerated() {
            #expect(n.reduce(0, +) >= o.reduce(0, +) + 18, "林蔭 主體 \(subjects[k])：\(o) → \(n)")
        }
    }

    @Test func chromaCeilingOnlyLimitsBoostsOfAlreadyColorfulPixels() {
        // 中性值與減彩度不動
        for c: Float in [0, 0.03, 0.1, 0.2] {
            #expect(PixelOps.chromaCeiling(new: c, old: c) == c)
            #expect(PixelOps.chromaCeiling(new: c * 0.5, old: c) == c * 0.5)
        }
        // 低彩度的放大不受影響
        #expect(PixelOps.chromaCeiling(new: 0.06, old: 0.04) == 0.06)
        // 放大後不低於原值、不高於放大值，且對 new 單調
        var prev: Float = 0
        for i in 50...300 {
            let new = Float(i) * 0.001
            let out = PixelOps.chromaCeiling(new: new, old: 0.05)
            #expect(out >= 0.05 - 1e-6 && out <= max(new, 0.05) + 1e-6)
            #expect(out >= prev - 1e-6)
            prev = out
        }
        // 已經高彩度的像素放大 1.6 倍，實際增幅比 1.6 倍小得多
        #expect(PixelOps.chromaCeiling(new: 0.08 * 1.6, old: 0.08) < 0.08 * 1.35)
    }

}

/// 24 個色塊（Display P3 編碼的 8-bit）：8 階灰、3 個膚色、天空、雲影、樹葉 3 種、路面黃線、紅車架、藍衣、青、紫、洋紅、夕陽橘、水泥牆。
private let syntheticChart: [Patch] = [
    (0, 0, 0), (32, 32, 32), (64, 64, 64), (96, 96, 96), (128, 128, 128), (160, 160, 160), (200, 200, 200), (245, 245, 245),
    (224, 172, 140), (190, 130, 100), (120, 80, 60),
    (110, 160, 235), (150, 175, 205),
    (60, 110, 50), (110, 150, 60), (30, 60, 40),
    (235, 200, 40), (200, 40, 40), (50, 90, 190),
    (60, 170, 175), (140, 90, 170), (200, 70, 150), (240, 150, 70), (130, 125, 110),
]

/// 質感歸零後套 100% 渲染，回傳每個色塊中心的 RGB。
private func render(_ look: Look, chart: [Patch]) -> [[Int]] {
    var plain = look
    plain.texture = Texture()
    let image = patchImage(chart)
    let out = Renderer().render(image, correction: .neutral, look: plain, application: LookApplication(), delta: nil)
    return patchColors(out, count: chart.count)
}
