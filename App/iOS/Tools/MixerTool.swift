import SwiftUI
import LooksEngine

/// 混色：8 色點加一列三個參數鈕與一根漸層滑桿。點照片自動選色帶；按住照片拖動直接調。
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
        let prev = ColorBand(rawValue: (band.rawValue + 7) % 8)!.color
        let next = ColorBand(rawValue: (band.rawValue + 1) % 8)!.color
        VStack(spacing: 0) {
            BandPicker(selection: Binding(get: { session.mixerBand },
                                          set: { session.mixerBand = $0; Haptics.snap(); session.pulseArea(hold: .milliseconds(1200)) }),
                       modified: modified)
            ParamPanel(key: "mixer", params: [
                param(\.hue, "色相", "circle.hexagongrid", [prev, band.color, next]),
                param(\.saturation, "飽和", "drop", [Color(white: 0.5), band.color], "飽和度"),
                param(\.luminance, "明度", "sun.max", [Color(white: 0.08), band.color, Color(white: 0.96)]),
            ])
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("panel.mixer.root")
    }

    private func param(_ field: WritableKeyPath<BandAdjustment, Double>, _ name: String, _ icon: String,
                       _ gradient: [Color], _ full: String? = nil) -> Param {
        let title = full ?? name
        return .look(session, path.appending(path: field), name, icon: icon, gradient: gradient,
                     title: "\(band.title)\(title)", pulse: true)
    }
}
