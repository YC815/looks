import SwiftUI

/// 沒把握的原因標籤，8 字以內。
struct FlagBadge: View {
    enum Tone { case info, caution }
    var text: String
    var symbol: String?
    var tone: Tone = .info

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(size: 11, weight: .semibold)) }
            Text(text).font(Tokens.Font.caption).lineLimit(1)
        }
        .foregroundStyle(tone == .caution ? Tokens.Palette.warning : Tokens.Palette.textPrimary)
        .padding(.horizontal, 9).padding(.vertical, 5)
        .glassEffect(.regular, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityIdentifier("flag.\(text)")
    }
}
