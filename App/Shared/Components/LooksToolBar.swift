import SwiftUI

enum EditTool: String, CaseIterable, Identifiable {
    case basic, curves, mixer, wheels, masks, texture
    var id: String { rawValue }

    var title: String {
        switch self {
        case .basic: "基本"
        case .curves: "曲線"
        case .mixer: "混色"
        case .wheels: "色環"
        case .masks: "遮罩"
        case .texture: "質感"
        }
    }
    var symbol: String {
        switch self {
        case .basic: "slider.horizontal.3"
        case .curves: "point.topleft.down.to.point.bottomright.curvepath"
        case .mixer: "circle.hexagongrid"
        case .wheels: "circle.circle"
        case .masks: "person.crop.rectangle.stack"
        case .texture: "circle.dotted"
        }
    }
}

/// 六個工具。點已選的工具會取消選取（收合抽屜）。
struct LooksToolBar: View {
    @Binding var selection: EditTool?
    var modified: Set<EditTool> = []

    var body: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: 0) {
                ForEach(EditTool.allCases) { tool in
                    Button {
                        withAnimation(Tokens.Motion.spring) { selection = selection == tool ? nil : tool }
                    } label: { item(tool) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tool.title)
                    .accessibilityValue(modified.contains(tool) ? "已調整" : "")
                    .accessibilityAddTraits(selection == tool ? .isSelected : [])
                    .accessibilityIdentifier("tool.\(tool.rawValue)")
                }
            }
            .padding(4)
            .glassEffect(.regular, in: Capsule())
        }
    }

    private func item(_ tool: EditTool) -> some View {
        let on = selection == tool
        return VStack(spacing: 3) {
            Image(systemName: tool.symbol).font(.system(size: 19, weight: .regular))
                .frame(height: 22)
            Text(tool.title).font(Tokens.Font.caption)
        }
        .foregroundStyle(on ? Color.black : Tokens.Palette.textSecondary)
        .frame(maxWidth: .infinity, minHeight: 56)
        .padding(.top, 0)
        .background { if on { Capsule().fill(Tokens.Palette.fill) } }
        .overlay(alignment: .top) {
            if modified.contains(tool) {
                Circle().fill(on ? Color.black : Tokens.Palette.textPrimary).frame(width: 5, height: 5).offset(y: 7)
            }
        }
        .contentShape(Capsule())
    }
}
