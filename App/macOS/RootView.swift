import SwiftUI
import LooksEngine

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(model.photoNames, id: \.self, selection: $model.selectedPhoto) { name in
                Label(name, systemImage: "photo")
            }
            .navigationTitle("Looks")
        } content: {
            ContentUnavailableView("選一張照片", systemImage: "photo")
        } detail: {
            Form {
                Section("Look") {
                    Text(model.looks.first?.name ?? "無")
                }
                Section("調整") {
                    Text("檢閱器（尚未實作）").foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
        .frame(minWidth: 900, minHeight: 560)
    }
}
