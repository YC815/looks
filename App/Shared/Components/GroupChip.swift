import SwiftUI

/// 批次分組：光線圖示＋張數＋百分比（該組調整強度）。
struct GroupChip: View {
    var symbol: String
    var count: Int
    var percent: Int
    var selected = false

    var body: some View {
        HStack(spacing: Tokens.Space.s) {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium))
            Text("\(count)").font(Tokens.Font.value)
            Text("\(percent)%").font(Tokens.Font.value).foregroundStyle(selected ? Color.black.opacity(0.6) : Tokens.Palette.textTertiary)
        }
        .foregroundStyle(selected ? Color.black : Tokens.Palette.textPrimary)
        .padding(.horizontal, Tokens.Space.l)
        .frame(minHeight: Tokens.Size.touch)
        .background { if selected { Capsule().fill(Tokens.Palette.fill) } }
        .glassEffect(.regular.interactive(), in: Capsule())
        .contentShape(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("光線分組")
        .accessibilityValue("\(count) 張，\(percent)%")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("group.\(symbol)")
    }
}
