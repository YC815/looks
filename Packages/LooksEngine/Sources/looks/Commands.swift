import CoreImage
import Foundation
import LooksEngine

/// 一張照片分析所需的全部輸入。
struct LoadedPhoto {
    let url: URL
    let image: CIImage
    let metadata: PhotoMetadata
    let skyMatte: CIImage?

    init(_ url: URL, maxEdge: Double? = nil) throws {
        self.url = url
        var image = try ImageLoader.load(url)
        var matte = EmbeddedSkyMatte.load(from: url)
        if let maxEdge, max(image.extent.width, image.extent.height) > maxEdge {
            let scale = maxEdge / max(image.extent.width, image.extent.height)
            let origin = image.extent.origin
            image = image.transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
                .applyingFilter("CILanczosScaleTransform",
                                parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
            image = image.cropped(to: image.extent.integral)
            matte = nil
        }
        self.image = image
        self.metadata = PhotoMetadata.read(from: url)
        self.skyMatte = matte
    }

    func analyze(_ analyzer: PhotoAnalyzer) -> PhotoAnalysis {
        analyzer.analyze(image, metadata: metadata, skyMatte: skyMatte)
    }
}

enum Commands {
    // MARK: analyze

    struct PhotoReport: Encodable {
        let file: String
        let correction: Correction
        let confidence: Double
        let flags: [String]
        let group: String
        let representative: Bool
        let diagnostics: [String: Double]
    }

    struct Report: Encodable {
        let photos: [PhotoReport]
        let groups: [GroupReport]
    }

    struct GroupReport: Encodable {
        let label: String
        let strengthScale: Double
        let files: [String]
    }

    static func analyze(folder: URL, output: URL) throws {
        let urls = try ImageLoader.imageURLs(in: folder)
        let analyzer = PhotoAnalyzer()
        var inputs: [BatchInput] = []
        var analyses: [UUID: PhotoAnalysis] = [:]
        var names: [UUID: String] = [:]
        for url in urls {
            let photo = try LoadedPhoto(url, maxEdge: 1600)
            let id = UUID()
            let analysis = photo.analyze(analyzer)
            inputs.append(BatchInput(id: id, analysis: analysis))
            analyses[id] = analysis
            names[id] = url.lastPathComponent
            print("分析 \(url.lastPathComponent)")
        }
        let batch = BatchAnalyzer().analyze(inputs)
        var groupOf: [UUID: String] = [:]
        for group in batch.groups { for id in group.photoIDs { groupOf[id] = group.label } }
        let photos = inputs.map { input -> PhotoReport in
            let correction = batch.corrections[input.id] ?? input.analysis.correction
            return PhotoReport(
                file: names[input.id] ?? "", correction: correction, confidence: correction.confidence,
                flags: correction.flags.map(\.rawValue), group: groupOf[input.id] ?? "",
                representative: batch.representativeIDs.contains(input.id),
                diagnostics: analyses[input.id]?.diagnostics ?? [:])
        }
        let groups = batch.groups.map { g in
            GroupReport(label: g.label, strengthScale: g.strengthScale, files: g.photoIDs.compactMap { names[$0] })
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(Report(photos: photos, groups: groups)).write(to: output)
        print("已輸出 \(output.path)")
    }

    // MARK: contact-sheet

    static let columns = 4

    static func contactSheet(input: URL, output: URL, looks folder: URL?, cellEdge: Double) throws {
        let urls = try ImageLoader.imageURLs(in: input)
        if urls.isEmpty {
            print("沒有找到照片（HEIC／JPEG／PNG）：\(input.path)")
            return
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let looks = try folder.map(loadLooks) ?? []
        let analyzer = PhotoAnalyzer()
        let renderer = Renderer()
        let context = Renderer.makeContext()
        for url in urls {
            let photo = try LoadedPhoto(url, maxEdge: cellEdge)
            let analysis = photo.analyze(analyzer)
            func render(_ look: Look, corrected: Bool) -> CIImage {
                renderer.render(photo.image, correction: corrected ? analysis.correction : .neutral, look: look,
                                application: LookApplication(), delta: nil, masks: analysis.masks)
            }
            var cells = [photo.image, render(.neutral, corrected: true)]
            cells += looks.map { render($0, corrected: true) }
            let sheet = grid(cells, cell: photo.image.extent)
            let name = url.deletingPathExtension().lastPathComponent + ".jpg"
            try ImageExporter.jpeg(sheet, context: context).write(to: output.appendingPathComponent(name))
            print("已輸出 \(name)（\(analysis.correction.flags.map(\.rawValue).joined(separator: ","))）")
        }
    }

    static func loadLooks(_ folder: URL) throws -> [Look] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == LookFile.fileExtension }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map(LookFile.read)
    }

    /// 每格同尺寸，每列 `columns` 格；底色黑。
    static func grid(_ cells: [CIImage], cell: CGRect) -> CIImage {
        let w = cell.width, h = cell.height
        let cols = min(columns, cells.count)
        let rows = (cells.count + cols - 1) / cols
        let canvas = CGRect(x: 0, y: 0, width: w * Double(cols), height: h * Double(rows))
        var sheet = CIImage(color: .black).cropped(to: canvas)
        for (i, image) in cells.enumerated() {
            let x = Double(i % cols) * w - image.extent.minX
            let y = Double(rows - 1 - i / cols) * h - image.extent.minY
            sheet = image.transformed(by: CGAffineTransform(translationX: x, y: y)).composited(over: sheet)
        }
        return sheet.cropped(to: canvas)
    }

    // MARK: 參考圖

    static func similar(reference: URL, output: URL) throws {
        let look = try SimilarLook.fit(reference: try ImageLoader.load(reference),
                                       name: reference.deletingPathExtension().lastPathComponent)
        try LookFile.write(look, to: output)
        print("已輸出 \(output.path)")
    }

    static func haldExtract(chart: URL, output: URL) throws {
        let result = try HaldCLUT.extract(from: try ImageLoader.load(chart))
        for issue in result.issues { print("注意：\(issue)") }
        var look = Look(name: chart.deletingPathExtension().lastPathComponent)
        look.baseLUT = result.lut
        try LookFile.write(look, to: output)
        print("已輸出 \(output.path)")
    }

    static func pairFit(before: URL, after: URL, output: URL) throws {
        let (lut, report) = try PairedFit.fit(pairs: [(try ImageLoader.load(before), try ImageLoader.load(after))])
        print("留一驗證 ΔE 平均 \(report.leaveOutMeanDeltaE)、p95 \(report.leaveOutP95DeltaE)，涵蓋 \(report.coverage)")
        var look = Look(name: after.deletingPathExtension().lastPathComponent)
        look.baseLUT = lut
        try LookFile.write(look, to: output)
        print("已輸出 \(output.path)")
    }

    // MARK: render

    static func render(photo url: URL, look lookURL: URL, output: URL) throws {
        let photo = try LoadedPhoto(url)
        let analysis = photo.analyze(PhotoAnalyzer())
        let look = try LookFile.read(lookURL)
        let rendered = Renderer().render(photo.image, correction: analysis.correction, look: look,
                                         application: LookApplication(), delta: nil, masks: analysis.masks)
        try ImageExporter.writeHEIC(rendered, to: output, context: Renderer.makeContext())
        print("已輸出 \(output.path)")
    }
}
