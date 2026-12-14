import SwiftUI
import AppKit
import LooksEngine

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        ZStack {
            if let session = model.session {
                EditorView(session: session)
                    .looksDarkSurface()
                    .id(session.id)
            } else {
                HomeView()
            }
        }
        .frame(minWidth: 1100, minHeight: 700)
        .looksDarkSurface()
        .onAppear { NSApp.appearance = NSAppearance(named: .darkAqua) }
        .onOpenURL { model.open(urls: [$0]) }
        .alert("沒有可用的照片", isPresented: $model.noPhotos) {
            Button("好") {}
        } message: { Text("支援 HEIC、JPEG、PNG。") }
        .confirmationDialog("未完成已滿 \(SessionStore.limit) 個", isPresented: Binding(
            get: { model.pendingOpen != nil }, set: { if !$0 { model.cancelPendingOpen() } }), titleVisibility: .visible) {
            Button("捨棄最舊的，開始新的", role: .destructive) { model.confirmPendingOpen() }
            Button("取消", role: .cancel) {}
        } message: {
            if let old = model.unfinished.last {
                Text("最舊的是 \(old.photos.count) 張，\(old.savedAt.formatted(.relative(presentation: .named).locale(Locale(identifier: "zh-Hant"))))存的。")
            }
        }
        .alert("讀不懂這個檔", isPresented: $model.importFailed) { Button("好") {} }
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .lookDetail(let id): LookDetailView(lookID: id).looksDarkSurface()
            case .newLook: NewLookView().looksDarkSurface()
            case .saveLook: SaveLookView().looksDarkSurface()
            }
        }
    }
}

extension EditSession {
    /// 存檔頁的目的地列：只選資料夾，不開始存。之後按「存」才寫到那裡。
    func chooseExportFolder() {
        guard let folder = FilePicker.chooseFolder() else { return }
        exportDirectory = folder
    }

    func exportToChosenFolder() {
        guard let folder = FilePicker.chooseFolder() else { return }
        step = .export
        beginExport(directory: folder)
    }
}
