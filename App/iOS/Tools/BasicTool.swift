import SwiftUI
import LooksEngine

/// 基本：十個參數一列圖示，下面一根滑桿。
struct BasicTool: View {
    let session: EditSession

    var body: some View {
        ParamPanel(key: "basic", params: [
            .look(session, \.basic.exposure, "曝光", icon: "plusminus", range: -200...200, safe: -100...100,
                  format: { String(format: "%+.2f", $0 / 100) }),
            .look(session, \.basic.contrast, "對比", icon: "circle.lefthalf.filled", safe: -40...50),
            .look(session, \.basic.highlights, "亮部", icon: "sun.max", safe: -80...30),
            .look(session, \.basic.shadows, "陰影", icon: "moon", safe: -30...80),
            .look(session, \.basic.whites, "白點", icon: "circle", safe: -60...40),
            .look(session, \.basic.blacks, "黑點", icon: "circle.fill", safe: -40...60),
            // 色溫 ±100 對應 ±0.6（自然對數增益比），色調 ±100 對應 ±0.4。
            .look(session, \.basic.temperature, "色溫", icon: "thermometer.medium", scale: 100 / 0.6,
                  gradient: Tokens.Palette.temperature),
            .look(session, \.basic.tint, "色調", icon: "drop.halffull", scale: 100 / 0.4, gradient: Tokens.Palette.tint),
            .look(session, \.basic.vibrance, "鮮豔", icon: "sparkles", safe: -30...60, title: "鮮豔度"),
            .look(session, \.basic.saturation, "飽和", icon: "drop", safe: -40...40, title: "飽和度"),
        ])
    }
}
