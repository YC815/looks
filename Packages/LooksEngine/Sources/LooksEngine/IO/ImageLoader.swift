import CoreImage
import Foundation

public enum ImageLoader {
    public static let supportedExtensions: Set<String> = ["heic", "heif", "jpg", "jpeg", "png"]

    public struct LoadError: Error { public let url: URL }

    public static func load(_ url: URL) throws -> CIImage {
        guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
            throw LoadError(url: url)
        }
        return image
    }

    public static func imageURLs(in folder: URL) throws -> [URL] {
        try FileManager.default
            .contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { supportedExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
