import SwiftUI
import LooksEngine

/// 編輯流程的外殼：頂列加上依步驟換的內容。
struct EditorScreen: View {
    let session: EditSession
    @Environment(AppModel.self) private var model
    @Environment(PhoneFlow.self) private var flow
    @State private var saveChoice = false

    var body: some View {
        VStack(spacing: 0) {
            EditorTopBar(session: session, onSave: requestSave)
            content
        }
        .background(Tokens.Palette.background.ignoresSafeArea())
        .background { MultiTapHost(onUndo: { session.undo(); Haptics.snap() }, onRedo: { session.redo(); Haptics.snap() }) }
        .task {
            session.scheduleRender()
            if session.step == .correction && session.isBatch && !session.restored { session.showWall = true }
        }
        .confirmationDialog("存成 Look", isPresented: $saveChoice, titleVisibility: .hidden) { saveChoices }
    }

    @ViewBuilder private var content: some View {
        switch session.step {
        case .correction:
            if session.isBatch && session.showWall { CorrectionOverview(session: session) } else { CorrectionScreen(session: session) }
        case .look:
            LookScreen(session: session)
        case .export:
            ExportScreen(session: session)
        }
    }

    // MARK: 存檔

    private var sourceItem: LookItem? { session.library.item(session.activeSourceID) }

    private func requestSave() {
        if flow.isLookEdit(session) || session.lookModified { saveChoice = true } else { goExport() }
    }

    @ViewBuilder private var saveChoices: some View {
        if let item = sourceItem, !item.isBuiltin {
            Button("更新這個 Look") { update(item) }
        }
        Button("另存新的 Look") { flow.beginNamingLook(session, model: model, thenExport: true) }
        if !flow.isLookEdit(session) {
            Button("只用在這次") { goExport() }
        }
        Button("取消", role: .cancel) {}
    }

    private func update(_ item: LookItem) {
        var look = session.activeLook
        look.id = item.id
        look.name = item.name
        try? session.library.save(look)
        session.adoptSaved(look)
        session.invalidateLookThumbs()
        model.library.refreshThumbnails(sample: model.sample)
        if flow.isLookEdit(session) {
            flow.lookEditSessionID = nil
            model.closeSession()
        } else {
            goExport()
        }
    }

    private func goExport() {
        session.step = .export
        session.showWall = false
    }
}
