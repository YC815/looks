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
        .animation(Tokens.Motion.fade, value: model.session?.id)
        .environment(flow)
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .lookDetail(let id): LookDetailSheet(lookID: id)
            case .newLook: NewLookSheet()
            case .saveLook: SaveLookSheet()
            }
        }
        .environment(\.locale, Locale(identifier: "zh-Hant"))
        .onOpenURL { url in
            if url.pathExtension == LookFile.fileExtension, let item = try? model.library.importFile(url) {
                model.library.refreshThumbnails(sample: model.sample)
                model.sheet = .lookDetail(item.id)
            }
        }
        .task {
            let keep = Set(model.unfinished?.photos.map(\.path) ?? [])
                .union(model.session?.photos.map(\.url.path) ?? [])
            PhotoImporter.cleanup(keeping: keep)
        }
    }
}
