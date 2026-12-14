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
    /// 拖動中：用 `.draft` 品質（查色表 25 格、低頻欄位長邊 256、疊層縮小）。放開後會補一張完整品質。
    var draft = false
    var cache: RenderCache?
    /// 受影響區域疊層用的快取（輸入是縮小到 400 的另一張圖，不能和 `cache` 混用）。
    var overlayCache: RenderCache?
}

struct RenderResult: @unchecked Sendable {
    var photoID: UUID
    var image: CGImage?
    var original: CGImage?
    var noLook: CGImage?
    var overlay: CGImage?
    var millis: Double
    var buildMillis = 0.0
    var cgMillis = 0.0
    var draft = false
}

/// 預覽渲染的信箱：只留最新一個請求、只留最新一個結果。背景執行緒直接取放，不必每幀等主執行緒。
final class RenderMailbox: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: RenderRequest?
    private var running = false
    private var latest: RenderResult?
    private var drainScheduled = false

    var isBusy: Bool { lock.withLock { running || pending != nil } }

    /// 放入最新請求（蓋掉還沒開始的舊請求）。回傳 true 表示呼叫端要啟動工作執行緒。
    func submit(_ r: RenderRequest) -> Bool {
        lock.withLock {
            pending = r
            if running { return false }
            running = true
            return true
        }
    }

    func take() -> RenderRequest? {
        lock.withLock {
            if let r = pending { pending = nil; return r }
            running = false
            return nil
        }
    }

    /// 放入結果；主執行緒還沒取走的舊結果被蓋掉（舊結果裡的原圖、無 Look 圖併入）。回傳 true 表示要排一次主執行緒取件。
    func publish(_ r: RenderResult) -> Bool {
        lock.withLock {
            var merged = r
            if let old = latest, old.photoID == r.photoID {
                merged.original = r.original ?? old.original
                merged.noLook = r.noLook ?? old.noLook
            }
            latest = merged
            if drainScheduled { return false }
            drainScheduled = true
            return true
        }
    }

    func drain() -> RenderResult? {
        lock.withLock {
            drainScheduled = false
            defer { latest = nil }
            return latest
        }
    }
}

/// 縮圖工作。照片的縮圖來源圖在工作執行緒才從快取（或原檔）取，所以工作本身不帶圖。
struct WallJob: @unchecked Sendable {
    enum Key: Hashable, Sendable { case photo(UUID), look(UUID) }
    var key: Key
    var input: CIImage?
    var source: (id: UUID, url: URL)?
    var masks: MaskSet
    var params: RenderParams
    var edge: CGFloat
}

/// 背景執行緒上的實際渲染。
enum PreviewRenderer {
    static func run(_ r: RenderRequest) -> RenderResult {
        let start = Date()
        let engine = RenderEngine.shared
        let out = engine.image(r.proxy, r.params, masks: r.masks, quality: r.draft ? .draft : .full, cache: r.cache)
        let built = Date()
        let image = engine.cgImage(out)
        let converted = Date()
        var result = RenderResult(photoID: r.photoID, image: image, millis: 0)
        if r.wantOriginal { result.original = engine.cgImage(r.proxy) }
        if r.wantNoLook {
            var p = r.params
            p.look = .neutral; p.application = LookApplication(); p.delta = nil
            result.noLook = engine.cgImage(engine.image(r.proxy, p, masks: r.masks, quality: .full))
        }
        result.overlay = overlay(r, output: out)
        result.millis = Date().timeIntervalSince(start) * 1000
        result.buildMillis = built.timeIntervalSince(start) * 1000
        result.cgMillis = converted.timeIntervalSince(built) * 1000
        result.draft = r.draft
        return result
    }

    private static func overlay(_ r: RenderRequest, output: CIImage) -> CGImage? {
        let engine = RenderEngine.shared
        switch r.overlay {
        case .none:
            return nil
        case .clipping:
            // 拖動中疊層只是警示，縮小算；放開補回時用完整尺寸。
            let edge: CGFloat = r.draft ? 480 : 800
            return engine.cgImage(PipelineAnalysis.clippingOverlay(of: RenderEngine.scaled(output, longEdge: edge)))
        case .band, .zone, .mask:
            let base = RenderEngine.scaled(r.proxy, longEdge: 400)
            let corrected = engine.image(base, RenderParams(correction: r.params.correction, look: .neutral),
                                         masks: r.masks, quality: .small, cache: r.overlayCache ?? RenderCache(capacity: 4))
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
        return OverlayBuilder.make(weight: weight, context: RenderEngine.shared.context, tint: tint, grayOf: tint ? nil : base)
    }

    /// 縮圖牆與 Look 列用。
    static func thumbnail(_ job: WallJob) -> CGImage? {
        let engine = RenderEngine.shared
        guard let source = job.input ?? job.source.flatMap({ ImageCache.shared.small(id: $0.id, url: $0.url) }) else { return nil }
        let input = RenderEngine.scaled(source, longEdge: job.edge)
        // 欄位小、用完即丟的快取：只為了讓查色表走全域共用快取（同一組參數只烘一次）。
        return engine.cgImage(engine.image(input, job.params, masks: job.masks, quality: .small,
                                           cache: RenderCache(capacity: 4)))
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
    /// `grayOf` 有值時（色帶、亮度區間）：範圍外畫成那張照片的灰階，範圍內透明，疊上去就是「範圍外變灰」。
    static func make(weight: CIImage, context: CIContext, tint: Bool, grayOf: CIImage? = nil) -> CGImage? {
        let rect = weight.extent.integral
        let w = Int(rect.width), h = Int(rect.height)
        guard w > 0, h > 0 else { return nil }
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        context.render(weight, toBitmap: &rgba, rowBytes: w * 4, bounds: rect, format: .RGBA8,
                       colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3))
        var luma: [UInt8]?
        if let grayOf {
            var base = [UInt8](repeating: 0, count: w * h * 4)
            context.render(grayOf, toBitmap: &base, rowBytes: w * 4, bounds: rect, format: .RGBA8,
                           colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            var values = [UInt8](repeating: 0, count: w * h)
            for i in 0..<(w * h) {
                let r = Double(base[i * 4]), g = Double(base[i * 4 + 1]), b = Double(base[i * 4 + 2])
                values[i] = UInt8(min(0.2126 * r + 0.7152 * g + 0.0722 * b, 255))
            }
            luma = values
        }
        for i in 0..<(w * h) {
            let v = Double(rgba[i * 4]) / 255
            if let luma {
                // 權重低於約 0.3 才算「範圍外」：邊界要乾脆，看得出哪些區域會被調到。
                let t = min(max((1 - v - 0.15) / 0.55, 0), 1)
                let a = t * t * (3 - 2 * t)
                let g = UInt8(Double(luma[i]) * a)
                rgba[i * 4] = g; rgba[i * 4 + 1] = g; rgba[i * 4 + 2] = g
                rgba[i * 4 + 3] = UInt8(a * 255)
            } else if tint {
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
