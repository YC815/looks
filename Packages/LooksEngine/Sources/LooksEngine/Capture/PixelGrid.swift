import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

public enum CaptureError: Error, Equatable {
    case renderFailed
    case infiniteExtent
}

/// 把 CIImage 讀成 sRGB 編碼的 Float RGB（每像素 3 個值，由上而下）。
struct PixelGrid {
    let width: Int
    let height: Int
    var rgb: [Float]

    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    static let context = CIContext(options: [.cacheIntermediates: false])

    func pixel(_ i: Int) -> SIMD3<Float> {
        SIMD3(rgb[i * 3], rgb[i * 3 + 1], rgb[i * 3 + 2])
    }

    /// 長邊不超過 `maxSide` 的尺寸，不放大。
    static func fitSize(_ extent: CGRect, maxSide: Int) -> (Int, Int) {
        let w = Int(extent.width.rounded()), h = Int(extent.height.rounded())
        let scale = min(1, Double(maxSide) / Double(max(w, h)))
        return (max(8, Int((Double(w) * scale).rounded())), max(8, Int((Double(h) * scale).rounded())))
    }

    /// 縮放（Lanczos）到指定尺寸後讀出。尺寸相同時不重取樣。
    static func render(_ image: CIImage, width: Int, height: Int) throws -> PixelGrid {
        let extent = image.extent
        guard extent.width.isFinite, extent.height.isFinite else { throw CaptureError.infiniteExtent }
        var img = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        let sw = Double(width) / extent.width, sh = Double(height) / extent.height
        if abs(sw - 1) > 1e-9 || abs(sh - 1) > 1e-9 {
            let f = CIFilter.lanczosScaleTransform()
            f.inputImage = img
            f.scale = Float(sh)
            f.aspectRatio = Float(sw / sh)
            guard let scaled = f.outputImage else { throw CaptureError.renderFailed }
            img = scaled
        }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        img = img.clampedToExtent().cropped(to: rect)
        var buffer = [Float](repeating: 0, count: width * height * 4)
        buffer.withUnsafeMutableBytes { raw in
            context.render(img, toBitmap: raw.baseAddress!, rowBytes: width * 16, bounds: rect,
                           format: .RGBAf, colorSpace: colorSpace)
        }
        var rgb = [Float](repeating: 0, count: width * height * 3)
        for i in 0..<(width * height) {
            rgb[i * 3] = buffer[i * 4]
            rgb[i * 3 + 1] = buffer[i * 4 + 1]
            rgb[i * 3 + 2] = buffer[i * 4 + 2]
        }
        return PixelGrid(width: width, height: height, rgb: rgb)
    }
}
