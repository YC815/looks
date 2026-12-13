import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 輸出：Display P3、8-bit SDR。EXIF 時間、GPS 取自 `CIImage.properties`；方向一律寫 1（像素已轉正）。
public enum ImageExporter {
    static var outputColorSpace: CGColorSpace { CGColorSpace(name: CGColorSpace.displayP3)! }

    public static func heic(_ image: CIImage, context: CIContext, quality: Double = 0.9) throws -> Data {
        let cgImage = try render(image, context: context)
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.heic.identifier as CFString, 1, nil) else { throw ExportError.encodingFailed }
        var properties = metadata(of: image, width: cgImage.width, height: cgImage.height)
        properties[kCGImageDestinationLossyCompressionQuality as String] = quality
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ExportError.encodingFailed }
        return data as Data
    }

    public static func png(_ image: CIImage, context: CIContext) throws -> Data {
        guard let data = context.pngRepresentation(of: image, format: .RGBA8,
                                                   colorSpace: outputColorSpace, options: [:]) else {
            throw ExportError.encodingFailed
        }
        return data
    }

    /// 對照圖與預覽用。
    public static func jpeg(_ image: CIImage, context: CIContext, quality: Double = 0.85) throws -> Data {
        guard let data = context.jpegRepresentation(
            of: image, colorSpace: outputColorSpace,
            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: quality]) else {
            throw ExportError.encodingFailed
        }
        return data
    }

    public static func writeHEIC(_ image: CIImage, to url: URL, context: CIContext) throws {
        try heic(image, context: context).write(to: url)
    }

    private static func render(_ image: CIImage, context: CIContext) throws -> CGImage {
        let rect = image.extent.integral
        guard rect.width.isFinite, rect.width > 0, rect.height > 0,
              let cgImage = context.createCGImage(image, from: rect, format: .RGBA8,
                                                  colorSpace: outputColorSpace) else {
            throw ExportError.encodingFailed
        }
        return cgImage
    }

    /// 保留 EXIF（時間等）、GPS、TIFF（機型等）；方向寫 1；尺寸改成實際輸出尺寸。
    static func metadata(of image: CIImage, width: Int, height: Int) -> [String: Any] {
        let source = image.properties
        var out: [String: Any] = [kCGImagePropertyOrientation as String: 1]
        var exif = source[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        exif[kCGImagePropertyExifPixelXDimension as String] = width
        exif[kCGImagePropertyExifPixelYDimension as String] = height
        out[kCGImagePropertyExifDictionary as String] = exif
        if let gps = source[kCGImagePropertyGPSDictionary as String] { out[kCGImagePropertyGPSDictionary as String] = gps }
        var tiff = source[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        tiff[kCGImagePropertyTIFFOrientation as String] = 1
        out[kCGImagePropertyTIFFDictionary as String] = tiff
        return out
    }

    public enum ExportError: Error { case encodingFailed }
}
