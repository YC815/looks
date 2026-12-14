import SwiftUI
import LooksEngine

/// 混色：8 色點加三根漸層滑桿。
struct MixerPanel: View {
    let session: EditSession

    private static let paths: [WritableKeyPath<Look, BandAdjustment>] = [
        \.mixer.red, \.mixer.orange, \.mixer.yellow, \.mixer.green,
        \.mixer.aqua, \.mixer.blue, \.mixer.purple, \.mixer.magenta,
    ]

    private var band: ColorBand { session.mixerBand }
    private var path: WritableKeyPath<Look, BandAdjustment> { Self.paths[band.rawValue] }

    private var modified: Set<ColorBand> {
        Set(ColorBand.allCases.filter { session.activeLook[keyPath: Self.paths[$0.rawValue]] != BandAdjustment() })
    }

    var body: some View {
        @Bindable var s = session
        VStack(spacing: 6) {
            BandPicker(selection: Binding(get: { s.mixerBand }, set: { s.mixerBand = $0; s.pulseArea(hold: .milliseconds(1200)) }),
                       modified: modified, hover: session.hoverBand)
            let prev = ColorBand(rawValue: (band.rawValue + 7) % 8)!.color
            let next = ColorBand(rawValue: (band.rawValue + 1) % 8)!.color
            slider(\.hue, "色相", gradient: [prev, band.color, next])
            slider(\.saturation, "飽和度", gradient: [Color(white: 0.5), band.color])
            slider(\.luminance, "明度", gradient: [Color(white: 0.08), band.color, Color(white: 0.96)])
        }
        .accessibilityIdentifier("panel.mixer")
    }

    private func slider(_ field: WritableKeyPath<BandAdjustment, Double>, _ title: String, gradient: [Color]) -> some View {
        let full = path.appending(path: field)
        return ToolSlider(session: session, path: full, name: title, title: "\(band.title)\(title)", gradient: gradient, pulse: true,
                          help: HelpText.mixer[title])
    }
}
