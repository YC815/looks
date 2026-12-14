import SwiftUI
import LooksEngine

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var flow = PhoneFlow()

    var body: some View {
        @Bindable var model = model
        ZStack {
            if let session = model.session {
                EditorScreen(session: session)
                    .looksDarkSurface()
                    .id(session.id)
                    .transition(.opacity)
            } else {
                HomeScreen()
                    .transition(.opacity)
            }
        }
        .background(Tokens.Palette.background.ignoresSafeArea())
        .looksDarkSurface()
        .tint(Tokens.Palette.textPrimary)
        .animation(Tokens.Motion.fade, value: model.session?.id)
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .lookDetail(let id): LookDetailSheet(lookID: id)
            case .newLook: NewLookSheet()
            case .saveLook: EmptyView()
            }
        }
        .saveLookPrompt()
        .environment(flow)
        .confirmationDialog("未完成已滿 \(SessionStore.limit) 個", isPresented: Binding(
            get: { model.pendingOpen != nil }, set: { if !$0 { model.cancelPendingOpen() } }), titleVisibility: .visible) {
            Button("捨棄最舊的，開始新的", role: .destructive) { model.confirmPendingOpen() }
            Button("取消", role: .cancel) {}
        } message: {
            if let old = model.unfinished.last {
                Text("最舊的是 \(old.photos.count) 張，\(old.savedAt.formatted(.relative(presentation: .named).locale(Locale(identifier: "zh-Hant"))))存的。")
            }
        }
        .onOpenURL { url in
            if url.pathExtension == LookFile.fileExtension, let item = try? model.library.importFile(url) {
                model.library.refreshThumbnails(sample: model.sample)
                model.sheet = .lookDetail(item.id)
            }
        }
        .task {
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-sheet"), args.indices.contains(i + 1) {
                switch args[i + 1] {
                case "new": model.sheet = .newLook
                case "detail": model.sheet = model.library.all.first.map { .lookDetail($0.id) }
                case "save": flow.lookName = "Look"; flow.namingLook = true
                default: break
                }
            }
            if let i = args.firstIndex(of: "-lookIndex"), args.indices.contains(i + 1), let n = Int(args[i + 1]),
               model.library.all.indices.contains(n) {
                model.session?.applyLook(model.library.all[n])
            }
            PhotoImporter.cleanup(keeping: model.keptPhotoPaths)
        }
    }
}
