import SwiftUI

/// 控制項下方的小字說明，跟著「顯示說明」開關。
struct HelpCaption: View {
    let text: String?
    @AppStorage(HelpText.key) private var showHelp = true

    var body: some View {
        if showHelp, let text {
            Text(text).font(Tokens.Font.caption).foregroundStyle(Tokens.Palette.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("help.caption")
        }
    }
}

/// 開關「顯示說明」的小圖示鈕。開著時填滿。
struct HelpToggle: View {
    @AppStorage(HelpText.key) private var showHelp = true

    var body: some View {
        Button { showHelp.toggle() } label: {
            Image(systemName: showHelp ? "questionmark.circle.fill" : "questionmark.circle")
                .font(.system(size: 17))
                .foregroundStyle(showHelp ? Tokens.Palette.textPrimary : Tokens.Palette.textTertiary)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("顯示說明（⌘/）")
        .accessibilityLabel("顯示說明")
        .accessibilityValue(showHelp ? "開" : "關")
        .accessibilityIdentifier("help.toggle")
        .accessibilityAddTraits(showHelp ? .isSelected : [])
    }
}
