import SwiftUI
import LooksEngine

/// 基本：分「光」「色」兩頁。「光」是這張照片自己的（第一段），不進 Look；「色」是 Look。
struct BasicPanel: View {
    let session: EditSession

    var body: some View {
        @Bindable var s = session
        VStack(spacing: 4) {
            IconTabs(items: [(0, "sun.max", "光"), (1, "paintpalette", "色")], selection: $s.basicPage)
            if session.basicPage == 0 { light } else { color }
        }
        .accessibilityIdentifier("panel.basic")
    }

    private var light: some View {
        VStack(spacing: 0) {
            HelpCaption(text: HelpText.photoOnly)
            ToolSlider(session: session, photo: \.exposure.value, scale: 100, range: -200...200, name: "曝光",
                       safe: -100...100, format: { String(format: "%+.2f", $0 / 100) })
            ToolSlider(session: session, photo: \.tone.value.contrast, name: "對比", safe: -40...50)
            ToolSlider(session: session, photo: \.tone.value.highlights, name: "亮部", safe: -80...30)
            ToolSlider(session: session, photo: \.tone.value.shadows, name: "陰影", safe: -30...80)
            ToolSlider(session: session, photo: \.tone.value.whites, name: "白色", safe: -60...40)
            ToolSlider(session: session, photo: \.tone.value.blacks, name: "黑色", safe: -40...60)
        }
    }

    private var color: some View {
        VStack(spacing: 0) {
            // 色溫 ±100 對應 ±0.6（自然對數增益比），色調 ±100 對應 ±0.4。
            ToolSlider(session: session, path: \.basic.temperature, scale: 100 / 0.6, name: "色溫", icon: "thermometer.medium",
                       gradient: Tokens.Palette.temperature)
            ToolSlider(session: session, path: \.basic.tint, scale: 100 / 0.4, name: "色調", icon: "drop.halffull",
                       gradient: Tokens.Palette.tint)
            ToolSlider(session: session, path: \.basic.vibrance, name: "鮮豔度", safe: -30...60)
            ToolSlider(session: session, path: \.basic.saturation, name: "飽和度", safe: -40...40)
        }
    }
}
