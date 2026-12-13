import SwiftUI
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
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .lookDetail(let id): LookDetailView(lookID: id)
            case .newLook: NewLookView()
            case .saveLook: SaveLookView()
            }
        }
    }
}

extension EditSession {
    func exportToChosenFolder() {
        guard let folder = FilePicker.chooseFolder() else { return }
        step = .export
        beginExport(directory: folder)
    }
}
