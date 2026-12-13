import SwiftUI
import LooksEngine

/// 把目前工作階段的 Look 存成自己的 Look。
struct SaveLookView: View {
    @Environment(AppModel.self) private var model
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("存成 Look").font(.title3.weight(.semibold))
            TextField("名稱", text: $name)
                .textFieldStyle(.roundedBorder).focused($focused)
                .onSubmit(save)
                .accessibilityIdentifier("saveLook.name")
            HStack {
                Spacer()
                Button("取消") { model.sheet = nil }.keyboardShortcut(.cancelAction)
                Button("儲存", action: save).keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent).disabled(trimmed.isEmpty)
                    .accessibilityIdentifier("saveLook.save")
            }
        }
        .padding(24).frame(width: 360)
        .onAppear {
            name = model.library.suggestedName(from: model.session.flatMap { model.library.item($0.activeSourceID) })
            focused = true
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    private func save() {
        guard !trimmed.isEmpty, let s = model.session else { return }
        var look = s.activeLook
        look.id = UUID()
        look.name = trimmed
        guard (try? model.library.save(look)) != nil else { return }
        s.adoptSaved(look)
        s.invalidateLookThumbs()
        model.library.refreshThumbnails(sample: model.sample)
        model.sheet = nil
    }
}
