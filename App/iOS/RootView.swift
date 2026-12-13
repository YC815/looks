import SwiftUI
import LooksEngine

struct RootView: View {
    @Environment(AppModel.self) private var model
    private let columns = [GridItem(.adaptive(minimum: 140), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Button {
                        // TODO: PhotosPicker
                    } label: {
                        Label("選照片", systemImage: "photo.on.rectangle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    Text("我的 Look").font(.headline)
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(model.library.all) { look in
                            RoundedRectangle(cornerRadius: 16)
                                .fill(.quaternary)
                                .aspectRatio(1, contentMode: .fit)
                                .overlay(alignment: .bottomLeading) {
                                    Text(look.name).font(.subheadline).padding(10)
                                }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Looks")
        }
    }
}
