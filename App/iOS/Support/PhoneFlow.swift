import SwiftUI
import LooksEngine

/// iPhone 版自己的流程狀態（共用的 `AppModel` 沒有的部分）。
@MainActor
@Observable
final class PhoneFlow {
    /// 正在「編輯 Look」的工作階段（用範例圖調 Look 本身，不存照片）。
    var lookEditSessionID: UUID?
    var importing = false
    var importError: String?
    /// 批次校正時使用者實際點進去看過的照片。
    var seen: Set<UUID> = []
    /// 批次縮圖的多選模式。
    var selecting = false
    var picked: Set<UUID> = []
    /// 各工具目前選的參數（抽屜只顯示這一根滑桿）。
    var param: [String: String] = [:]

    func tap(_ id: UUID) { if picked.contains(id) { picked.remove(id) } else { picked.insert(id) }; Haptics.snap() }

    func isLookEdit(_ s: EditSession) -> Bool { lookEditSessionID == s.id }

    /// 用範例圖開一個步驟二工作階段，套上這個 Look。
    func startLookEdit(_ item: LookItem, model: AppModel) {
        let url = Self.sampleFile(model: model)
        var o = LaunchOptions(arguments: [])
        o.look = item.name
        o.step = .look
        model.open(urls: [url], applying: o)
        model.session?.store = nil
        lookEditSessionID = model.session?.id
    }

    /// 最近一次編輯的照片縮圖；沒有就用內建範例圖。
    static func sampleFile(model: AppModel) -> URL {
        if FileManager.default.fileExists(atPath: AppModel.sampleURL.path) { return AppModel.sampleURL }
        let url = PhotoImporter.directory.appendingPathComponent("sample-fake.png")
        if !FileManager.default.fileExists(atPath: url.path),
           let data = ThumbnailCodec.png(FakeData.scene(width: 900, height: 600)) {
            try? data.write(to: url)
        }
        return url
    }

    /// 在目前的工作階段加照片：快照加上新照片後重建，分組重新算，其餘編輯保留。
    func addPhotos(_ urls: [URL], model: AppModel) {
        guard let old = model.session, !urls.isEmpty else { return }
        var snap = old.snapshot()
        snap.photos += urls.map { .init(id: UUID(), path: $0.path) }
        snap.state.groups = []
        snap.representativeIDs = []
        old.saveTask?.cancel()
        let s = EditSession.restore(snap, library: model.library, store: model.store)
        s.tool = old.tool
        s.mixerBand = old.mixerBand
        s.wheelZone = old.wheelZone
        s.maskKind = old.maskKind
        model.session = s
        s.scheduleRender()
        s.startAnalysis()
        s.scheduleSave()
    }

    /// 存完離開工作階段回首頁，不留「未完成」。
    func finishSession(model: AppModel) {
        model.session?.saveTask?.cancel()
        model.session = nil
        model.discardUnfinished()
        lookEditSessionID = nil
        PhotoImporter.cleanup(keeping: [])
    }
}
