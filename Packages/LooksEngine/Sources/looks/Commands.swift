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

    // MARK: look-distance

    /// 每個 Look 與「校正後」的平均 Oklab 色差，以及 Look 兩兩之間的色差（跨所有照片平均）。
    static func lookDistance(input: URL, looks folder: URL?) throws {
        let urls = try ImageLoader.imageURLs(in: input)
        let looks = try folder.map(loadLooks) ?? BuiltinLooks.all
        guard !urls.isEmpty, !looks.isEmpty else { print("沒有照片或沒有 Look"); return }
        let analyzer = PhotoAnalyzer()
        let renderer = Renderer()
        let n = looks.count
        var toBase = [Double](repeating: 0, count: n)
        var minBase = [Double](repeating: .infinity, count: n)
        var pair = [[Double]](repeating: [Double](repeating: 0, count: n), count: n)
        for url in urls {
            let photo = try LoadedPhoto(url, maxEdge: 300)
            let analysis = photo.analyze(analyzer)
            func render(_ look: Look) -> CIImage {
                renderer.render(photo.image, correction: analysis.correction, look: look,
                                application: LookApplication(), delta: nil, masks: analysis.masks)
            }
            let base = render(.neutral)
            let rendered = looks.map(render)
            for i in 0..<n {
                let d = try LookDistance.meanDeltaE(rendered[i], base)
                toBase[i] += d
                minBase[i] = min(minBase[i], d)
                for j in (i + 1)..<n { pair[i][j] += try LookDistance.meanDeltaE(rendered[i], rendered[j]) }
            }
        }
        let count = Double(urls.count)
        func pad(_ s: String, _ w: Int) -> String { s + String(repeating: " ", count: max(0, w - s.count * 2 + s.filter(\.isASCII).count)) }
        print("照片 \(urls.count) 張。ΔE = Oklab 距離 ×100，逐像素平均。")
        print("\n與校正後的色差（平均／最小一張）")
        for i in 0..<n { print("  \(pad(looks[i].name, 8))\(String(format: "%6.2f  %6.2f", toBase[i] / count, minBase[i]))") }
        print("\nLook 兩兩色差（平均）")
        print("  " + pad("", 8) + looks.map { pad($0.name, 8) }.joined())
        for i in 0..<n {
            let row = (0..<n).map { j in
                i == j ? pad("-", 8) : pad(String(format: "%.2f", (i < j ? pair[i][j] : pair[j][i]) / count), 8)
            }
            print("  " + pad(looks[i].name, 8) + row.joined())
        }
        let offDiagonal = (0..<n).flatMap { i in ((i + 1)..<n).map { pair[i][$0] / count } }
        print("\n最小與校正後色差 \(String(format: "%.2f", (toBase.map { $0 / count }).min() ?? 0))，最小兩兩色差 \(String(format: "%.2f", offDiagonal.min() ?? 0))")
    }

    // MARK: neutral-dark

    /// 每張照片、每個內建 Look：校正後近中性深色像素的彩度變化（平均彩度 ×100，括號內 p95）。
    static func neutralDark(input: URL) throws {
        let urls = try ImageLoader.imageURLs(in: input)
        let analyzer = PhotoAnalyzer(), renderer = Renderer()
        let looks = BuiltinLooks.all
        print("近中性深色像素（校正後 L<0.45、彩度<0.04）的 Oklab 彩度 ×100：校正後 → 各 Look 平均（p95）")
        var sums = [Double](repeating: 0, count: looks.count + 1)
        var count = 0.0
        for url in urls {
            let photo = try LoadedPhoto(url, maxEdge: 600)
            let analysis = photo.analyze(analyzer)
            func render(_ look: Look) -> CIImage {
                renderer.render(photo.image, correction: analysis.correction, look: look,
                                application: LookApplication(), delta: nil, masks: analysis.masks)
            }
            let base = render(.neutral)
            var line = url.deletingPathExtension().lastPathComponent
            var baseChroma = 0.0
            var cols: [String] = []
            for (i, look) in looks.enumerated() {
                let s = try NeutralDarkStats.measure(base: base, rendered: render(look))
                baseChroma = s.baseChroma
                sums[i + 1] += s.chroma * 100
                cols.append(String(format: "%@ %.1f(%.1f)", look.name, s.chroma * 100, s.chromaP95 * 100))
            }
            sums[0] += baseChroma * 100; count += 1
            line += String(format: "  基準 %.1f  ", baseChroma * 100) + cols.joined(separator: "  ")
            print(line)
        }
        print("平均  基準 \(String(format: "%.2f", sums[0] / count))  " + looks.enumerated().map {
            "\($1.name) \(String(format: "%.2f", sums[$0 + 1] / count))" }.joined(separator: "  "))
    }

    // MARK: probe

    /// 量某區域（正規化座標，左上為原點）在 原圖／校正後／每個內建 Look 的 Oklab 統計，並輸出放大並排的裁切圖。
    static func probe(photo url: URL, rect r: [Double], output: URL) throws {
        let photo = try LoadedPhoto(url, maxEdge: 1600)
        let analysis = photo.analyze(PhotoAnalyzer())
        let renderer = Renderer()
        let ext = photo.image.extent
        func render(_ look: Look?) -> CIImage {
            guard let look else { return photo.image }
            return renderer.render(photo.image, correction: analysis.correction, look: look,
                                   application: LookApplication(), delta: nil, masks: analysis.masks)
        }
        let items: [(String, Look?)] = [("原圖", nil), ("校正後", .neutral)] + BuiltinLooks.all.map { ($0.name, $0) }
        let crop = CGRect(x: ext.minX + r[0] * ext.width, y: ext.minY + (1 - r[3]) * ext.height,
                          width: (r[2] - r[0]) * ext.width, height: (r[3] - r[1]) * ext.height)
        var cells: [CIImage] = []
        for (name, look) in items {
            let img = render(look)
            let s = try RegionStats.measure(img, x0: r[0], y0: r[1], x1: r[2], y1: r[3], maxSide: 1600)
            print(String(format: "%@ L %.3f  平均彩度 %.4f  色偏 %.4f @ %.0f°", name, s.lightness, s.meanChroma, s.castChroma, s.castHue))
            let scale = 400 / max(crop.width, crop.height)
            cells.append(img.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale)))
        }
        let cell = cells[0].extent
        let sheet = grid(cells, cell: cell)
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ImageExporter.jpeg(sheet, context: Renderer.makeContext()).write(to: output)
        print("已輸出 \(output.path)（原圖、校正後、\(BuiltinLooks.all.map(\.name).joined(separator: "、"))）")
    }

    // MARK: 參考圖

    static func similar(reference: URL, output: URL) throws {
        let look = try SimilarLook.fit(reference: try ImageLoader.load(reference),
                                       name: reference.deletingPathExtension().lastPathComponent)
        try LookFile.write(look, to: output)
        print("已輸出 \(output.path)")
    }

    /// 每張參考圖一張對照圖：參考圖｜前 3 張測試照片套上由參考圖推出的 Look。每格為 `cellEdge` 的方格，等比縮放置中，底色黑。
    static func similarSheet(references: URL, photos: URL, output: URL, cellEdge: Double) throws {
        let refURLs = try ImageLoader.imageURLs(in: references)
        let photoURLs = Array(try ImageLoader.imageURLs(in: photos).prefix(3))
        guard !refURLs.isEmpty, !photoURLs.isEmpty else { print("沒有參考圖或測試照片"); return }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let analyzer = PhotoAnalyzer()
        let renderer = Renderer()
        let context = Renderer.makeContext()
        let loaded = try photoURLs.map { try LoadedPhoto($0, maxEdge: cellEdge) }
        let analyses = loaded.map { $0.analyze(analyzer) }
        let box = CGRect(x: 0, y: 0, width: cellEdge, height: cellEdge)
        func cell(_ image: CIImage) -> CIImage {
            let e = image.extent
            let s = min(cellEdge / e.width, cellEdge / e.height)
            let scaled = image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
                .transformed(by: CGAffineTransform(scaleX: s, y: s))
            let dx = (cellEdge - e.width * s) / 2, dy = (cellEdge - e.height * s) / 2
            return scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy))
                .composited(over: CIImage(color: .black).cropped(to: box)).cropped(to: box)
        }
        for refURL in refURLs {
            let look = try SimilarLook.fit(reference: try ImageLoader.load(refURL),
                                           name: refURL.deletingPathExtension().lastPathComponent)
            var cells = [cell(try LoadedPhoto(refURL, maxEdge: cellEdge).image)]
            for (photo, analysis) in zip(loaded, analyses) {
                cells.append(cell(renderer.render(photo.image, correction: analysis.correction, look: look,
                                                  application: LookApplication(), delta: nil, masks: analysis.masks)))
            }
            let name = refURL.deletingPathExtension().lastPathComponent + ".jpg"
            try ImageExporter.jpeg(grid(cells, cell: box), context: context).write(to: output.appendingPathComponent(name))
            print("已輸出 \(name)")
        }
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
