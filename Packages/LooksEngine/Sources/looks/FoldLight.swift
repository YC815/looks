import CoreImage
import Foundation
import LooksEngine

/// 把 Look 的光線參數換算進亮度曲線，輸出新檔，並量換算前後在照片上的色差。
enum FoldLight {
    static func run(looks folder: URL, photos: URL, output: URL) throws {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == LookFile.fileExtension }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let urls = try ImageLoader.imageURLs(in: photos)
        let analyzer = PhotoAnalyzer(), renderer = Renderer()
        let loaded = try urls.map { url -> (LoadedPhoto, PhotoAnalysis) in
            let p = try LoadedPhoto(url, maxEdge: 300)
            return (p, p.analyze(analyzer))
        }
        print("Look      ΔE 平均  ΔE 最大（Oklab ×100，\(urls.count) 張）")
        for file in files {
            // 讀原始值，不經 LookFile 的自動換算。
            let look = try JSONDecoder().decode(Look.self, from: Data(contentsOf: file))
            let folded = look.foldingLight()
            var sum = 0.0, worst = 0.0
            for (p, a) in loaded {
                func render(_ l: Look) -> CIImage {
                    renderer.render(p.image, correction: a.correction, look: l, application: LookApplication(),
                                    delta: nil, masks: a.masks)
                }
                let d = try LookDistance.meanDeltaE(render(look), render(folded))
                sum += d; worst = max(worst, d)
            }
            try LookFile.write(folded, to: output.appendingPathComponent(file.lastPathComponent))
            print(String(format: "%@  %.2f  %.2f", look.name, sum / Double(loaded.count), worst))
        }
    }
}
