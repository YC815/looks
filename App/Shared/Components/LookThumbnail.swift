import SwiftUI

/// Look 縮圖：縮圖＋選中外框＋已修改記號。名稱只在 showsName 時顯示。
struct LookThumbnail: View {
    var image: CGImage?
    var name: String
    var selected = false
    var modified = false
    var showsName = true
    var size: CGFloat = 76
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                picture
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.m))
                    .overlay(
                        RoundedRectangle(cornerRadius: Tokens.Radius.m)
                            .stroke(selected ? Color.white : Tokens.Palette.hairline, lineWidth: selected ? 2.5 : 1)
                    )
                if modified {
                    Image(systemName: "pencil.circle.fill")
                        .font(.system(size: 18))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.black, .white)
                        .padding(4)
                }
            }
            if showsName {
                Text(name).font(Tokens.Font.caption)
                    .foregroundStyle(selected ? Tokens.Palette.textPrimary : Tokens.Palette.textSecondary)
                    .lineLimit(1)
                    .frame(width: size)
            }
        }
        .frame(minWidth: Tokens.Size.touch, minHeight: Tokens.Size.touch)
        .contentShape(Rectangle())
        .onTapGesture { action?() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue([selected ? "已選" : nil, modified ? "已修改" : nil].compactMap { $0 }.joined(separator: "，"))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { action?() }
        .accessibilityIdentifier("look.\(name)")
    }

    @ViewBuilder private var picture: some View {
        if let image {
            Image(decorative: image, scale: 1).resizable().scaledToFill()
        } else {
            Image(systemName: "circle.slash").font(.system(size: 22))
                .foregroundStyle(Tokens.Palette.textTertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Tokens.Palette.surface)
        }
    }
}
