import Testing
@testable import LooksEngine

struct StyleExplorerTests {
    @Test func neutralVectorKeepsTheLook() {
        var base = Look(name: "x")
        base.basic.vibrance = 0.2
        base.curves.luma = [CurvePoint(x: 0, y: 0.05), CurvePoint(x: 1, y: 1)]
        #expect(StyleExplorer.apply(.zero, to: base) == base)
    }

    @Test func directionsAreFarApartAndStayInRange() {
        let d = StyleExplorer.directions
        #expect(d.count == 8)
        #expect(Set(d.map(\.id)).count == d.count)
        for (i, a) in d.enumerated() {
            for axis in StyleAxis.allCases { #expect(axis.range.contains(a.vector[axis])) }
            for b in d[(i + 1)...] {
                let dist = StyleAxis.allCases.map { abs(a.vector[$0] - b.vector[$0]) }.reduce(0, +)
                #expect(dist >= 0.6, "\(a.name) 與 \(b.name) 太像")
            }
        }
    }

    /// 環形對照：中間是原本的，左右只動橫軸、上下只動直軸；邊界外夾住。
    @Test func ringMovesOnlyTheTwoAxes() {
        let v = StyleVector(warmth: 0.9, mood: 0.1, vivid: 0.3)
        let r = StyleExplorer.ring(around: v, x: .warmth, y: .mood, scale: 1)
        #expect(r[1][1] == v)
        #expect(r[1][0].warmth < v.warmth && r[1][0].mood == v.mood)
        #expect(r[1][2].warmth == 1)          // 0.9 + 0.4 夾到 1
        #expect(r[0][1].mood > v.mood && r[2][1].mood < v.mood)
        #expect(r[0][0].vivid == v.vivid)
        #expect(StyleExplorer.changes(from: v, to: r[0][0]).map(\.0) == [.warmth, .mood])
        #expect(StyleExplorer.nextScale(1) < 1 && StyleExplorer.nextScale(0.3) == 0.3)
    }

    @Test func styleNeverTouchesPhotoLight() {
        for d in StyleExplorer.directions {
            let l = StyleExplorer.apply(d.vector, to: .neutral)
            #expect(!l.hasLight, "\(d.name)")
            #expect(l.masks.isEmpty)
        }
        #expect(StyleExplorer.apply(StyleExplorer.directions.first { $0.id == "mono" }!.vector, to: .neutral).basic.saturation == -1)
    }

    /// 疊在已有曲線上：先過原本的曲線再過風格曲線。
    @Test func curveComposesOnTopOfBase() {
        var base = Look.neutral
        base.curves.luma = [CurvePoint(x: 0, y: 0.1), CurvePoint(x: 1, y: 1)]
        let l = StyleExplorer.apply(StyleVector(fade: 1), to: base)
        let start = l.curves.luma.first { $0.x == 0 }!.y
        // 原本 0 → 0.1，風格曲線在 0.1 附近約 0.13 + 一點：比 0.1 還高。
        #expect(start > 0.12)
    }

    @Test func splitAddsOnTheWheelWithoutJumping() {
        var w = GradingWheel()
        w.hue = 350; w.amount = 0.2
        let out = StyleExplorer.blend(w, hue: 10, amount: 0.2)
        #expect(out.hue < 5 || out.hue > 355)
        #expect(out.amount > 0.35)
    }
}
