import CoreImage
import Foundation
import Testing
@testable import LooksEngine

private func render(_ image: CIImage, correction: Correction = .neutral) -> CIImage {
    Renderer().render(image, correction: correction, look: .neutral, application: LookApplication(), delta: nil)
}

/// 第一段的光線（亮部、陰影、白、黑）與遮罩。
@Suite("第一段光線") struct ToneCorrectionTests {
    /// 舊版存檔沒有 tone、masks：讀成中性，其他欄位照舊。
    @Test func oldCorrectionDecodesAsNeutralTone() throws {
        let json = #"{"whiteBalance":{"value":{"temperature":0.1,"tint":0},"isEnabled":true},"exposure":{"value":0.3,"isEnabled":true},"blackPoint":{"value":0,"isEnabled":true},"whitePoint":{"value":0,"isEnabled":true},"foregroundRescue":{"value":0,"isEnabled":true},"confidence":0.9,"flags":["night"]}"#
        let c = try JSONDecoder().decode(Correction.self, from: Data(json.utf8))
        #expect(c.tone.value.isNeutral && c.tone.isEnabled && c.masks.isEmpty)
        #expect(c.exposure.value == 0.3 && c.flags == [.night])
        let again = try JSONDecoder().decode(Correction.self, from: JSONEncoder().encode(c))
        #expect(again == c)
    }

    /// 範圍內不動；暗部太深才提陰影、亮部太滿才壓亮部。
    @Test func autoToneOnlyActsOutsideTheRange() {
        let analyzer = PhotoAnalyzer()
        let mid = [Float](repeating: 0.18, count: 1000) + (0..<1000).map { Float($0) / 1000 * 0.6 + 0.02 }
        #expect(analyzer.tone(mid, ev: 0, remap: (0, 0)).isNeutral)
        let deep = [Float](repeating: 0.00001, count: 100) + [Float](repeating: 0.2, count: 900)
        #expect(analyzer.tone(deep, ev: 0, remap: (0, 0)).shadows > 0)
        let full = [Float](repeating: 0.95, count: 100) + [Float](repeating: 0.2, count: 900)
        #expect(analyzer.tone(full, ev: 0, remap: (0, 0)).highlights < 0)
    }

    /// 第一段的光線與遮罩真的進到管線；關掉這一步就不作用。
    @Test func toneAndMasksRender() {
        let image = patchImage([(30, 30, 30), (128, 128, 128), (240, 240, 240)])
        var c = Correction.neutral
        c.tone.value = ToneAdjust(shadows: 0.5)
        let lifted = patchColors(render(image, correction: c), count: 3)
        let base = patchColors(render(image), count: 3)
        #expect(lifted[0][0] > base[0][0])
        c.tone.isEnabled = false
        #expect(patchColors(render(image, correction: c), count: 3) == base)
        var m = Correction.neutral
        var radial = MaskAdjustment(kind: .radial)
        radial.exposure = 0.5
        m.masks = [radial]
        let masked = patchColors(render(image, correction: m), count: 3)
        #expect(masked[1][0] > base[1][0])
    }
}
