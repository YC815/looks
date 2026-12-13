import SwiftUI

/// 主按鈕：白底黑字的膠囊，浮在 Liquid Glass 上。沒有品牌色。
struct PrimaryButton: View {
    var title: String
    var symbol: String?
    var action: () -> Void

    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: Tokens.Space.s) {
                Text(title)
                if let symbol { Image(systemName: symbol).font(.system(size: 15, weight: .bold)) }
            }
            .font(Tokens.Font.button)
            .foregroundStyle(Color.black.opacity(enabled ? 1 : 0.4))
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(.white.opacity(enabled ? 0.92 : 0.35)).interactive(), in: Capsule())
        .accessibilityLabel(title)
        .accessibilityIdentifier("primary.\(title)")
    }
}
