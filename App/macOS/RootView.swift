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
    func exportToChosenFolder() {
        guard let folder = FilePicker.chooseFolder() else { return }
        step = .export
        beginExport(directory: folder)
    }
}
