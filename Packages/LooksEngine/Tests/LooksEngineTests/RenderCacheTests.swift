import CoreImage
import Foundation
import Testing
import simd
@testable import LooksEngine

private func richLook() -> Look {
    var look = Look(name: "快取測試")
    look.basic.exposure = 0.2; look.basic.contrast = 0.3; look.basic.vibrance = 0.4; look.basic.saturation = 0.1
    look.basic.highlights = -0.3; look.basic.shadows = 0.3; look.basic.blacks = -0.1
    look.curves.luma = [CurvePoint(x: 0.25, y: 0.2), CurvePoint(x: 0.8, y: 0.86)]
    look.mixer.orange.hue = 0.3; look.mixer.blue.saturation = -0.3
    look.grading.shadows.hue = 230; look.grading.shadows.amount = 0.4
    look.texture.clarity = 0.4; look.texture.dehaze = 0.3; look.texture.vignette = 0.2
    return look
}

private func maxDiff(_ a: CIImage, _ b: CIImage) -> Int {
    zip(bitmap(a).bytes, bitmap(b).bytes).map { abs(Int($0) - Int($1)) }.max() ?? 0
}

@Test func cachedRenderEqualsUncachedAndSurvivesParameterChanges() {
    let image = gradientImage(96)
    let renderer = Renderer()
    let cache = RenderCache()
    var look = richLook()
    for contrast in [0.3, 0.5, 0.1] {
        look.basic.contrast = contrast
        let cached = renderer.render(image, correction: .neutral, look: look, application: LookApplication(),
                                     delta: nil, cache: cache)
        let plain = renderer.render(image, correction: .neutral, look: look, application: LookApplication(), delta: nil)
        #expect(maxDiff(cached, plain) == 0)
    }
    // 只改下游參數（清晰度）：上游的查色表與亮部／陰影欄位必須取自快取，結果仍與不用快取相同。
    let before = cache.stats
    look.texture.clarity = 0.7
    let cached = renderer.render(image, correction: .neutral, look: look, application: LookApplication(),
                                 delta: nil, cache: cache)
    let plain = renderer.render(image, correction: .neutral, look: look, application: LookApplication(), delta: nil)
    #expect(maxDiff(cached, plain) == 0)
    #expect(cache.stats.hits > before.hits)
}

@Test func cacheNeverReturnsAStaleResultForChangedUpstream() {
    let image = gradientImage(96)
    let renderer = Renderer()
    let cache = RenderCache(capacity: 8)
    let look = richLook()
    var a = look
    a.basic.exposure = 0.6   // 在亮部／陰影之前：欄位必須重算
    for l in [look, a, look] {
        let cached = renderer.render(image, correction: .neutral, look: l, application: LookApplication(),
                                     delta: nil, cache: cache)
        let plain = renderer.render(image, correction: .neutral, look: l, application: LookApplication(), delta: nil)
        #expect(maxDiff(cached, plain) == 0)
    }
}

@Test func fusedLabChainMatchesPlainComposition() {
    let plan = RenderPlan(correction: .neutral, look: richLook(), application: LookApplication(), delta: nil)
    let plain = PixelOps.compose(plan.allPixelOps)
    let fused = plan.fusedPixelOp
    var g = SeededGenerator(state: 11)
    var worst: Float = 0
    for _ in 0..<5000 {
        let c = PipelineColor.RGB(.random(in: 0...1, using: &g), .random(in: 0...1, using: &g), .random(in: 0...1, using: &g))
        worst = max(worst, simd_length(plain(c) - fused(c)))
    }
    #expect(worst < 1e-3)
}

@Test func interactiveQualityStaysCloseToFullQuality() {
    let image = gradientImage(160)
    let look = richLook()
    let full = Renderer(lutSize: 33).render(image, correction: .neutral, look: look, application: LookApplication(), delta: nil)
    let draft = Renderer(lutSize: 25, fieldEdge: 96).render(image, correction: .neutral, look: look,
                                                            application: LookApplication(), delta: nil)
    let a = bitmap(full).bytes, b = bitmap(draft).bytes
    let mean = Double(zip(a, b).map { abs(Int($0) - Int($1)) }.reduce(0, +)) / Double(a.count)
    #expect(mean < 2)
}

@Test func draftRenderReusesTheLastExactTextureFields() {
    let image = gradientImage(160)
    var look = richLook()
    let cache = RenderCache()
    let exact = Renderer(lutSize: 33)
    let draft = Renderer(lutSize: 25, fieldEdge: 96, reuseExactFields: true)
    _ = exact.render(image, correction: .neutral, look: look, application: LookApplication(), delta: nil, cache: cache)
    look.basic.contrast = 0.45   // 拖動中：上游改了
    let before = cache.stats
    let frame = draft.render(image, correction: .neutral, look: look, application: LookApplication(), delta: nil, cache: cache)
    // 質感欄位沿用：清晰度、去霧不再取樣與重算。只有亮部／陰影在草稿欄位尺寸算一次（取樣、底圖共 2 筆未命中）。
    #expect(cache.stats.misses - before.misses <= 2)
    let truth = exact.render(image, correction: .neutral, look: look, application: LookApplication(), delta: nil)
    let a = bitmap(frame).bytes, b = bitmap(truth).bytes
    let mean = Double(zip(a, b).map { abs(Int($0) - Int($1)) }.reduce(0, +)) / Double(a.count)
    #expect(mean < 3)
}

/// 回歸：快取裡存「沒有」（救前景判定不成立時是 nil）不能和「沒有這一筆」混淆，否則有遮罩的逆光照片第一次渲染就少了救前景。
@Test func cachedRenderWithRescueEqualsUncached() {
    let scene = backlitScene()
    var correction = Correction.neutral
    correction.foregroundRescue = CorrectionStep(1.0)
    let masks = MaskSet(subject: scene.subject, sky: scene.sky)
    let look = richLook()
    let renderer = Renderer()
    let plain = renderer.render(scene.image, correction: correction, look: look, application: LookApplication(),
                                delta: nil, masks: masks)
    let cache = RenderCache()
    for _ in 0..<2 {
        let cached = renderer.render(scene.image, correction: correction, look: look, application: LookApplication(),
                                     delta: nil, masks: masks, cache: cache)
        #expect(maxDiff(cached, plain) == 0)
    }
}
