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
    /// 預覽工作圖。只在 `ImageCache` 裡有的時候才有（照片多時只保留目前附近的幾張）。
    var proxy: CIImage? { ImageCache.shared.cachedProxy(id) }
    /// 縮圖來源圖；不在快取裡會從原檔解碼（主執行緒上只有少數畫面會用到）。
    var small: CIImage? { ImageCache.shared.small(id: id, url: url) }
    var sample: SampleImage? {
        small.map { SampleImage(image: $0, masks: analysis?.masks ?? .none, correction: auto) }
    }
}

/// 讀圖與分析。在背景執行緒呼叫。
enum PhotoLoader {
    struct Loaded: @unchecked Sendable {
        var proxy: CIImage
        var small: CIImage
        var size: CGSize
        var analysis: PhotoAnalysis
    }

    struct LoadError: Error {}

    /// 原檔只解碼一次（預覽圖尺寸）；縮圖來源圖從它縮小，不再解碼第二次。
    static func load(_ url: URL, analyzer: PhotoAnalyzer = PhotoAnalyzer()) throws -> Loaded {
        guard let proxy = thumbnail(url, edge: PreviewSizing.edge),
              let small = downscale(proxy, edge: PreviewSizing.thumbSourceEdge) ?? thumbnail(url, edge: PreviewSizing.thumbSourceEdge)
        else { throw LoadError() }
        let proxyImage = CIImage(cgImage: proxy)
        let analysis = analyzer.analyze(proxyImage, metadata: PhotoMetadata.read(from: url),
                                        skyMatte: EmbeddedSkyMatte.load(from: url))
        return Loaded(proxy: proxyImage, small: CIImage(cgImage: small),
                      size: CGSize(width: proxy.width, height: proxy.height), analysis: analysis)
    }

    /// 縮小到長邊不超過 `edge`（高品質插值，保留原色彩空間）。
    static func downscale(_ image: CGImage, edge: Int) -> CGImage? {
        let k = Double(edge) / Double(max(image.width, image.height))
        guard k < 1, let space = image.colorSpace else { return k < 1 ? nil : image }
        let w = max(1, Int((Double(image.width) * k).rounded())), h = max(1, Int((Double(image.height) * k).rounded()))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage()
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
