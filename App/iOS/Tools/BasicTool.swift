import SwiftUI
import LooksEngine

/// 基本：十個參數一列圖示，下面一根滑桿。
struct BasicTool: View {
    let session: EditSession

    var body: some View {
        ParamPanel(key: "basic", params: [
            // 光線屬於這張照片（第一段），不進 Look。
            .photo(session, \.exposure.value, "曝光", icon: "plusminus", range: -200...200, safe: -100...100,
                   format: { String(format: "%+.2f", $0 / 100) }),
            .photo(session, \.tone.value.contrast, "對比", icon: "circle.lefthalf.filled", safe: -40...50),
            .photo(session, \.tone.value.highlights, "亮部", icon: "sun.max", safe: -80...30),
            .photo(session, \.tone.value.shadows, "陰影", icon: "moon", safe: -30...80),
            .photo(session, \.tone.value.whites, "白色", icon: "circle", safe: -60...40),
            .photo(session, \.tone.value.blacks, "黑色", icon: "circle.fill", safe: -40...60),
            // 色溫 ±100 對應 ±0.6（自然對數增益比），色調 ±100 對應 ±0.4。
            .look(session, \.basic.temperature, "色溫", icon: "thermometer.medium", scale: 100 / 0.6,
                  gradient: Tokens.Palette.temperature),
            .look(session, \.basic.tint, "色調", icon: "drop.halffull", scale: 100 / 0.4, gradient: Tokens.Palette.tint),
            .look(session, \.basic.vibrance, "鮮豔", icon: "sparkles", safe: -30...60, title: "鮮豔度"),
            .look(session, \.basic.saturation, "飽和", icon: "drop", safe: -40...40, title: "飽和度"),
        ])
    }
}
