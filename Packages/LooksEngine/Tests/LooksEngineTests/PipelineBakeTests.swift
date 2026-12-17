import CoreImage
import Foundation
import Testing
import simd
@testable import LooksEngine

private func bakeLook() -> Look {
    var look = Look(name: "烘焙測試")
    look.basic.exposure = 0.3; look.basic.contrast = 0.25; look.basic.vibrance = 0.4
    look.basic.saturation = 0.1; look.basic.temperature = 0.2; look.basic.whites = 0.3; look.basic.blacks = -0.2
    look.curves.luma = [CurvePoint(x: 0.25, y: 0.2), CurvePoint(x: 0.8, y: 0.86)]
    look.curves.blue = [CurvePoint(x: 0.5, y: 0.45)]
    look.mixer.orange.hue = 0.3; look.mixer.blue.saturation = -0.3; look.mixer.green.luminance = 0.2
    look.grading.shadows.hue = 230; look.grading.shadows.amount = 0.4
    look.grading.highlights.hue = 55; look.grading.highlights.amount = 0.3
    return look
}

/// Oklab 距離 × 100（約等於 ΔE）。
private func deltaE(_ a: PipelineColor.RGB, _ b: PipelineColor.RGB) -> Float {
    simd_length(PipelineColor.toOklab(a) - PipelineColor.toOklab(b)) * 100
}

private func sampleLUT(_ lut: CubeLUT, _ linear: PipelineColor.RGB) -> PipelineColor.RGB {
    PipelineColor.decode(lut.sample(simd_clamp(PipelineColor.encode(linear), .zero, PipelineColor.RGB(repeating: 1))))
}

@Test func bakerMatchesStageByStageEvaluation() {
    let look = bakeLook()
    var correction = Correction.neutral
    correction.exposure = CorrectionStep(0.2)
    correction.whiteBalance = CorrectionStep(WhiteBalance(temperature: 0.1, tint: -0.05))
    let application = LookApplication(strength: 0.8, warmth: 0.2, brightness: 0.3)
    let lut = LookLUTBaker.bake(correction: correction, look: look, application: application, size: 33)
    #expect(lut.size == 33 && lut.data.count == 33 * 33 * 33 * 3)
    let plan = RenderPlan(correction: correction, look: look, application: application, delta: nil)
    let direct = PixelOps.compose(plan.allPixelOps)
    // 烘焙時兩端改成柔和收尾（`Tails`），逐段計算也要套同一個收尾才可比。
    let tails = ColorCubeBaker.Tails(direct, size: 33)
    var g = SeededGenerator(state: 5)
    var errors: [Float] = []
    for _ in 0..<3000 {
        let c = PipelineColor.decode(PipelineColor.RGB(.random(in: 0...1, using: &g), .random(in: 0...1, using: &g),
                                                       .random(in: 0...1, using: &g)))
        let expected = PipelineColor.decode(PipelineColor.encode(tails(direct(c))).clamped01())
        errors.append(deltaE(expected, sampleLUT(lut, c)))
    }
    errors.sort()
    let mean = errors.reduce(0, +) / Float(errors.count)
    print("bake ΔE mean \(mean) p99 \(errors[errors.count * 99 / 100]) max \(errors.last!)")
    #expect(mean < 0.2)
    #expect(errors[errors.count * 99 / 100] < 1.0)
}

@Test func bakedLUTAppliedByCoreImageMatchesRenderer() {
    let look = bakeLook()
    let image = gradientImage()
    let rendered = bitmap(Renderer().render(image, correction: .neutral, look: look,
                                            application: LookApplication(), delta: nil)).bytes
    let lut = LookLUTBaker.bake(look: look, size: 33)
    var rgba = [Float]()
    for i in stride(from: 0, to: lut.data.count, by: 3) { rgba += [lut.data[i], lut.data[i + 1], lut.data[i + 2], 1] }
    let viaLUT = image.applyingFilter("CIColorCubeWithColorSpace", parameters: [
        "inputCubeDimension": 33,
        "inputCubeData": rgba.withUnsafeBufferPointer { Data(buffer: $0) },
        "inputColorSpace": p3Space,
    ])
    let baked = bitmap(viaLUT).bytes
    #expect(zip(rendered, baked).map { abs(Int($0) - Int($1)) }.max()! <= 1)
}

@Test func bakedLUTIsIdentityForNeutralLook() {
    let lut = LookLUTBaker.bake(look: .neutral, size: 17)
    var worst: Float = 0
    for b in 0..<17 { for gg in 0..<17 { for r in 0..<17 {
        let i = ((b * 17 + gg) * 17 + r) * 3
        let want = [Float(r), Float(gg), Float(b)].map { $0 / 16 }
        worst = max(worst, abs(lut.data[i] - want[0]), abs(lut.data[i + 1] - want[1]), abs(lut.data[i + 2] - want[2]))
    } } }
    #expect(worst < 0.002)
}

extension SIMD3 where Scalar == Float {
    fileprivate func clamped01() -> SIMD3<Float> { simd_clamp(self, .zero, SIMD3(repeating: 1)) }
}
