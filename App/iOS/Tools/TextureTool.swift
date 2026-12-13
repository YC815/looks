import SwiftUI
import LooksEngine

struct TextureTool: View {
    let session: EditSession

    var body: some View {
        ParamPanel(key: "texture", params: [
            .look(session, \.texture.grain, "顆粒", icon: "circle.dotted", range: 0...100, safe: 0...50),
            .look(session, \.texture.vignette, "暗角", icon: "circle.dashed", safe: -60...30),
            .look(session, \.texture.clarity, "清晰", icon: "triangle", range: -50...50, safe: -20...30, title: "清晰度"),
            .look(session, \.texture.dehaze, "去霧", icon: "cloud.fog", range: 0...50, safe: 0...30),
        ])
    }
}
