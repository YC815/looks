import CoreImage
import Foundation
import ImageIO
import LooksEngine

/// 預覽路徑的量測。模擬 App：長邊 `edge` 的工作圖、`CIContext` 共用、每幀「建圖 → 轉 CGImage」。
enum Bench {
    struct Photo {
        let proxy: CIImage
        let small: CIImage
        let analysis: PhotoAnalysis
    }

    static func thumbnail(_ url: URL, edge: Int) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: edge,
                kCGImageSourceShouldCacheImmediately: true,
              ] as CFDictionary) else { throw NSError(domain: "bench", code: 1) }
        return image
    }

    static func load(_ url: URL, edge: Int) throws -> Photo {
        let proxy = CIImage(cgImage: try thumbnail(url, edge: edge))
        let small = CIImage(cgImage: try thumbnail(url, edge: 480))
        let analysis = PhotoAnalyzer().analyze(proxy, metadata: PhotoMetadata.read(from: url),
                                               skyMatte: EmbeddedSkyMatte.load(from: url))
        return Photo(proxy: proxy, small: small, analysis: analysis)
    }

    static func cgImage(_ image: CIImage, _ context: CIContext) -> CGImage? {
        context.createCGImage(image, from: image.extent.integral, format: .RGBA8,
                              colorSpace: CGColorSpace(name: CGColorSpace.displayP3))
    }

    static func ms(_ body: () -> Void) -> Double {
        let t = DispatchTime.now().uptimeNanoseconds
        body()
        return Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6
    }

    static func stats(_ v: [Double]) -> String {
        let s = v.sorted()
        let mean = v.reduce(0, +) / Double(v.count)
        return String(format: "平均 %.1f  中位 %.1f  p95 %.1f  最大 %.1f ms", mean, s[s.count / 2], s[Int(Double(s.count) * 0.95)], s.last!)
    }

    static func scenario(_ title: String, frames: Int, context: CIContext,
                         render: (Int) -> CIImage) {
        _ = cgImage(render(0), context)   // 暖機（著色器編譯、快取）
        _ = PerfProbe.drain()
        var build: [Double] = [], cg: [Double] = []
        for i in 0..<frames {
            var image = CIImage.empty()
            build.append(ms { image = render(i) })
            cg.append(ms { _ = cgImage(image, context) })
        }
        let total = zip(build, cg).map(+)
        let fps = 1000 / (total.reduce(0, +) / Double(frames))
        print("\n[\(title)] \(frames) 幀")
        print("  建圖（含烘表、低頻欄位） \(stats(build))")
        print("  轉 CGImage（GPU 渲染）  \(stats(cg))")
        print("  每幀合計                \(stats(total))  → \(String(format: "%.0f", fps)) 幀/秒")
        let entries = PerfProbe.drain().sorted { $0.value.millis > $1.value.millis }
        for (name, e) in entries {
            print(String(format: "    %@：每幀 %.1f ms（%.1f 次/幀）", name, e.millis / Double(frames), Double(e.count) / Double(frames)))
        }
    }

    static func run(photo url: URL, edge: Int, lutSize: Int, fieldEdge: Int, frames: Int, cached: Bool) throws {
        PerfProbe.isEnabled = true
        let p = try load(url, edge: edge)
        let context = Renderer.makeContext()
        let renderer = Renderer(lutSize: lutSize, fieldEdge: fieldEdge)
        let cache: RenderCache? = cached ? RenderCache() : nil
        let correction = p.analysis.correction
        let masks = p.analysis.masks
        let base = BuiltinLooks.all[0]
        func render(_ look: Look, input: CIImage? = nil, correction: Correction = correction) -> CIImage {
            renderer.render(input ?? p.proxy, correction: correction, look: look,
                            application: LookApplication(), delta: nil, masks: masks, cache: cache)
        }
        print("照片 \(url.lastPathComponent)，工作圖 \(Int(p.proxy.extent.width))×\(Int(p.proxy.extent.height))，查色表 \(lutSize)³，欄位 \(fieldEdge)，快取 \(cached ? "開" : "關")，救前景 \(correction.foregroundRescue.value > 0 ? "開" : "關")")
        scenario("拖滑桿（對比 0→0.6）", frames: frames, context: context) { i in
            var look = base
            look.basic.contrast = 0.6 * Double(i) / Double(frames)
            return render(look)
        }
        scenario("拖色環（暗部色相轉一圈）", frames: frames, context: context) { i in
            var look = base
            look.grading.shadows.hue = 360 * Double(i) / Double(frames)
            look.grading.shadows.amount = 0.6
            return render(look)
        }
        scenario("拖滑桿（清晰度，空間性階段）", frames: frames, context: context) { i in
            var look = base
            look.texture.clarity = 0.6 * Double(i) / Double(frames)
            return render(look)
        }
        let looks = BuiltinLooks.all
        scenario("切 Look（主照片，6 個內建輪流）", frames: 12, context: context) { i in render(looks[i % looks.count]) }
        let thumbs = BuiltinLooks.all
        scenario("Look 列縮圖（7 張 120px）", frames: 5, context: context) { _ in
            let small = Renderer(lutSize: 17)
            var cells: [CIImage] = []
            for look in [Look.neutral] + thumbs {
                let s = 120 / max(p.small.extent.width, p.small.extent.height)
                let input = p.small.transformed(by: CGAffineTransform(scaleX: s, y: s))
                let out = small.render(input, correction: correction, look: look, application: LookApplication(), delta: nil, masks: masks)
                _ = cgImage(out, context)
                cells.append(out)
            }
            return cells[0]
        }
        scenario("輔助：過曝疊層（800px）", frames: frames, context: context) { i in
            var look = base
            look.basic.contrast = 0.6 * Double(i) / Double(frames)
            let out = render(look)
            let s = 800 / max(out.extent.width, out.extent.height)
            let overlay = PipelineAnalysis.clippingOverlay(of: out.transformed(by: CGAffineTransform(scaleX: s, y: s)))
            return overlay
        }
    }

    /// 參考輸出：全尺寸、與 App 存檔同一條路（33 格查色表），PNG 供逐像素比對。
    static func renderRef(photo url: URL, lookIndex: Int, output: URL) throws {
        let p = try load(url, edge: 1600)
        let look = BuiltinLooks.all[lookIndex]
        let full = try ImageLoader.load(url)
        let out = Renderer(lutSize: 33).render(full, correction: p.analysis.correction, look: look,
                                               application: LookApplication(), delta: nil, masks: p.analysis.masks)
        try ImageExporter.png(out, context: Renderer.makeContext()).write(to: output)
        print("已輸出 \(output.path)")
    }
}
