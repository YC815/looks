import SwiftUI
import CoreImage
import UniformTypeIdentifiers
import LooksEngine

@MainActor
@Observable
final class NewLookModel {
    enum Mode { case menu, similar, paired, hald, cube }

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

    func reset() { look = nil; reference = nil; result = nil; report = nil; error = nil; warnings = []; busy = false }

    private func finish(_ look: Look, sample: SampleImage) async {
        name = look.name
        self.look = look
        result = await Task.detached { RenderEngine.shared.thumbnail(of: sample, look: look, edge: 560) }.value
    }

    func similar(url: URL, sample: SampleImage) async {
        reset(); busy = true
        reference = PhotoLoader.thumbnail(url, edge: 560)
        let base = url.deletingPathExtension().lastPathComponent
        let fitted = await Task.detached { () -> Look? in
            guard let image = try? ImageLoader.load(url) else { return nil }
            return try? SimilarLook.fit(reference: image, name: base)
        }.value
        busy = false
        guard let fitted else { error = "讀不懂這張"; return }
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
        switch outcome {
        case .failure: error = "這兩張對不上"
        case .success(let (lut, report)):
            self.report = report
            var look = Look(name: "成對擷取")
            look.baseLUT = lut
            await finish(look, sample: sample)
        }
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
        var look = Look(name: url.deletingPathExtension().lastPathComponent)
        look.baseLUT = extraction.lut
        await finish(look, sample: sample)
    }

