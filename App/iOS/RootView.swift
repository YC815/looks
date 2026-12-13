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
        .animation(Tokens.Motion.fade, value: model.session?.id)
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .lookDetail(let id): LookDetailSheet(lookID: id)
            case .newLook: NewLookSheet()
            case .saveLook: SaveLookSheet()
            }
        }
        .environment(flow)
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
                case "save": model.sheet = .saveLook
                default: break
                }
            }
            if let i = args.firstIndex(of: "-lookIndex"), args.indices.contains(i + 1), let n = Int(args[i + 1]),
               model.library.all.indices.contains(n) {
                model.session?.applyLook(model.library.all[n])
            }
            let keep = Set(model.unfinished?.photos.map(\.path) ?? [])
                .union(model.session?.photos.map(\.url.path) ?? [])
            PhotoImporter.cleanup(keeping: keep)
        }
    }
}
