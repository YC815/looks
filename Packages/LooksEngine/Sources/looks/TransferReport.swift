import CoreImage
import Foundation
import LooksEngine

/// 同一個 Look 套到整個資料夾的照片後穩不穩：亮度分散度、過曝、死黑、色偏，以及「比原圖更糟」的張數。
enum TransferReport {
    struct Row { var name: String; var stats: [OutputStats] }

    /// 比原圖更糟：死白多 2 個百分點以上，或死黑多 4 個百分點以上。色偏另列（有色調的 Look 本來就偏）。
    static func worse(_ s: OutputStats, than o: OutputStats) -> Bool {
        s.clipped - o.clipped > 0.02 || s.crushed - o.crushed > 0.04
    }

    static func run(input: URL, looks folder: URL?, csv: URL?) throws {
        let urls = try ImageLoader.imageURLs(in: input)
        let looks = BuiltinLooks.all + (try folder.map(Commands.loadLooks) ?? [])
        let analyzer = PhotoAnalyzer(), renderer = Renderer()
        var rows = [Row(name: "原圖", stats: []), Row(name: "校正後", stats: [])] + looks.map { Row(name: $0.name, stats: []) }
        var lines = ["photo,look,lowL,medianL,highL,clipped,channelClipped,crushed,cast,chromaP95"]
        // 照 App 的批次：整批分組，各組 Look 強度不同。
        var photos: [(URL, LoadedPhoto, PhotoAnalysis, UUID)] = []
        for url in urls {
            let photo = try LoadedPhoto(url, maxEdge: 512)
            photos.append((url, photo, photo.analyze(analyzer), UUID()))
        }
        let batch = BatchAnalyzer().analyze(photos.map { BatchInput(id: $0.3, analysis: $0.2) })
        var scale: [UUID: Double] = [:]
        for g in batch.groups { for id in g.photoIDs { scale[id] = g.strengthScale } }
        for (url, photo, analysis, id) in photos {
            let correction = batch.corrections[id] ?? analysis.correction
            let application = LookApplication(strength: scale[id] ?? 1)
            func render(_ look: Look, _ c: Correction) -> CIImage {
                renderer.render(photo.image, correction: c, look: look, application: application,
                                delta: nil, masks: analysis.masks)
            }
            let images = [photo.image, render(.neutral, correction)] + looks.map { render($0, correction) }
            let name = url.deletingPathExtension().lastPathComponent
            for (i, image) in images.enumerated() {
                let s = try OutputStats.measure(image)
                rows[i].stats.append(s)
                lines.append(String(format: "%@,%@,%.3f,%.3f,%.3f,%.4f,%.4f,%.4f,%.2f,%.3f", name, rows[i].name,
                                    s.lowL, s.medianL, s.highL, s.clipped, s.channelClipped, s.crushed, s.cast, s.chromaP95))
            }
            FileHandle.standardError.write("量測 \(name)\n".data(using: .utf8)!)
        }
        if let csv { try lines.joined(separator: "\n").write(to: csv, atomically: true, encoding: .utf8) }
        let original = rows[0].stats
        print("照片 \(urls.count) 張。L 為 Oklab。分散＝各張中位 L 的標準差；過曝＝接近純白（L≥0.97）；更糟＝過曝 +2% 或死黑 +4%（相對原圖）；Look 強度照批次分組。")
        print("名稱        中位L  分散   低L分散 高L分散  過曝平均 過曝最大 死黑最大 色偏平均 色偏最大 更糟張數")
        for row in rows {
            let s = row.stats
            func sd(_ v: [Double]) -> Double {
                let m = v.reduce(0, +) / Double(v.count)
                return (v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(v.count)).squareRoot()
            }
            let worseCount = zip(s, original).filter { worse($0, than: $1) }.count
            let mean = { (v: [Double]) in v.reduce(0, +) / Double(v.count) }
            print(String(format: "%@ %.3f  %.3f  %.3f   %.3f    %5.2f%%   %5.2f%%   %5.2f%%   %5.2f   %5.2f    %d",
                         row.name.padding(toLength: 6, withPad: "　", startingAt: 0),
                         mean(s.map(\.medianL)), sd(s.map(\.medianL)), sd(s.map(\.lowL)), sd(s.map(\.highL)),
                         mean(s.map(\.clipped)) * 100, (s.map(\.clipped).max() ?? 0) * 100,
                         (s.map(\.crushed).max() ?? 0) * 100, mean(s.map(\.cast)), s.map(\.cast).max() ?? 0, worseCount))
        }
    }
}
