import Testing
@testable import LooksEngine

/// 亮部、暗部柔和收尾（`ColorCubeBaker.Tails`）。
@Suite("兩端收尾") struct TailsTests {
    typealias RGB = PipelineColor.RGB

    @Test func neutralNeverTriggers() {
        let tails = ColorCubeBaker.Tails({ $0 }, size: 33)
        #expect(tails.rolloff == nil && tails.toe == nil)
        // 只動中間調的明暗旋鈕：白、黑端點不動，不觸發。
        let knob = ColorCubeBaker.Tails(PixelOps.midtoneBrightness(1), size: 33)
        #expect(knob.rolloff == nil)
    }

    /// 曝光 +1：原本會把上半段灰階全切成 1（死白），收尾後仍嚴格遞增、白色剛好到 1、膝點以下不動。
    @Test func pushedHighlightsKeepGradation() throws {
        let f = PixelOps.exposure(ev: 1)
        let tails = ColorCubeBaker.Tails(f, size: 33)
        let rolloff = try #require(tails.rolloff)
        var previous: Float = 0
        for k in 1...100 {
            let x = Float(k) / 100
            let y = tails(f(RGB(repeating: x))).x
            #expect(y > previous, "灰階 \(x) 應比前一級亮")
            #expect(y <= 1.0001)
            previous = y
        }
        #expect(abs(tails(f(RGB(repeating: 1))).x - 1) < 0.002)
        #expect(rolloff(RGB(repeating: 0.5)) == RGB(repeating: 0.5))
    }

    /// 黑點大幅壓低：深灰原本全被切成 0（死黑），收尾後仍遞增、不為負，暗部收尾點以上不動。
    @Test func crushedShadowsKeepGradation() throws {
        let f = PixelOps.labOp(PixelOps.blacksLab(-1))
        let tails = ColorCubeBaker.Tails(f, size: 33)
        _ = try #require(tails.toe)
        var previous: Float = -1
        for k in 0...40 {
            let x = Float(k) / 400
            let y = tails(f(RGB(repeating: x))).x
            #expect(y >= 0)
            #expect(y > previous || (k == 0 && y >= 0))
            previous = y
        }
        let mid = f(RGB(repeating: 0.4))
        #expect(tails(mid) == mid)
    }

    /// 收尾等比縮三通道：顏色的比例（色相）不變。
    @Test func rolloffKeepsHue() throws {
        let rolloff = try #require(Rolloff(peak: 2))
        let c = RGB(1.4, 0.9, 0.5)
        let out = rolloff(c)
        #expect(abs(out.y / out.x - c.y / c.x) < 1e-5 && abs(out.z / out.x - c.z / c.x) < 1e-5)
        #expect(out.x < 1)
    }
}
