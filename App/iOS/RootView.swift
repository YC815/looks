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
            Group {
                switch sheet {
                case .lookDetail(let id): LookDetailSheet(lookID: id)
                case .newLook: NewLookSheet()
                case .saveLook: EmptyView()
                }
            }
            // sheet 另開一層，不繼承外面的 tint 與深色：不設就是系統藍。
            .tint(Tokens.Palette.textPrimary)
            .looksDarkSurface()
        }
        .saveLookPrompt()
        .environment(flow)
        // 用提示框而不是 confirmationDialog：iPhone 上後者是浮動選單，取消鈕會被藏起來。
        .alert("未完成已滿 \(SessionStore.limit) 個", isPresented: Binding(
            get: { model.pendingOpen != nil }, set: { if !$0 { model.cancelPendingOpen() } })) {
            Button("取消", role: .cancel) {}.accessibilityIdentifier("pending.cancel")
            Button("捨棄最舊的", role: .destructive) { model.confirmPendingOpen() }.accessibilityIdentifier("pending.confirm")
        } message: {
            if let old = model.unfinished.last {
                Text("最舊的是 \(old.photos.count) 張，\(old.savedAt.formatted(.relative(presentation: .named).locale(Locale(identifier: "zh-Hant"))))離開的。")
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
                case "pending": model.pendingOpen = AppModel.PendingOpen(urls: [AppModel.sampleURL], options: nil)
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
