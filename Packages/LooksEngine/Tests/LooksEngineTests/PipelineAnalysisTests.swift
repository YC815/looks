import CoreImage
import Foundation
import Testing
@testable import LooksEngine

@Test func histogramCountsEveryPixelOncePerChannel() {
    let image = patchImage([(0, 0, 0), (255, 255, 255), (128, 64, 200)], size: 16)
    let h = PipelineAnalysis.histogram(of: image)
    #expect(h.red.reduce(0, +) == 16 * 48 && h.luma.reduce(0, +) == 16 * 48)
    #expect(h.red[0] == 256 && h.red[255] == 256 && h.red[128] == 256)
    #expect(h.blue[200] == 256 && h.green[64] == 256)
}

@Test func clippingOverlayMarksBlownAndCrushed() {
    let image = patchImage([(255, 200, 200), (0, 0, 0), (128, 128, 128), (3, 3, 255)])
    let overlay = PipelineAnalysis.clippingOverlay(of: image)
    #expect(overlay.extent == image.extent)
    let px = floatPixels(overlay)
    func at(_ k: Int) -> [Float] { let i = (8 * 64 + k * 16 + 8) * 4; return Array(px[i..<(i + 4)]) }
    #expect(at(0)[0] > 0.9 && at(0)[3] > 0.9, "過曝紅")
    #expect(at(1)[2] > 0.9 && at(1)[3] > 0.9, "死黑藍")
    #expect(at(2)[3] == 0)
    #expect(at(3)[0] > 0.9 && at(3)[3] > 0.9, "任一通道過曝就標記")
}

@Test func bandWeightsFormPartitionAndFollowHue() {
    for h in stride(from: 0.0, to: 360, by: 3.7) {
        let w = PixelOps.bandWeights(hue: Float(h))
        #expect(abs(w.sum() - 1) < 1e-5)
        #expect(w.min() >= 0)
    }
    let image = patchImage([(25, 80, 230), (230, 30, 30), (128, 128, 128)])
    let map = PipelineAnalysis.weightMap(band: .blue, in: image)
    let px = floatPixels(map)
    func w(_ k: Int) -> Float { px[(8 * 48 + k * 16 + 8) * 4] }
    #expect(w(0) > 0.8)
    #expect(w(1) < 0.01)
    #expect(w(2) < 0.01, "低彩度權重趨近 0")
}

@Test func zoneWeightsSelectLuminanceRange() {
    let image = patchImage([(20, 20, 20), (128, 128, 128), (240, 240, 240)])
    func weights(_ z: PipelineZone) -> [Float] {
        let px = floatPixels(PipelineAnalysis.weightMap(zone: z, in: image))
        return (0..<3).map { px[(8 * 48 + $0 * 16 + 8) * 4] }
    }
    let s = weights(.shadows), m = weights(.midtones), h = weights(.highlights)
    #expect(s[0] > 0.9 && s[2] < 0.01)
    #expect(m[1] > 0.5 && m[0] < 0.05 && m[2] < 0.05)
    #expect(h[2] > 0.9 && h[0] < 0.01)
}

@Test func maskWeightMapFollowsSubjectMask() {
    let (image, subject, _) = backlitScene(64)
    var adj = MaskAdjustment(kind: .subject)
    adj.exposure = 1
    let map = PipelineAnalysis.weightMap(mask: adj, extent: image.extent, masks: MaskSet(subject: subject))
    let px = floatPixels(map!)
    #expect(px[(38 * 64 + 32) * 4] > 0.9 && px[(60 * 64 + 2) * 4] < 0.1)
    adj.kind = .sky
    #expect(PipelineAnalysis.weightMap(mask: adj, extent: image.extent, masks: MaskSet(subject: subject)) == nil)
}

@Test func labSamplesAreBoundedDeterministicAndInRange() {
    let image = gradientImage(128)
    let a = PipelineAnalysis.labSamples(in: image, luminance: 0.3...0.6, count: 2000)
    let b = PipelineAnalysis.labSamples(in: image, luminance: 0.3...0.6, count: 2000)
    #expect(a.count == 2000 && a == b)
    let none = PipelineAnalysis.labSamples(in: image, luminance: 2...3)
    #expect(none.isEmpty)
    let tiny = PipelineAnalysis.labSamples(in: patchImage([(100, 100, 100)], size: 4), luminance: 0...1)
    #expect(tiny.count == 16)
}

@Test func guidedFilterKeepsEdgesAndSmoothsNoise() {
    let w = 64, h = 64
    var guide = [Float](repeating: 0, count: w * h)
    var g = SeededGenerator(state: 3)
    for y in 0..<h { for x in 0..<w { guide[y * w + x] = (x < w / 2 ? 0.2 : 0.8) + Float.random(in: -0.02...0.02, using: &g) } }
    let out = Filters.guided(guide: guide, src: guide, w, h, radius: 4, eps: 0.01)
    #expect(abs(out[10 * w + 5] - 0.2) < 0.03 && abs(out[10 * w + 58] - 0.8) < 0.03)
    #expect(abs(out[10 * w + 30] - 0.2) < 0.05, "邊緣前不被抹平")
    #expect(abs(out[10 * w + 34] - 0.8) < 0.05, "邊緣後不被抹平")
    let box = Filters.box([Float](repeating: 1, count: 25), 5, 5, 1)
    #expect(box.allSatisfy { abs($0 - 1) < 1e-6 })
}
