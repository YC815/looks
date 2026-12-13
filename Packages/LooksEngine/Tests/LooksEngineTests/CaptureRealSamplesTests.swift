import CoreImage
import Foundation
import Testing
@testable import LooksEngine

/// 用 `samples/references` 的真實參考圖試跑。資料夾不存在（例如別台機器）就略過。
private let samplesRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("samples")
private let referencesFolder = samplesRoot.appendingPathComponent("references")

private func numbers(_ look: Look) -> [Double] {
    let m = look.mixer
    let bands = [m.red, m.orange, m.yellow, m.green, m.aqua, m.blue, m.purple, m.magenta]
    return [look.basic.saturation, look.basic.blacks, look.grading.shadows.amount, look.grading.midtones.amount,
            look.grading.highlights.amount] + bands.flatMap { [$0.saturation, $0.hue] }
        + look.curves.luma.map { $0.y - $0.x }
}

@Suite("Capture: 真實參考圖")
struct RealReferenceTests {
    @Test func similarLookOnRealReferences() throws {
        guard let urls = try? ImageLoader.imageURLs(in: referencesFolder), urls.count >= 6 else { return }
        var all: [Double] = []
        for url in urls {
            let look = try SimilarLook.fit(reference: try ImageLoader.load(url), name: url.lastPathComponent)
            print("REF \(url.lastPathComponent)")
            #expect(SimilarLook.violations(look).isEmpty)
            all += numbers(look)
        }
        let atBounds = all.filter { abs($0) >= 0.999 }.count
        let nearZero = all.filter { abs($0) < 0.02 }.count
        #expect(Double(atBounds) / Double(all.count) < 0.2)
        #expect(Double(nearZero) / Double(all.count) < 0.8)
    }

    /// `IMG_8098.JPG` 與 `IMG_8098 2.JPG` 位元組完全相同（md5 一致），不能當成對資料；
    /// 這裡改用真實照片當「前」圖、測試轉換的結果當「後」圖，擬合後套到另一張真實照片。
    @Test func pairedFitOnRealPhotos() throws {
        let folder = samplesRoot.appendingPathComponent("photos")
        guard let urls = try? ImageLoader.imageURLs(in: folder), urls.count >= 2 else { return }
        func small(_ url: URL) throws -> CIImage {
            let img = try ImageLoader.load(url)
            let (w, h) = PixelGrid.fitSize(img.extent, maxSide: 400)
            let g = try PixelGrid.render(img, width: w, height: h)
            return makeImage(width: w, height: h) { x, y in g.pixel(y * w + x) }
        }
        let before = try small(urls[0])
        let (lut, r) = try PairedFit.fit(pairs: [(before, try apply(testTransform, to: before))])
        #expect(r.leaveOutMeanDeltaE.isFinite)
        let other = try small(urls[1])
        let src = try readPixels(other), truth = try readPixels(try apply(testTransform, to: other))
        var total: Float = 0
        for i in 0..<(src.width * src.height) { total += ColorMath.deltaE(lut.sample(src.pixel(i)), truth.pixel(i)) }
        #expect(total.isFinite)
    }
}
