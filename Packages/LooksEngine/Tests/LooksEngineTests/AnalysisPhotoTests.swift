import CoreImage
import Foundation
import Testing
@testable import LooksEngine

/// 色差：Oklab 距離 ×100。
private func chromaDeltaE(of gains: (r: Double, g: Double, b: Double), on gray: Float) -> Double {
    let o = Color.oklab(gray * Float(gains.r), gray * Float(gains.g), gray * Float(gains.b))
    return Double((o.a * o.a + o.b * o.b).squareRoot()) * 100
}

/// 測試用的色偏：以對數增益表示（temperature = ln(gR/gB)，tint = ln(√(gR·gB)/gG)）。
private func castGains(temperature: Double, tint: Double) -> (r: Double, g: Double, b: Double) {
    let a = tint / 3
    return (exp(temperature / 2 + a), exp(-2 * a), exp(-temperature / 2 + a))
}

private func appliedGains(_ c: Correction) -> (r: Double, g: Double, b: Double) {
    Correction.channelGains(temperature: c.whiteBalance.value.temperature, tint: c.whiteBalance.value.tint)
}

// B1：±洋紅、±綠 的色偏校正後，中性灰色差 ≤ 3。
@Test(arguments: [0.3, -0.3, 0.4, -0.4])
func tintCastIsCorrected(tint: Double) {
    let cast = castGains(temperature: 0, tint: tint)
    let image = Synthetic.gray(gains: cast)
    let analysis = PhotoAnalyzer(tuning: .standard, maskProvider: FixedMaskProvider())
        .analyze(image, metadata: dayMetadata)
    let before = chromaDeltaE(of: cast, on: 0.2)
    let after = chromaDeltaE(of: (cast.r * appliedGains(analysis.correction).r,
                                  cast.g * appliedGains(analysis.correction).g,
                                  cast.b * appliedGains(analysis.correction).b), on: 0.2)
    #expect(before > 3)
    #expect(after <= 3)
    #expect(after < before * 0.5)
}

// 藍↔黃軸只修一部分：夜景修得比白天少。
@Test func warmthCorrectionIsPartialAndSceneDependent() {
    let cast = castGains(temperature: 0.2, tint: 0)
    let image = Synthetic.gray(gains: cast)
    let provider = FixedMaskProvider()
    let day = PhotoAnalyzer(tuning: .standard, maskProvider: provider).analyze(image, metadata: dayMetadata)
    let night = PhotoAnalyzer(tuning: .standard, maskProvider: provider).analyze(image, metadata: nightMetadata)
    #expect(day.correction.whiteBalance.value.temperature < 0)
    #expect(abs(day.correction.whiteBalance.value.temperature) < 0.2 * 1.81)
    #expect(abs(day.correction.whiteBalance.value.temperature) > abs(night.correction.whiteBalance.value.temperature))
}

// B3（數值面）：夜景曝光修正 ≤ +0.3 EV。有無 EXIF 都成立。
@Test func nightIsNotBrightened() {
    for name in ["night", "night-no-metadata"] {
        let scene = syntheticScenes().first { $0.name == name }!
        let a = scene.analyze()
        #expect(a.correction.flags.contains(.night), "\(name)")
        #expect(a.correction.exposure.value <= 0.3, "\(name)")
    }
}

// 逆光：主體被救、全域曝光與白點不動（天空不變）。
@Test func backlitSubjectIsRescuedAndSkyUntouched() throws {
    let a = try #require(syntheticScenes().first { $0.name == "backlit" }).analyze()
    #expect(a.correction.foregroundRescue.value > 0)
    #expect(a.correction.exposure.value == 0)
    #expect(a.correction.whitePoint.value == 0)
    #expect(a.masks.subject != nil)
}

// 沒有主體遮罩（模擬器）的逆光：中央加權會把亮天空當主體，不准因此壓暗曝光。
@Test func unmaskedBacklitSceneIsNeverDarkened() {
    let image = Synthetic.subjectScene(background: 0.7, subject: 0.08, texture: 0.4)
    let a = PhotoAnalyzer(tuning: .standard, maskProvider: NoMaskProvider()).analyze(image, metadata: dayMetadata)
    #expect(a.correction.exposure.value >= 0)
}

@Test func silhouetteIsNotRescued() throws {
    let a = try #require(syntheticScenes().first { $0.name == "silhouette" }).analyze()
    #expect(a.correction.foregroundRescue.value == 0)
    #expect(a.correction.flags.contains(.silhouette))
    #expect(!a.correction.flags.contains(.backlit))
}

// B6：標記符合 expectations.json。
@Test func flagsMatchExpectations() throws {
    let expected = try loadExpectations()
    let scenes = syntheticScenes()
    #expect(Set(expected.keys) == Set(scenes.map(\.name)))
    for scene in scenes {
        let flags = scene.analyze().correction.flags.map(\.rawValue).sorted()
        #expect(flags == (expected[scene.name] ?? []).sorted(), "\(scene.name)")
    }
}

@Test func confidenceDropsWithFlags() throws {
    let scenes = syntheticScenes()
    let clean = try #require(scenes.first { $0.name == "day-neutral" }).analyze().correction
    let silhouette = try #require(scenes.first { $0.name == "silhouette" }).analyze().correction
    #expect(clean.confidence == 1)
    #expect(!clean.needsReview())
    #expect(silhouette.confidence < clean.confidence)
}

