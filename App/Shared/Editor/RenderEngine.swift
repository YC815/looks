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
    private let preview = Renderer(lutSize: 25)
    private let small = Renderer(lutSize: 17)

    enum Quality { case full, preview, small }

    static let p3 = CGColorSpace(name: CGColorSpace.displayP3)!

    func renderer(_ q: Quality) -> Renderer {
        switch q {
        case .full: full
        case .preview: preview
        case .small: small
        }
    }

    func image(_ input: CIImage, _ p: RenderParams, masks: MaskSet, quality: Quality) -> CIImage {
        renderer(quality).render(input, correction: p.correction, look: p.look,
                                 application: p.application, delta: p.delta, masks: masks)
    }

    func cgImage(_ image: CIImage) -> CGImage? {
        let rect = image.extent.integral
        guard rect.width.isFinite, rect.width > 0, rect.height > 0 else { return nil }
        return context.createCGImage(image, from: rect, format: .RGBA8, colorSpace: Self.p3)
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
