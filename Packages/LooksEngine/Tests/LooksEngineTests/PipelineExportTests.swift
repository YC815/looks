import CoreImage
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import LooksEngine

private func scratch(_ name: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("looks-test-\(UUID().uuidString)-\(name)")
}

/// 40×20，左半紅、右半藍，EXIF 時間與 GPS，方向 6（需順時針轉 90°）。
private func writeSourceJPEG(to url: URL) throws {
    let w = 40, h = 20
    var bytes = [UInt8](repeating: 255, count: w * h * 4)
    for y in 0..<h { for x in 0..<w {
        let i = (y * w + x) * 4
        bytes[i] = x < w / 2 ? 220 : 20; bytes[i + 1] = 20; bytes[i + 2] = x < w / 2 ? 20 : 220
    } }
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                     space: p3Space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                     provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let properties: [String: Any] = [
        kCGImagePropertyOrientation as String: 6,
        kCGImagePropertyExifDictionary as String: [kCGImagePropertyExifDateTimeOriginal as String: "2026:03:14 07:45:12"],
        kCGImagePropertyGPSDictionary as String: [
            kCGImagePropertyGPSLatitude as String: 25.033, kCGImagePropertyGPSLatitudeRef as String: "N",
            kCGImagePropertyGPSLongitude as String: 121.565, kCGImagePropertyGPSLongitudeRef as String: "E",
        ],
    ]
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cg, properties as CFDictionary)
    #expect(CGImageDestinationFinalize(dest))
}

@Test func a9_exportIsHEICDisplayP3With8BitAndKeepsMetadata() throws {
    let source = scratch("src.jpg")
    defer { try? FileManager.default.removeItem(at: source) }
    try writeSourceJPEG(to: source)
    let image = try ImageLoader.load(source)
    #expect(image.extent.width == 20 && image.extent.height == 40, "載入時已轉正")
    var look = Look.neutral
    look.basic.exposure = 0.2
    let out = Renderer().render(image, correction: .neutral, look: look, application: LookApplication(), delta: nil)
    let data = try ImageExporter.heic(out, context: testContext)

    let src = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    #expect(CGImageSourceGetType(src) as String? == UTType.heic.identifier)
    let props = try #require(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any])
    #expect(props[kCGImagePropertyDepth as String] as? Int == 8)
    #expect((props[kCGImagePropertyOrientation as String] as? Int ?? 1) == 1)
    #expect(props[kCGImagePropertyPixelWidth as String] as? Int == 20)
    #expect(props[kCGImagePropertyPixelHeight as String] as? Int == 40)
    let exif = try #require(props[kCGImagePropertyExifDictionary as String] as? [String: Any])
    #expect(exif[kCGImagePropertyExifDateTimeOriginal as String] as? String == "2026:03:14 07:45:12")
    let gps = try #require(props[kCGImagePropertyGPSDictionary as String] as? [String: Any])
    #expect(abs((gps[kCGImagePropertyGPSLatitude as String] as? Double ?? 0) - 25.033) < 0.001)
    #expect(abs((gps[kCGImagePropertyGPSLongitude as String] as? Double ?? 0) - 121.565) < 0.001)
    #expect(gps[kCGImagePropertyGPSLatitudeRef as String] as? String == "N")

    let cg = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
    #expect(cg.bitsPerComponent == 8)
    let name = cg.colorSpace?.name as String?
    #expect(name == CGColorSpace.displayP3 as String, "色彩空間：\(name ?? "nil")")
    // 順時針轉 90° 後，原本的左半（紅）在上方。
    let decoded = CIImage(cgImage: cg)
    let (bytes, w, h) = bitmap(decoded)
    let top = (2 * w + w / 2) * 4, bottom = ((h - 3) * w + w / 2) * 4
    #expect(bytes[top] > 150 && bytes[top + 2] < 100, "上方應為紅")
    #expect(bytes[bottom + 2] > 150 && bytes[bottom] < 100, "下方應為藍")
}

@Test func exportRendererKeepsPropertiesThroughPipeline() throws {
    let source = scratch("src2.jpg")
    defer { try? FileManager.default.removeItem(at: source) }
    try writeSourceJPEG(to: source)
    let image = try ImageLoader.load(source)
    var look = Look.neutral
    look.texture.grain = 0.5; look.texture.vignette = 0.3
    let out = Renderer().render(image, correction: .neutral, look: look, application: LookApplication(), delta: nil)
    #expect(out.extent == image.extent)
    #expect((out.properties[kCGImagePropertyExifDictionary as String] as? [String: Any])?[
        kCGImagePropertyExifDateTimeOriginal as String] as? String == "2026:03:14 07:45:12")
}

@Test func a11_48MegapixelImageRendersAndExports() throws {
    let w = 8000, h = 6000
    let gradient = CIFilter(name: "CILinearGradient", parameters: [
        "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: CGFloat(w), y: CGFloat(h)),
        "inputColor0": CIColor(red: 0.05, green: 0.1, blue: 0.4),
        "inputColor1": CIColor(red: 0.95, green: 0.8, blue: 0.5),
    ])!.outputImage!.cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
    var look = Look(name: "大圖")
    look.basic.exposure = 0.3; look.basic.contrast = 0.3; look.basic.highlights = -0.5; look.basic.shadows = 0.5
    look.curves.luma = [CurvePoint(x: 0.3, y: 0.25)]
    look.mixer.blue.saturation = 0.3
    look.texture.vignette = 0.4; look.texture.clarity = 0.3
    var correction = Correction.neutral
    correction.exposure = CorrectionStep(0.2)
    let start = Date()
    let out = Renderer().render(gradient, correction: correction, look: look,
                                application: LookApplication(), delta: nil)
    let data = try ImageExporter.heic(out, context: testContext)
    print("48MP 渲染＋HEIC：\(Date().timeIntervalSince(start)) 秒，\(data.count / 1000) KB")
    let src = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    let props = try #require(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any])
    #expect(props[kCGImagePropertyPixelWidth as String] as? Int == w)
    #expect(props[kCGImagePropertyPixelHeight as String] as? Int == h)
}
