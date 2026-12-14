import CoreImage
import Foundation
import Testing
@testable import LooksEngine

/// 用 `samples/photos` 的 20 張實拍檢查校正。資料夾不存在（例如別台機器）就略過。
private let photosFolder = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("samples").appendingPathComponent("photos")

/// 沒有任何遮罩：模擬器或 Vision 失敗時的狀況。
struct NoMaskProvider: MaskProviding {
    func masks(for thumbnail: Thumbnail, stats: PixelStats) -> RawMasks { RawMasks() }
}

/// 畫面中央 50%×50% 的 Oklab L 中位數。
private func centerLightness(_ image: CIImage) throws -> Double {
    let (w, h) = PixelGrid.fitSize(image.extent, maxSide: 256)
    let g = try PixelGrid.render(image, width: w, height: h)
    var values: [Float] = []
    for y in (h / 4)..<(h * 3 / 4) { for x in (w / 4)..<(w * 3 / 4) { values.append(ColorMath.oklab(g.pixel(y * w + x)).x) } }
    return Double(ColorMath.percentile(values.sorted(), 0.5))
}

/// 長邊縮到 600，與 `looks` 命令列工具一致，測試才跑得快。
private func load(_ url: URL) throws -> CIImage {
    var image = try ImageLoader.load(url)
    let edge = max(image.extent.width, image.extent.height)
    guard edge > 600 else { return image }
    let o = image.extent.origin
    image = image.transformed(by: CGAffineTransform(translationX: -o.x, y: -o.y))
        .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: 600 / edge, kCIInputAspectRatioKey: 1])
    return image.cropped(to: image.extent.integral)
}

@Suite("實拍校正")
struct RealPhotoCorrectionTests {
    /// 沒有遮罩（模擬器）時，校正後畫面中央不該比原圖暗（夜景刻意往下拉，不算）。
    @Test func correctionNeverDarkensTheCenter() throws {
        guard let urls = try? ImageLoader.imageURLs(in: photosFolder), urls.count >= 10 else { return }
        let providers: [(String, PhotoAnalyzer)] = [("沒有遮罩", PhotoAnalyzer(tuning: .standard, maskProvider: NoMaskProvider()))]
        for url in urls {
            let image = try load(url)
            let meta = PhotoMetadata.read(from: url)
            let before = try centerLightness(image)
            for (label, analyzer) in providers {
                let a = analyzer.analyze(image, metadata: meta)
                if a.correction.flags.contains(.night) { continue }
                let out = Renderer().render(image, correction: a.correction, look: .neutral,
                                            application: LookApplication(), delta: nil, masks: a.masks)
                let after = try centerLightness(out)
                print("RPC \(url.lastPathComponent) \(label) ev \(a.correction.exposure.value) wp \(a.correction.whitePoint.value) rescue \(a.correction.foregroundRescue.value) centerL \(before) -> \(after)")
                #expect(after >= before - 0.015, "\(url.lastPathComponent) \(label)：中央亮度 \(before) → \(after)")
            }
        }
    }

    /// 20 張實拍：只有晃糊的夜拍 IMG_0953 被標 blurry，而且進「要看」。
    @Test func onlyTheShakyNightShotIsBlurry() throws {
        guard let urls = try? ImageLoader.imageURLs(in: photosFolder), urls.count >= 10 else { return }
        let analyzer = PhotoAnalyzer(tuning: .standard, maskProvider: NoMaskProvider())
        for url in urls {
            let a = analyzer.analyze(try load(url), metadata: PhotoMetadata.read(from: url))
            let blurry = a.correction.flags.contains(.blurry)
            #expect(blurry == url.lastPathComponent.hasPrefix("IMG_0953"), "\(url.lastPathComponent)")
            if blurry { #expect(a.correction.needsReview()) }
        }
    }
}
