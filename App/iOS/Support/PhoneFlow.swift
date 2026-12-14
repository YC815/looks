import SwiftUI
import LooksEngine

/// iPhone 版自己的流程狀態（共用的 `AppModel` 沒有的部分）。
@MainActor
@Observable
final class PhoneFlow {
    /// 正在「編輯 Look」的工作階段（用範例圖調 Look 本身，不存照片）。
    var lookEditSessionID: UUID?
    var importing = false
    /// 「存成 Look」的命名提示（系統提示框：鍵盤與按鈕一起出現，位置不跳）。
    var namingLook = false
    var lookName = ""
    /// 命名存好後接著去存檔頁（從「存檔」流程來的）。
    var exportAfterNaming = false
    var importError: String?
    /// 批次校正時使用者實際點進去看過的照片。
    var seen: Set<UUID> = []
    /// 批次縮圖的多選模式。
    var selecting = false
    var picked: Set<UUID> = []
    /// 各工具目前選的參數（抽屜只顯示這一根滑桿）。
    var param: [String: String] = [:]

    func tap(_ id: UUID) { if picked.contains(id) { picked.remove(id) } else { picked.insert(id) }; Haptics.snap() }

    func beginNamingLook(_ s: EditSession, model: AppModel, thenExport: Bool) {
        lookName = model.library.suggestedName(from: model.library.item(s.activeSourceID))
        exportAfterNaming = thenExport
        namingLook = true
    }

    func isLookEdit(_ s: EditSession) -> Bool { lookEditSessionID == s.id }

    /// 用範例圖開一個步驟二工作階段，套上這個 Look。
    func startLookEdit(_ item: LookItem, model: AppModel) {
        let url = Self.sampleFile(model: model)
        var o = LaunchOptions(arguments: [])
        o.look = item.name
        o.step = .look
        model.open(urls: [url], applying: o, persist: false)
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

    /// 存完離開工作階段回首頁，不留「未完成」。
    func finishSession(model: AppModel) {
        let id = model.session?.id
        model.session?.saveTask?.cancel()
        model.session = nil
        if let id { model.discardUnfinished(id) }
        lookEditSessionID = nil
        PhotoImporter.cleanup(keeping: model.keptPhotoPaths)
    }
}