    func cube(url: URL, sample: SampleImage) async {
        reset(); busy = true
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

/// 新增 Look 的四條路。
struct NewLookView: View {
    @Environment(AppModel.self) private var model
    @State private var m = NewLookModel()

    var body: some View {
        VStack(spacing: 18) {
            header
            switch m.mode {
            case .menu: menu
            case .similar: similar
            case .paired: paired
            case .hald: hald
            case .cube: cube
            }
            if m.look != nil { saveBar }
        }
        .padding(24)
        .frame(width: 600)
        .animation(Tokens.Motion.fade, value: m.mode)
    }

    private var header: some View {
        HStack {
            if m.mode != .menu {
                Button { m.mode = .menu; m.reset() } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("返回").accessibilityIdentifier("new.back")
            }
            Text("新增 Look").font(.title3.weight(.semibold))
            Spacer()
            Button { model.sheet = nil } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                .buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut(.cancelAction)
                .accessibilityLabel("關閉").accessibilityIdentifier("new.close")
        }
    }

    // MARK: 選單

    private var menu: some View {
        VStack(spacing: 10) {
            row("從照片開始調", "slider.horizontal.3", id: "scratch") {
                let urls = FilePicker.openPhotos()
                guard !urls.isEmpty else { return }
                model.sheet = nil
                var o = LaunchOptions(arguments: [])
                o.step = .look
                model.open(urls: urls, applying: o)
            }
            row("單張相近", "photo", id: "similar") { m.mode = .similar }
            row("成對前後圖", "square.split.2x1", id: "paired") { m.mode = .paired }
            row("色卡往返", "square.grid.3x3", id: "hald") { m.mode = .hald }
            row("匯入 .cube", "cube", id: "cube") { m.mode = .cube }
        }
    }

    private func row(_ title: String, _ symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 20)).frame(width: 32)
                Text(title).font(.system(size: 16, weight: .medium))
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 18).frame(height: 58)
            .background(RoundedRectangle(cornerRadius: 14).fill(.quaternary.opacity(0.5)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("new.\(id)")
    }

    // MARK: 單張相近

    private var similar: some View {
        VStack(spacing: 14) {
            if m.look == nil {
                pickButton("選參考圖", "photo.badge.plus", id: "similar.pick") {
                    if let url = FilePicker.openPhotos(allowsFolders: false, multiple: false).first {
                        Task { await m.similar(url: url, sample: model.sample) }
                    }
                }
            } else {
                HStack(spacing: 12) {
                    picture(m.reference); picture(m.result)
                }
            }
            status
        }
    }

    // MARK: 成對前後圖

    private var paired: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                pairColumn("調色前", "photo", urls: m.before, id: "before") { m.before = FilePicker.openPhotos(allowsFolders: false) }
                flowArrow
                pairColumn("調色後", "wand.and.stars", urls: m.after, id: "after") { m.after = FilePicker.openPhotos(allowsFolders: false) }
            }
            if m.look == nil {
                Button("建立") { Task { await m.paired(sample: model.sample) } }
                    .buttonStyle(.borderedProminent).disabled(m.before.isEmpty || m.before.count != m.after.count || m.busy)
                    .accessibilityIdentifier("paired.fit")
            } else {
                picture(m.result)
                if let r = m.report { patches(r) }
            }
            status
        }
    }

    private func pairColumn(_ title: String, _ symbol: String, urls: [URL], id: String,
                            pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 20, weight: .light))
                Text(title).font(.callout.weight(.medium))
                Text(urls.isEmpty ? "＋" : "\(urls.count) 張").font(.system(size: 20, weight: .semibold).monospacedDigit())
                    .foregroundStyle(urls.isEmpty ? .tertiary : .primary)
            }
            .frame(maxWidth: .infinity, minHeight: 90)
            .background(RoundedRectangle(cornerRadius: 14).fill(.quaternary.opacity(0.5)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title).accessibilityValue("\(urls.count) 張")
        .accessibilityIdentifier("paired.\(id)")
    }

    /// 擬合結果的色塊對照：上實際、下預測。
    private func patches(_ r: FitReport) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 3) {
                ForEach(Array((r.pairs.first?.patches ?? []).enumerated()), id: \.offset) { _, p in
                    VStack(spacing: 0) {
                        Rectangle().fill(Self.color(p.target)).frame(height: 22)
                        Rectangle().fill(Self.color(p.predicted)).frame(height: 22)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                }
            }
            Label(String(format: "%.1f", r.leaveOutMeanDeltaE), systemImage: "plusminus.circle")
                .font(Tokens.Font.value).foregroundStyle(.secondary)
                .help("擬合誤差（ΔE），越小越準")
                .accessibilityLabel("擬合誤差")
                .accessibilityValue(String(format: "%.1f", r.leaveOutMeanDeltaE))
                .accessibilityIdentifier("paired.deltaE")
        }
    }

    /// 色塊的值是 Display P3 編碼的 RGB（引擎擬合用的空間），不是 Lab。
    static func color(_ rgb: SIMD3<Float>) -> Color {
        Color(.displayP3, red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z))
    }

    // MARK: 色卡往返與 .cube

    /// ① 存出色卡圖 → ② 在別的 app 對它套風格 → ③ 把結果拖回來。②不可點，只說明流程。
    private var hald: some View {
        VStack(spacing: 16) {
            HStack(spacing: 10) {
                haldStep(1, "square.and.arrow.up", "存色卡", id: "save", done: m.haldSaved) {
                    if let url = FilePicker.save(name: "Hald", type: .png) {
                        try? HaldCLUT.writeIdentityPNG(to: url)
                        m.haldSaved = true
                    }
                }
                flowArrow
                haldStep(2, "wand.and.stars", "別的 app 調色", id: "edit", done: false, action: nil)
                flowArrow
                haldStep(3, "tray.and.arrow.down", "選回或拖進來", id: "load", done: m.look != nil) { chooseHald() }
                    .dropDestination(for: URL.self) { urls, _ in
                        guard let url = urls.first else { return false }
                        Task { await m.hald(url: url, sample: model.sample) }
                        return true
                    }
            }
            result
        }
    }

    private var flowArrow: some View {
        Image(systemName: "arrow.right").font(.system(size: 14, weight: .bold)).foregroundStyle(.tertiary)
    }

    private func chooseHald() {
        if let url = FilePicker.open(types: [.png, .jpeg, .heic, .tiff]) {
            Task { await m.hald(url: url, sample: model.sample) }
        }
    }

    /// 流程裡的一格：編號角標、圖示、兩三個字。`action` 為 nil 就是只說明、不能點。
    private func haldStep(_ n: Int, _ symbol: String, _ title: String, id: String, done: Bool,
                          action: (() -> Void)?) -> some View {
        let card = VStack(spacing: 8) {
            Image(systemName: done ? "checkmark.circle.fill" : symbol).font(.system(size: 26, weight: .light))
                .foregroundStyle(done ? Tokens.Palette.green : .primary)
            Text(title).font(.callout.weight(.medium))
        }
        .frame(maxWidth: .infinity, minHeight: 108)
        .background(RoundedRectangle(cornerRadius: 14).fill(.quaternary.opacity(action == nil ? 0.25 : 0.5)))
        .overlay(alignment: .topLeading) {
            Text("\(n)").font(.system(size: 11, weight: .bold).monospacedDigit())
                .frame(width: 20, height: 20).background(Circle().fill(.white.opacity(0.18))).padding(8)
        }
        .contentShape(Rectangle())
        if let action {
            return AnyView(Button(action: action) { card }.buttonStyle(.plain)
                .accessibilityLabel(["存色卡圖", "", "選回調好的色卡圖"][n - 1])
                .accessibilityIdentifier("hald.\(id)"))
        }
        return AnyView(card.accessibilityElement(children: .ignore)
            .accessibilityLabel("在別的 app 對色卡圖調色").accessibilityIdentifier("hald.\(id)"))
    }

    private var cube: some View {
        VStack(spacing: 16) {
            pickButton("選 .cube 檔", "cube", id: "cube.pick") {
                if let url = FilePicker.open(types: [.cubeFile, .plainText]) {
                    Task { await m.cube(url: url, sample: model.sample) }
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first else { return false }
                Task { await m.cube(url: url, sample: model.sample) }
                return true
            }
            result
        }
    }

    @ViewBuilder private var result: some View {
        if m.look != nil { picture(m.result) }
        if !m.warnings.isEmpty {
            HStack { ForEach(m.warnings, id: \.self) { w in FlagBadge(text: w, symbol: "exclamationmark.triangle", tone: .caution) } }
        }
        status
    }

    // MARK: 共用

    private func pickButton(_ title: String, _ symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 30, weight: .light))
                Text(title)
            }
            .frame(maxWidth: .infinity, minHeight: 140)
            .background(RoundedRectangle(cornerRadius: 14).fill(.quaternary.opacity(0.5)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("new.\(id)")
    }

    @ViewBuilder private func picture(_ image: CGImage?) -> some View {
        if let image {
            Image(decorative: image, scale: 1).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 12)).frame(maxHeight: 260)
        } else {
            RoundedRectangle(cornerRadius: 12).fill(.quaternary).frame(height: 160)
        }
    }

    @ViewBuilder private var status: some View {
        if m.busy { ProgressView().controlSize(.small) }
        if let e = m.error {
            Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(Tokens.Palette.warning)
                .accessibilityIdentifier("new.error")
        }
    }

    private var saveBar: some View {
        HStack {
            @Bindable var m = m
            TextField("名稱", text: $m.name).textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("new.name")
            Button("儲存") { save() }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(m.name.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("new.save")
        }
    }

    private func save() {
        guard var look = m.look else { return }
        look.id = UUID()
        look.name = m.name.trimmingCharacters(in: .whitespaces)
        guard let item = try? model.library.save(look) else { return }
        model.library.refreshThumbnails(sample: model.sample)
        model.sheet = .lookDetail(item.id)
    }
}
