import CoreImage
import CoreGraphics
import Foundation
import LooksEngine

enum OverlayKind: Sendable, Equatable {
    case none
    case clipping
    case band(Int)
    case zone(Int, Double)
    case mask(MaskAdjustment)
}

struct RenderRequest: @unchecked Sendable {
    var photoID: UUID
    var proxy: CIImage
    var masks: MaskSet
    var params: RenderParams
    var wantOriginal: Bool
    var wantNoLook: Bool
    var overlay: OverlayKind
}

struct RenderResult: @unchecked Sendable {
    var photoID: UUID
    var image: CGImage?
    var original: CGImage?
    var noLook: CGImage?
    var overlay: CGImage?
    var millis: Double
}

struct WallJob: @unchecked Sendable {
    enum Key: Hashable, Sendable { case photo(UUID), look(UUID) }
    var key: Key
    var input: CIImage
    var masks: MaskSet
    var params: RenderParams
    var edge: CGFloat
}

/// 背景執行緒上的實際渲染。
enum PreviewRenderer {
    static func run(_ r: RenderRequest) -> RenderResult {
        let start = Date()
        let engine = RenderEngine.shared
        let out = engine.image(r.proxy, r.params, masks: r.masks, quality: .full)
        let built = Date()
        let image = engine.cgImage(out)
        if perfLog {
            FileHandle.standardError.write(Data(String(format: "  build %.0f ms, cg %.0f ms\n", built.timeIntervalSince(start) * 1000, Date().timeIntervalSince(built) * 1000).utf8))
        }
        var result = RenderResult(photoID: r.photoID, image: image, millis: 0)
        if r.wantOriginal { result.original = engine.cgImage(r.proxy) }
        if r.wantNoLook {
            var p = r.params
            p.look = .neutral; p.application = LookApplication(); p.delta = nil
            result.noLook = engine.cgImage(engine.image(r.proxy, p, masks: r.masks, quality: .full))
        }
        result.overlay = overlay(r, output: out)
        result.millis = Date().timeIntervalSince(start) * 1000
        return result
    }

    private static func overlay(_ r: RenderRequest, output: CIImage) -> CGImage? {
        let engine = RenderEngine.shared
        switch r.overlay {
        case .none:
            return nil
        case .clipping:
            return engine.cgImage(PipelineAnalysis.clippingOverlay(of: RenderEngine.scaled(output, longEdge: 800)))
        case .band, .zone, .mask:
            let base = RenderEngine.scaled(r.proxy, longEdge: 400)
            let corrected = engine.image(base, RenderParams(correction: r.params.correction, look: .neutral),
                                         masks: r.masks, quality: .small)
            return areaOverlay(r.overlay, base: corrected, masks: r.masks)
        }
    }

    private static func areaOverlay(_ kind: OverlayKind, base: CIImage, masks: MaskSet) -> CGImage? {
        let weight: CIImage?
        var tint = false
        switch kind {
        case .band(let i):
            weight = PipelineBand(rawValue: i).map { PipelineAnalysis.weightMap(band: $0, in: base) }
        case .zone(let i, let balance):
            weight = PipelineZone(rawValue: i).map { PipelineAnalysis.weightMap(zone: $0, balance: balance, in: base) }
        case .mask(let m):
            weight = PipelineAnalysis.weightMap(mask: m, extent: base.extent, masks: masks)
            tint = true
        default:
            weight = nil
        }
        guard let weight else { return nil }
        return OverlayBuilder.make(weight: weight, context: RenderEngine.shared.context, tint: tint)
    }

    /// 縮圖牆與 Look 列用。
    static func thumbnail(_ job: WallJob) -> CGImage? {
        let engine = RenderEngine.shared
        let input = RenderEngine.scaled(job.input, longEdge: job.edge)
        return engine.cgImage(engine.image(input, job.params, masks: job.masks, quality: .small))
    }

    /// 色環與曲線的輔助資料：不含曲線／色環的畫面統計。
    static func histogram(proxy: CIImage, masks: MaskSet, params: RenderParams) -> [CurveChannel: [Double]] {
        var p = params
        p.look.curves = Curves()
        let image = RenderEngine.shared.image(RenderEngine.scaled(proxy, longEdge: 512), p, masks: masks, quality: .small)
        let h = PipelineAnalysis.histogram(of: image)
        func norm(_ v: [Int]) -> [Double] { v.map(Double.init) }
        return [.luma: norm(h.luma), .red: norm(h.red), .green: norm(h.green), .blue: norm(h.blue)]
    }

    static func wheelSamples(proxy: CIImage, masks: MaskSet, params: RenderParams) -> [[WheelSample]] {
        var p = params
        p.look.grading = ColorGrading()
        let image = RenderEngine.shared.image(RenderEngine.scaled(proxy, longEdge: 512), p, masks: masks, quality: .small)
        let ranges: [ClosedRange<Float>] = [0...0.42, 0.34...0.72, 0.64...1]
        return ranges.map { range in
            PipelineAnalysis.labSamples(in: image, luminance: range, count: 400).map { ab in
                var hue = Double(atan2(ab.y, ab.x)) * 180 / .pi
                if hue < 0 { hue += 360 }
                let amount = min(Double((ab.x * ab.x + ab.y * ab.y).squareRoot()) / 0.16, 1)
                return WheelSample(hue: hue, amount: amount)
            }
        }
    }
}

/// 把權重圖畫成疊在照片上的 RGBA 影像。
enum OverlayBuilder {
    static func make(weight: CIImage, context: CIContext, tint: Bool) -> CGImage? {
        let rect = weight.extent.integral
        let w = Int(rect.width), h = Int(rect.height)
        guard w > 0, h > 0 else { return nil }
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        context.render(weight, toBitmap: &rgba, rowBytes: w * 4, bounds: rect, format: .RGBA8,
                       colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3))
        for i in 0..<(w * h) {
            let v = Double(rgba[i * 4]) / 255
            if tint {
                let a = UInt8(min(v, 1) * 255)
                rgba[i * 4] = UInt8(Double(a) * 0.15)
                rgba[i * 4 + 1] = UInt8(Double(a) * 0.85)
                rgba[i * 4 + 2] = UInt8(Double(a) * 0.95)
                rgba[i * 4 + 3] = a
            } else {
                rgba[i * 4] = 0; rgba[i * 4 + 1] = 0; rgba[i * 4 + 2] = 0
                rgba[i * 4 + 3] = UInt8(min(max(1 - v, 0), 1) * 255)
            }
        }
        let provider = CGDataProvider(data: Data(rgba) as CFData)!
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