@Test func mixedLightIsFlaggedWhenBlocksDisagree() {
    let warm = castGains(temperature: 0.3, tint: 0)
    let cool = castGains(temperature: -0.3, tint: 0)
    let image = Synthetic.image { x, y in
        let g = x < Synthetic.width / 2 ? warm : cool
        let v = 0.1 + 0.3 * Float(y) / Float(Synthetic.height)
        return (v * Float(g.r), v * Float(g.g), v * Float(g.b))
    }
    var tuning = AnalysisTuning()
    tuning.mixedLightSpread = 0.4
    let a = PhotoAnalyzer(tuning: tuning, maskProvider: FixedMaskProvider()).analyze(image, metadata: dayMetadata)
    #expect(a.correction.flags.contains(.mixedLight))
}

@Test func standardTuningDoesNotFlagDaylightPlusShade() {
    // 實拍日照加陰影的區塊色偏差距到 1.27；標準門檻必須高於它，避免誤報把照片排進「要看」。
    #expect(AnalysisTuning.standard.mixedLightSpread >= 1.5)
    let warm = castGains(temperature: 0.2, tint: 0)
    let cool = castGains(temperature: -0.2, tint: 0)
    let image = Synthetic.image { x, y in
        let g = x < Synthetic.width / 2 ? warm : cool
        let v = 0.1 + 0.3 * Float(y) / Float(Synthetic.height)
        return (v * Float(g.r), v * Float(g.g), v * Float(g.b))
    }
    let a = PhotoAnalyzer(tuning: .standard, maskProvider: FixedMaskProvider()).analyze(image, metadata: dayMetadata)
    #expect(!a.correction.flags.contains(.mixedLight))
}

// 輸出規格：遮罩與原圖同尺寸；沒有可用遮罩時回傳 nil，不丟例外。
@Test func masksMatchImageExtentAndVisionFailureIsNil() throws {
    let scene = try #require(syntheticScenes().first { $0.name == "backlit" })
    let withMask = scene.analyze()
    #expect(withMask.masks.subject?.extent == scene.image.extent)

    let flat = Synthetic.gray(lo: 0.2, hi: 0.2)
    let real = PhotoAnalyzer().analyze(flat, metadata: dayMetadata)  // 真的 Vision：純色圖沒有前景
    #expect(real.masks.subject == nil)
    #expect(real.masks.faces.isEmpty)
}

@Test func neutralImageGetsNearNeutralCorrection() throws {
    let a = try #require(syntheticScenes().first { $0.name == "day-neutral" }).analyze()
    #expect(abs(a.correction.whiteBalance.value.temperature) < 0.05)
    #expect(abs(a.correction.whiteBalance.value.tint) < 0.05)
    #expect(abs(a.correction.exposure.value) < 0.7)
    #expect(a.features.oklabMean.count == 3 && a.features.oklabStd.count == 3)
}

// 遮罩方向：主體在畫面下半部，輸出的 CIImage 下方要亮、上方要暗。
@Test func subjectMaskKeepsImageOrientation() throws {
    let a = try #require(syntheticScenes().first { $0.name == "backlit" }).analyze()
    let mask = try #require(a.masks.subject)
    var px = [Float](repeating: 0, count: 4)
    func sample(_ x: CGFloat, _ y: CGFloat) -> Float {  // CI 座標：y 向上
        Thumbnail.context.render(mask, toBitmap: &px, rowBytes: 16,
                                 bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        return px[0]
    }
    #expect(sample(80, 10) > 0.9)    // 下方中央：主體
    #expect(sample(80, 110) < 0.1)   // 上方：背景
}

// 模糊：慢快門且畫面沒有任何銳利處才標；快快門、沒 EXIF、有銳利處都不標。
@Suite("模糊標記")
struct BlurFlagTests {
    /// 像素是漸層加小雜訊：沒有邊緣，等同晃糊後的畫面。
    private let smooth = Synthetic.gray(lo: 0.05, hi: 0.4)
    /// 大量硬邊（棋盤）：銳利。
    private let sharp = Synthetic.image { x, y in
        let v: Float = ((x / 4) + (y / 4)) % 2 == 0 ? 0.08 : 0.45
        return (v, v, v)
    }
    private func slow(_ t: Double) -> PhotoMetadata {
        PhotoMetadata(captureDate: dayMetadata.captureDate, iso: 800, exposureTime: t, brightnessValue: 3)
    }
    private func flags(_ image: CIImage, _ metadata: PhotoMetadata) -> [CorrectionFlag] {
        PhotoAnalyzer(tuning: .standard, maskProvider: FixedMaskProvider()).analyze(image, metadata: metadata).correction.flags
    }

    @Test func slowShutterAndNothingSharpIsBlurry() {
        #expect(flags(smooth, slow(1.0 / 15)).contains(.blurry))
    }

    @Test func fastShutterIsNeverBlurry() {
        #expect(!flags(smooth, slow(1.0 / 500)).contains(.blurry))
    }

    @Test func missingExifIsNeverBlurry() {
        #expect(!flags(smooth, PhotoMetadata()).contains(.blurry))
    }

    @Test func slowShutterWithSharpEdgesIsNotBlurry() {
        #expect(!flags(sharp, slow(1.0 / 15)).contains(.blurry))
    }

    @Test func blurryPhotoGoesToReviewList() {
        let a = PhotoAnalyzer(tuning: .standard, maskProvider: FixedMaskProvider())
            .analyze(smooth, metadata: slow(1.0 / 15))
        #expect(a.correction.needsReview())
        #expect(a.correction.flags.first == .blurry)
    }
}
