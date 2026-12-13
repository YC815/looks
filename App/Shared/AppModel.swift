import CoreGraphics
import CoreImage
import Foundation
import LooksEngine
import Observation

enum AppSheet: Identifiable, Equatable {
    case lookDetail(UUID)
    case newLook
    case saveLook
    var id: String {
        switch self {
        case .lookDetail(let id): "detail.\(id)"
        case .newLook: "new"
        case .saveLook: "save"
        }
    }
}

@MainActor
@Observable
final class AppModel {
    let library: LookLibrary
    let store: SessionStore
    var session: EditSession?
    var sheet: AppSheet?
    var unfinished: SessionSnapshot?
    var sample = SampleImage.fake()
    var launch: LaunchOptions
    /// 匯入的 `.look` 讀不懂時為 true，畫面層顯示一次提示後復位。
    var importFailed = false
    /// 拿到的東西裡沒有可用的照片時為 true。
    var noPhotos = false

    init(library: LookLibrary = LookLibrary(), store: SessionStore = SessionStore(),
         launch: LaunchOptions = LaunchOptions()) {
        self.library = library
        self.store = store
        self.launch = launch
        unfinished = store.read()
        if let cg = ThumbnailCodec.read(Self.sampleURL) { sample = SampleImage(image: CIImage(cgImage: cg)) }
        library.refreshThumbnails(sample: sample)
        if launch.isActive { open(urls: launch.open, applying: launch) }
    }

    static var sampleURL: URL {
        SessionStore.defaultURL.deletingLastPathComponent().appendingPathComponent("sample.png")
    }

    // MARK: 開啟與關閉

    /// 編輯中再拿到照片：加進目前這一批，不開新的把手上的工作蓋掉。
    func addToSession(urls: [URL]) {
        guard let s = session else { open(urls: urls); return }
        let looks = urls.filter { $0.pathExtension.lowercased() == LookFile.fileExtension }
        if !looks.isEmpty { importLooks(looks) }
        let photos = PhotoLoader.expand(urls.filter { !looks.contains($0) })
        if photos.isEmpty && looks.isEmpty { noPhotos = true }
        s.addPhotos(photos)
    }

    func open(urls: [URL], applying options: LaunchOptions? = nil) {
        let looks = urls.filter { $0.pathExtension.lowercased() == LookFile.fileExtension }
        if !looks.isEmpty { importLooks(looks) }
        let photos = PhotoLoader.expand(urls.filter { !looks.contains($0) })
        guard !photos.isEmpty else {
            if looks.isEmpty { noPhotos = true }
            return
        }
        let s = EditSession(urls: photos, library: library)
        s.store = store
        apply(options, to: s)
        session = s
        s.startAnalysis()
        adoptSample(from: s)
    }

    /// 匯入 `.look`。成功就打開最後一個的詳情；讀不懂的回傳失敗數，由畫面層提示。
    @discardableResult
    func importLooks(_ urls: [URL]) -> Int {
        var last: LookItem?
        var failed = 0
        for url in urls {
            if let item = try? library.importFile(url) { last = item } else { failed += 1 }
        }
        if let last {
            library.refreshThumbnails(sample: sample)
            sheet = .lookDetail(last.id)
        }
        if failed > 0 { importFailed = true }
        return failed
    }

    func resume() {
        guard let snap = unfinished else { return }
        let s = EditSession.restore(snap, library: library, store: store)
        session = s
        s.startAnalysis()
        adoptSample(from: s)
    }

    func discardUnfinished() {
        store.clear()
        unfinished = nil
    }

    func closeSession() {
        session?.saveNow()
        session = nil
        unfinished = store.read()
    }

    func finishedExport() {
        store.clear()
        unfinished = nil
    }

    private func apply(_ o: LaunchOptions?, to s: EditSession) {
        guard let o else { return }
        if let name = o.look, let item = library.all.first(where: { $0.name == name }) { s.applyLook(item) }
        if let v = o.intensity { s.setKnob(.strength, v) }
        if let step = o.step { s.step = step }
        if let tool = o.tool { s.step = .look; s.tool = tool }
        if o.wall { s.showWall = true }
        if let i = o.current, s.photos.indices.contains(i) { s.select(s.photos[i].id) }
    }

    /// Look 縮圖與詳情用的範例圖：用第一張分析完的照片。
    private func adoptSample(from s: EditSession) {
        Task { [weak self] in
            for _ in 0..<120 {
                try? await Task.sleep(for: .milliseconds(500))
                if let e = s.photos.first(where: { $0.status == .ready }), let sample = e.sample {
                    self?.sample = sample
                    if let cg = RenderEngine.shared.cgImage(sample.image), let data = ThumbnailCodec.png(cg) {
                        try? data.write(to: Self.sampleURL)
                    }
                    self?.library.refreshThumbnails(sample: sample, force: true)
                    return
                }
            }
        }
    }

    // MARK: 命令

    /// 編輯中、有東西可存成 Look。
    var canSaveLook: Bool {
        guard let s = session, s.step == .look else { return false }
        return s.lookModified || (s.activeSourceID == nil && !s.activeLook.isIdentity)
    }

    func startExport() {
        guard let s = session else { return }
        // 第一次只進存檔頁讓人確認；已在存檔頁再按才開始寫。
        guard s.step == .export else { s.step = .export; return }
        guard s.export?.isRunning != true, s.currentExport?.isFinished != true, !s.isAnalyzing else { return }
        s.beginExport()
    }
}
