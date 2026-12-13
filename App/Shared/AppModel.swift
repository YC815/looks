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

    func open(urls: [URL], applying options: LaunchOptions? = nil) {
        let photos = PhotoLoader.expand(urls)
        guard !photos.isEmpty else { return }
        let s = EditSession(urls: photos, library: library)
        s.store = store
        apply(options, to: s)
        session = s
        s.startAnalysis()
        adoptSample(from: s)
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

    func startExport() {
        guard let s = session else { return }
        s.step = .export
        if s.export == nil || s.export?.isRunning == false && !(s.export?.isFinished ?? false) { s.beginExport() }
    }
}
