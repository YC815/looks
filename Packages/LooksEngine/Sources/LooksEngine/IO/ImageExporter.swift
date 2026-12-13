import CoreImage
import Foundation

/// 輸出：Display P3、8-bit SDR。
public enum ImageExporter {
    static var outputColorSpace: CGColorSpace { CGColorSpace(name: CGColorSpace.displayP3)! }

    public static func heic(_ image: CIImage, context: CIContext, quality: Double = 0.9) throws -> Data {
        let options: [CIImageRepresentationOption: Any] = [
            CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality,
        ]
        guard let data = context.heifRepresentation(of: image, format: .RGBA8,
                                                    colorSpace: outputColorSpace, options: options) else {
            throw ExportError.encodingFailed
        }
        return data
    }

    public static func png(_ image: CIImage, context: CIContext) throws -> Data {
        guard let data = context.pngRepresentation(of: image, format: .RGBA8,
                                                   colorSpace: outputColorSpace, options: [:]) else {
            throw ExportError.encodingFailed
        }
        return data
    }

    public static func writeHEIC(_ image: CIImage, to url: URL, context: CIContext) throws {
        try heic(image, context: context).write(to: url)
    }

    public enum ExportError: Error { case encodingFailed }
}
