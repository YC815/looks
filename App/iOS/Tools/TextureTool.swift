import SwiftUI
import LooksEngine

struct TextureTool: View {
    let session: EditSession

    var body: some View {
        VStack(spacing: 0) {
            PanelSlider(session: session, path: \.texture.grain, range: 0...100, name: "顆粒", safe: 0...50)
            PanelSlider(session: session, path: \.texture.vignette, name: "暗角", safe: -60...30)
            PanelSlider(session: session, path: \.texture.clarity, range: -50...50, name: "清晰度", safe: -20...30)
            PanelSlider(session: session, path: \.texture.dehaze, range: 0...50, name: "去霧", safe: 0...30)
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("panel.texture")
    }
}
