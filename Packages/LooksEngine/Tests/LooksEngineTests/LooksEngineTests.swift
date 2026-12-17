import CoreImage
import Foundation
import Testing
@testable import LooksEngine

private let p3 = CGColorSpace(name: CGColorSpace.displayP3)!

private func gradient() -> (CIImage, [UInt8]) {
    let n = 64
    var bytes = [UInt8](repeating: 255, count: n * n * 4)
    for y in 0..<n {
        for x in 0..<n {
            let i = (y * n + x) * 4
            bytes[i] = UInt8(x * 4)
            bytes[i + 1] = UInt8(y * 4)
            bytes[i + 2] = UInt8((x + y) * 2)
        }
    }
    let image = CIImage(bitmapData: Data(bytes), bytesPerRow: n * 4, size: CGSize(width: n, height: n),
                        format: .RGBA8, colorSpace: p3)
    return (image, bytes)
}

private func pixels(_ image: CIImage, context: CIContext) -> [UInt8] {
    let w = Int(image.extent.width), h = Int(image.extent.height)
    var out = [UInt8](repeating: 0, count: w * h * 4)
    context.render(image, toBitmap: &out, rowBytes: w * 4, bounds: image.extent,
                   format: .RGBA8, colorSpace: p3)
    return out
}

private func meanLuma(_ bytes: [UInt8]) -> Double {
    var sum = 0.0
    for i in stride(from: 0, to: bytes.count, by: 4) {
        sum += Double(bytes[i]) + Double(bytes[i + 1]) + Double(bytes[i + 2])
    }
    return sum / Double(bytes.count / 4 * 3)
}

@Test func lookJSONRoundTrip() throws {
    var look = Look(name: "測試")
    look.basic.vibrance = 0.5
    look.curves.luma = [CurvePoint(x: 0, y: 0), CurvePoint(x: 0.5, y: 0.6), CurvePoint(x: 1, y: 1)]
    look.mixer.blue.hue = -0.2
    look.masks = [MaskAdjustment(kind: .sky)]
    look.baseLUT = CubeLUT(size: 2, data: Array(repeating: 0.5, count: 24))
    let data = try LookFile.encode(look)
    #expect(try LookFile.decode(data) == look)
}

/// 舊檔裡的光線參數讀進來換算成亮度曲線：光線歸零，灰階上的效果不變。
@Test func lookFileFoldsLightIntoCurve() throws {
    var look = Look(name: "舊")
    look.basic.exposure = 0.3; look.basic.blacks = 0.35; look.basic.contrast = 0.2; look.basic.vibrance = 0.3
    let read = try LookFile.decode(LookFile.encode(look))
    #expect(!read.hasLight && read.basic.vibrance == 0.3 && !read.curves.luma.isEmpty)
    for k in 1..<20 {
        let gray = PipelineColor.RGB(repeating: Float(k) / 20)
        let a = PixelOps.compose(RenderPlan(correction: .neutral, look: look, application: LookApplication(), delta: nil).allPixelOps)(gray)
        let c = PixelOps.compose(RenderPlan(correction: .neutral, look: read, application: LookApplication(), delta: nil).allPixelOps)(gray)
        #expect(abs(PipelineColor.toOklab(a).x - PipelineColor.toOklab(c).x) < 0.01, "灰階 \(k)")
    }
}

@Test func cubeParsesInlineLUT() throws {
    let text = """
    # comment
    TITLE "Tiny"
    LUT_3D_SIZE 2
    DOMAIN_MIN 0 0 0
    DOMAIN_MAX 1 1 1
    0 0 0
    1 0 0
    0 1 0
    1 1 0
    0 0 1
    1 0 1
    0 1 1
    1 1 1
    """
    let lut = try CubeLUT.parse(text)
    #expect(lut.title == "Tiny")
    #expect(lut.size == 2)
    #expect(lut.data.count == 24)
    #expect(Array(lut.data[3..<6]) == [1, 0, 0])  // 紅色變動最快
    #expect(Array(lut.data[6..<9]) == [0, 1, 0])
    #expect(Array(lut.data[12..<15]) == [0, 0, 1])
}

@Test func cubeRejectsWrongRowCount() {
    #expect(throws: CubeLUT.ParseError.rowCountMismatch(expected: 8, actual: 2)) {
        try CubeLUT.parse("LUT_3D_SIZE 2\n0 0 0\n1 1 1\n")
    }
}

@Test func neutralRenderIsIdentity() {
    let (image, bytes) = gradient()
    let context = Renderer.makeContext()
    let out = Renderer().render(image, correction: .neutral, look: .neutral,
                                application: LookApplication(), delta: nil)
    let result = pixels(out, context: context)
    let maxError = zip(bytes, result).map { abs(Int($0) - Int($1)) }.max() ?? 0
    #expect(maxError <= 2)
}

@Test func exposureRaisesBrightness() {
    let (image, _) = gradient()
    let context = Renderer.makeContext()
    var look = Look.neutral
    look.basic.exposure = 1
    let out = Renderer().render(image, correction: .neutral, look: look,
                                application: LookApplication(), delta: nil)
    #expect(meanLuma(pixels(out, context: context)) > meanLuma(pixels(image, context: context)))
}
