import SwiftUI
import LooksEngine

/// 混色：8 色點加三根漸層滑桿。點照片自動選色帶；按住照片拖動直接調。
struct MixerTool: View {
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
        VStack(spacing: 2) {
            BandPicker(selection: Binding(get: { session.mixerBand },
                                          set: { session.mixerBand = $0; Haptics.snap(); session.pulseArea(hold: .milliseconds(1200)) }),
                       modified: modified)
            let prev = ColorBand(rawValue: (band.rawValue + 7) % 8)!.color
            let next = ColorBand(rawValue: (band.rawValue + 1) % 8)!.color
            slider(\.hue, "色相", gradient: [prev, band.color, next])
            slider(\.saturation, "飽和度", gradient: [Color(white: 0.5), band.color])
            slider(\.luminance, "明度", gradient: [Color(white: 0.08), band.color, Color(white: 0.96)])
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("panel.mixer")
    }

    private func slider(_ field: WritableKeyPath<BandAdjustment, Double>, _ title: String, gradient: [Color]) -> some View {
        PanelSlider(session: session, path: path.appending(path: field), name: title, title: "\(band.title)\(title)",
                    gradient: gradient, pulse: true)
    }
}
