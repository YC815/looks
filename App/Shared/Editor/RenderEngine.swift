import CoreImage
import CoreGraphics
import Foundation
import ImageIO
import LooksEngine
import UniformTypeIdentifiers

/// 一次渲染需要的全部參數。
struct RenderParams: Sendable {
    var correction: Correction
    var look: Look
    var application = LookApplication()
    var delta: PhotoDelta?
}

/// 縮圖用的來源：小尺寸影像、該張的遮罩與校正。
struct SampleImage: @unchecked Sendable {
    var image: CIImage
    var masks: MaskSet = .none
    var correction: Correction = .neutral

    static func fake() -> SampleImage {
        SampleImage(image: CIImage(cgImage: FakeData.scene(width: 480, height: 320)))
    }
}

/// App 與引擎之間唯一的渲染轉接層：App 不直接碰 Core Image 濾鏡。
final class RenderEngine: @unchecked Sendable {
    static let shared = RenderEngine()

    let context = Renderer.makeContext()
    private let full = Renderer(lutSize: 33)
    /// 拖動中的預覽：查色表 17 格、低頻欄位長邊 320、質感欄位沿用。放開後換回 `.full` 補回。
    private let draft = Renderer(lutSize: 17, fieldEdge: 320, reuseExactFields: true)
    private let small = Renderer(lutSize: 17)

    enum Quality { case full, draft, small }

    static let p3 = CGColorSpace(name: CGColorSpace.displayP3)!

    func renderer(_ q: Quality) -> Renderer {
        switch q {
        case .full: full
        case .draft: draft
        case .small: small
        }
    }

    func image(_ input: CIImage, _ p: RenderParams, masks: MaskSet, quality: Quality,
               cache: RenderCache? = nil) -> CIImage {
        renderer(quality).render(input, correction: p.correction, look: p.look,
                                 application: p.application, delta: p.delta, masks: masks, cache: cache)
    }

    /// 畫面實際顯示用的色彩空間（Mac：主螢幕的描述檔；iPhone 與沒有描述檔時 Display P3）。
    /// 預覽圖直接輸出成這個空間，Core Animation 才不必在主執行緒外每幀用 CPU 轉色（實測是拖動時最大的一塊 CPU）。
    nonisolated(unsafe) static var displayColorSpace: CGColorSpace = p3

    /// 預覽、縮圖用：輸出成畫面的色彩空間。
    func cgImage(_ image: CIImage) -> CGImage? { cgImage(image, colorSpace: Self.displayColorSpace) }

    /// 指定色彩空間（要存檔或比對像素的用途用 `Self.p3`）。
    func cgImage(_ image: CIImage, colorSpace: CGColorSpace) -> CGImage? {
        let rect = image.extent.integral
        guard rect.width.isFinite, rect.width > 0, rect.height > 0 else { return nil }
        return context.createCGImage(image, from: rect, format: .RGBA8, colorSpace: colorSpace)
    }

    static func scaled(_ image: CIImage, longEdge: CGFloat) -> CIImage {
        let e = image.extent
        let k = min(1, longEdge / max(e.width, e.height))
        guard k < 1 else { return image }
        return image.transformed(by: CGAffineTransform(scaleX: k, y: k))
    }

    func thumbnail(of sample: SampleImage, look: Look, edge: CGFloat) -> CGImage? {
        let input = Self.scaled(sample.image, longEdge: edge)
        let params = RenderParams(correction: sample.correction, look: look)
        return cgImage(image(input, params, masks: sample.masks, quality: .small))
    }
}

enum ThumbnailCodec {
    static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    static func read(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
