import SwiftUI
import LooksEngine

/// 把目前工作階段的 Look 存成自己的 Look。
/// 不用系統提示框：它會隨鍵盤跳位。這張卡固定在畫面上方，鍵盤只往上推到卡片下緣，背後的畫面不縮、不動。
struct SaveLookPrompt: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(PhoneFlow.self) private var flow

    func body(content: Content) -> some View {
        content
            .overlay { if flow.namingLook { NamingCard(onSave: save, onCancel: { flow.namingLook = false }) } }
            .ignoresSafeArea(.keyboard)
            .animation(Tokens.Motion.fade, value: flow.namingLook)
    }

    private func save() {
        let name = flow.lookName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, let s = model.session else { return }
        flow.namingLook = false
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

/// 命名卡：深色圓角欄位、白底主按鈕，不用系統藍。
private struct NamingCard: View {
    @Environment(PhoneFlow.self) private var flow
    @FocusState private var focused: Bool
    var onSave: () -> Void
    var onCancel: () -> Void

    private var valid: Bool { !flow.lookName.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        @Bindable var flow = flow
        ZStack(alignment: .top) {
            Color.black.opacity(0.45).ignoresSafeArea()
                .onTapGesture { onCancel() }
                .accessibilityHidden(true)
            VStack(spacing: 16) {
                Text("存成 Look").font(Tokens.Font.title).foregroundStyle(Tokens.Palette.textPrimary)
                TextField("名稱", text: $flow.lookName)
                    .focused($focused).tint(Tokens.Palette.textPrimary).submitLabel(.done).onSubmit { if valid { onSave() } }
                    .font(.system(size: 17)).foregroundStyle(Tokens.Palette.textPrimary)
                    .padding(.horizontal, 14).frame(height: 48)
                    .background(RoundedRectangle(cornerRadius: Tokens.Radius.m, style: .continuous).fill(Tokens.Palette.surfaceRaised))
                    .accessibilityIdentifier("saveLook.name")
                HStack(spacing: 10) {
                    Button(action: onCancel) {
                        Text("取消").font(Tokens.Font.button).foregroundStyle(Tokens.Palette.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(Capsule().fill(Color.white.opacity(0.1))).contentShape(Capsule())
                    }
                    .accessibilityIdentifier("saveLook.cancel")
                    Button(action: onSave) {
                        Text("儲存").font(Tokens.Font.button).foregroundStyle(.black)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(Capsule().fill(Tokens.Palette.fill.opacity(valid ? 1 : 0.35))).contentShape(Capsule())
                    }
                    .disabled(!valid)
                    .accessibilityIdentifier("saveLook.save")
                }
                .buttonStyle(.plain)
            }
            .padding(20)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(.horizontal, 24).padding(.top, 150)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
        .transition(.opacity)
        .onAppear { focused = true }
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
