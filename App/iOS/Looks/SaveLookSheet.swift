import SwiftUI
import LooksEngine

/// 把目前工作階段的 Look 存成自己的 Look。用系統提示框：鍵盤跟框一起出現，按鈕位置不跳，第一下點擊有效。
struct SaveLookPrompt: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(PhoneFlow.self) private var flow

    func body(content: Content) -> some View {
        @Bindable var flow = flow
        content.alert("存成 Look", isPresented: $flow.namingLook) {
            TextField("名稱", text: $flow.lookName).accessibilityIdentifier("saveLook.name")
            Button("儲存") { save() }.accessibilityIdentifier("saveLook.save")
            Button("取消", role: .cancel) {}.accessibilityIdentifier("saveLook.cancel")
        }
    }

    private func save() {
        let name = flow.lookName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let s = model.session else { return }
        var look = s.activeLook
        look.id = UUID()
        look.name = model.library.uniqueName(name)
        guard (try? model.library.save(look)) != nil else { return }
        s.adoptSaved(look)
        s.invalidateLookThumbs()
        model.library.refreshThumbnails(sample: model.sample)
        if flow.isLookEdit(s) {
            flow.lookEditSessionID = nil
            model.closeSession()
        } else if flow.exportAfterNaming, s.step == .look {
            s.step = .export
            s.showWall = false
        }
    }
}

extension View {
    func saveLookPrompt() -> some View { modifier(SaveLookPrompt()) }
}

/// Look 列上「存成 Look」的小按鈕：Look 有改動才出現。
struct SaveLookButton: View {
    let session: EditSession
    @Environment(AppModel.self) private var model
    @Environment(PhoneFlow.self) private var flow

    var body: some View {
        if model.canSaveLook {
            Button { flow.beginNamingLook(session, model: model, thenExport: false) } label: {
                Image(systemName: "plus.square.on.square").font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Tokens.Palette.textPrimary)
                    .frame(width: 44, height: 32).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("存成 Look").accessibilityIdentifier("savelook.button")
        }
    }
}
