import SwiftUI
import LooksEngine

/// 工具面板的滑桿：綁到目前編輯中的 Look，拖完結束一個復原步驟。
struct ToolSlider: View {
    let session: EditSession
    /// 綁 Look 的參數；或用 `photo` 綁這張照片的第一段（光線）。
    var path: WritableKeyPath<Look, Double>?
    var photo: WritableKeyPath<Correction, Double>?
    var scale: Double = 100
    var range: ClosedRange<Double> = -100...100
    var name: String
    var title: String?
    var icon: String?
    var safe: ClosedRange<Double>?
    var gradient: [Color]?
    var format: (Double) -> String = { String(Int($0.rounded())) }
    var pulse = false
    /// 預設依參數名稱查 `HelpText.param`。
    var help: String?

    var body: some View {
        let binding = photo.map { session.bindPhoto($0, scale: scale, key: name) }
            ?? session.bindLook(path!, scale: scale, key: "look.\(name)")
        LooksSlider(value: pulse ? Binding(get: { binding.wrappedValue },
                                           set: { binding.wrappedValue = $0; session.pulseArea() }) : binding,
                    range: range,
                    label: icon.map { .icon($0) } ?? .name(name),
                    title: title ?? name, safeRange: safe, gradient: gradient, format: format,
                    help: help ?? HelpText.param[name],
                    onEditingChanged: session.editingChanged)
    }
}

/// 兩頁切換用的圖示頁籤。
struct IconTabs<T: Hashable>: View {
    let items: [(value: T, symbol: String, title: String)]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 6) {
            ForEach(items, id: \.value) { item in
                Button { withAnimation(Tokens.Motion.fade) { selection = item.value } } label: {
                    Image(systemName: item.symbol).font(.system(size: 14, weight: .medium))
                        .foregroundStyle(selection == item.value ? Color.black : Tokens.Palette.textSecondary)
                        .frame(width: 44, height: 30)
                        .background { if selection == item.value { Capsule().fill(Tokens.Palette.fill) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(selection == item.value ? .isSelected : [])
                .accessibilityIdentifier("tab.\(item.title)")
            }
        }
        .frame(maxWidth: .infinity)
    }
}

extension EditSession {
    var modifiedTools: Set<EditTool> {
        let l = activeLook
        var out = Set<EditTool>()
        if l.basic != BasicAdjustments() || l.baseLUT != nil { out.insert(.basic) }
        if l.curves != Curves() { out.insert(.curves) }
        if l.mixer != ColorMixer() { out.insert(.mixer) }
        if l.grading != ColorGrading() { out.insert(.wheels) }
        if !photoMasks.isEmpty { out.insert(.masks) }
        if photoLightModified { out.insert(.basic) }
        if l.texture != Texture() { out.insert(.texture) }
        return out
    }
}
