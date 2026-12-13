import CoreImage
import Foundation
import ImageIO
import LooksEngine
import Observation

/// 一張照片在工作階段裡的狀態：來源、縮小後的工作圖、分析結果。編輯值在 `EditState`。
@MainActor
@Observable
final class PhotoEntry: Identifiable {
    enum Status: Equatable { case pending, ready, failed }

    let id: UUID
    let url: URL
    var status: Status = .pending
    var proxy: CIImage?
    var small: CIImage?
    var pixelSize: CGSize = .zero
    var analysis: PhotoAnalysis?
    /// 自動校正的原始結果，供「建議值」記號與還原使用。
    var auto: Correction = .neutral

    nonisolated init(id: UUID = UUID(), url: URL) {
        self.id = id
        self.url = url
    }

    var name: String { url.deletingPathExtension().lastPathComponent }
    var isPortrait: Bool { pixelSize.height > pixelSize.width }
    var needsReview: Bool { status == .ready && auto.needsReview() }
    /// 最重要的一個原因。
    var reason: CorrectionFlag? { auto.flags.first }
    var sample: SampleImage? {
        small.map { SampleImage(image: $0, masks: analysis?.masks ?? .none, correction: auto) }
    }
}

/// 讀圖與分析。在背景執行緒呼叫。
enum PhotoLoader {
    static let proxyEdge = 1600
    static let smallEdge = 360

    struct Loaded: @unchecked Sendable {
        var proxy: CIImage
        var small: CIImage
        var size: CGSize
        var analysis: PhotoAnalysis
    }

    struct LoadError: Error {}

    static func load(_ url: URL, analyzer: PhotoAnalyzer = PhotoAnalyzer()) throws -> Loaded {
        guard let proxy = thumbnail(url, edge: proxyEdge),
              let small = thumbnail(url, edge: smallEdge) else { throw LoadError() }
        let proxyImage = CIImage(cgImage: proxy)
        let analysis = analyzer.analyze(proxyImage, metadata: PhotoMetadata.read(from: url),
                                        skyMatte: EmbeddedSkyMatte.load(from: url))
        return Loaded(proxy: proxyImage, small: CIImage(cgImage: small),
                      size: CGSize(width: proxy.width, height: proxy.height), analysis: analysis)
    }

    /// 已套用方向、長邊不超過 `edge` 的縮圖。
    static func thumbnail(_ url: URL, edge: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: edge,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// 資料夾、檔案混合展開成照片網址（只取支援的格式，不遞迴）。
    static func expand(_ urls: [URL]) -> [URL] {
        var out: [URL] = []
        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                out += (try? ImageLoader.imageURLs(in: url)) ?? []
            } else if ImageLoader.supportedExtensions.contains(url.pathExtension.lowercased()) {
                out.append(url)
            }
        }
        var seen = Set<URL>()
        return out.filter { seen.insert($0.standardizedFileURL).inserted }
    }
}
