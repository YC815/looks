import SwiftUI
import CoreImage
import LooksEngine

/// 新增 Look 的四條路的運算：單張相近、成對前後圖、色卡往返、.cube。
@MainActor
@Observable
final class PhoneNewLookModel {
    enum Mode { case menu, similar, paired, hald }

    var mode: Mode = .menu
    var look: Look?
    var reference: CGImage?
    var result: CGImage?
    var report: FitReport?
    var error: String?
    var warnings: [String] = []
    var busy = false
    var name = ""
    var before: [URL] = []
    var after: [URL] = []
    var haldSaved = false
    /// 預設名稱不跟現有 Look 重名（由畫面接上 Look 庫）。
    var uniqueName: (String) -> String = { $0 }

    func reset() { look = nil; reference = nil; result = nil; report = nil; error = nil; warnings = []; busy = false }

    private func finish(_ look: Look, sample: SampleImage) async {
        name = uniqueName(look.name)
        self.look = look
        result = await Task.detached { RenderEngine.shared.thumbnail(of: sample, look: look, edge: 560) }.value
    }

    func similar(url: URL, sample: SampleImage) async {
        reset(); busy = true
        reference = PhotoLoader.thumbnail(url, edge: 560)
        let base = "相近"
        let fitted = await Task.detached { () -> Look? in
            guard let image = try? ImageLoader.load(url) else { return nil }
            return try? SimilarLook.fit(reference: image, name: base)
        }.value
        busy = false
        guard var fitted else { error = "讀不懂這張"; return }
        fitted.name = "相近"
        await finish(fitted, sample: sample)
    }

    func paired(sample: SampleImage) async {
        reset()
        guard !before.isEmpty, before.count == after.count else { error = "張數要一樣"; return }
        busy = true
        let (b, a) = (before, after)
        let outcome = await Task.detached { () -> Result<(CubeLUT, FitReport), Error> in
            do {
                let pairs = try zip(b, a).map { (before: try ImageLoader.load($0), after: try ImageLoader.load($1)) }
                return .success(try PairedFit.fit(pairs: pairs))
            } catch { return .failure(error) }
        }.value
        busy = false
        guard case .success(let (lut, report)) = outcome else { error = "這兩張對不上"; return }
        self.report = report
        var look = Look(name: "成對擷取")
        look.baseLUT = lut
        await finish(look, sample: sample)
    }

    func hald(url: URL, sample: SampleImage) async {
        reset(); busy = true
        let extraction = await Task.detached { () -> HaldCLUT.Extraction? in
            guard let image = try? ImageLoader.load(url) else { return nil }
            return try? HaldCLUT.extract(from: image)
        }.value
        busy = false
        guard let extraction else { error = "讀不懂這個檔"; return }
        warnings = extraction.issues.map(Self.label)
        var look = Look(name: "色卡")
        look.baseLUT = extraction.lut
        await finish(look, sample: sample)
    }

    func cube(url: URL, sample: SampleImage) async {
        reset(); busy = true
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let lut = await Task.detached { () -> CubeLUT? in
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  let parsed = try? CubeLUT.parse(text) else { return nil }
            return parsed.resampled()
        }.value
        busy = false
        guard let lut else { error = "讀不懂這個檔"; return }
        var look = Look(name: url.deletingPathExtension().lastPathComponent)
        look.baseLUT = lut
        await finish(look, sample: sample)
    }

    static func label(_ issue: HaldCLUT.Issue) -> String {
        switch issue {
        case .scaled: "被縮放過"
        case .cropped: "被裁切過"
        case .noisy: "有顆粒"
        case .spatialDistortion: "有暗角"
        }
    }
}
