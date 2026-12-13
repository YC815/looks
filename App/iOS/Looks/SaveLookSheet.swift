import SwiftUI
import LooksEngine

/// 把目前工作階段的 Look 存成自己的 Look。
struct SaveLookSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(PhoneFlow.self) private var flow
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 18) {
            Text("存成 Look").font(.system(size: 20, weight: .semibold))
            TextField("名稱", text: $name)
                .textFieldStyle(.roundedBorder).focused($focused).submitLabel(.done)
                .onSubmit(save)
                .accessibilityIdentifier("saveLook.name")
            HStack(spacing: 12) {
                Button("取消") { model.sheet = nil }.buttonStyle(.bordered).controlSize(.large)
                    .accessibilityIdentifier("saveLook.cancel")
                Button("儲存", action: save).buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(trimmed.isEmpty).accessibilityIdentifier("saveLook.save")
            }
        }
        .padding(24)
        .presentationDetents([.height(230)])
        .looksDarkSurface()
        .onAppear {
            name = "我的 Look \(model.library.custom.count + 1)"
            focused = true
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    private func save() {
        guard !trimmed.isEmpty, let s = model.session else { return }
        var look = s.state.look
        look.id = UUID()
        look.name = trimmed
        guard (try? model.library.save(look)) != nil else { return }
        s.edit { $0.look = look; $0.lookSourceID = look.id }
        s.invalidateLookThumbs()
        model.library.refreshThumbnails(sample: model.sample)
        model.sheet = nil
        if flow.isLookEdit(s) {
            flow.lookEditSessionID = nil
            model.closeSession()
        } else if s.step == .look {
            s.step = .export
            s.showWall = false
        }
    }
}
