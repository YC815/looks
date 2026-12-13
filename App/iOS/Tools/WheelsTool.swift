import SwiftUI
import LooksEngine

/// 色環：左邊色環，右邊上方三個亮度區間、下方明度與平衡（一次一根）。
struct WheelsTool: View {
    let session: EditSession

    private static let paths: [WritableKeyPath<Look, GradingWheel>] = [\.grading.shadows, \.grading.midtones, \.grading.highlights]
    private static let names = ["暗部", "中間調", "亮部"]
    private static let symbols = ["moon.fill", "circle.lefthalf.filled", "sun.max.fill"]

    private var zone: Int { session.wheelZone }
    private var path: WritableKeyPath<Look, GradingWheel> { Self.paths[zone] }

    var body: some View {
        HStack(spacing: 10) {
            ColorWheel(hue: session.bindLook(path.appending(path: \.hue), key: "wheel.\(zone)"),
                       amount: Binding(get: { session.activeLook[keyPath: path].amount },
                                       set: { v in session.editLook("wheel.\(zone)") { $0[keyPath: path].amount = v }; session.pulseArea() }),
                       title: Self.names[zone],
                       samples: session.preview.wheelSamples[zone],
                       onEditingChanged: session.editingChanged)
                .frame(width: 132, height: 132)
                .onChange(of: session.activeLook[keyPath: path].hue) { _, _ in session.pulseArea() }
            VStack(spacing: 4) {
                PanelTabs(items: (0..<3).map { ($0, Self.symbols[$0], Self.names[$0]) }, showsTitles: true,
                          selection: Binding(get: { session.wheelZone },
                                             set: { session.wheelZone = $0; session.pulseArea(hold: .milliseconds(1200)) }))
                ParamPanel(key: "wheels", params: [
                    .look(session, path.appending(path: \.luminance), "明度", icon: "sun.max", pulse: true),
                    .look(session, \.grading.balance, "平衡", icon: "scale.3d", pulse: true),
                ], stacked: true)
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("panel.wheels.root")
    }
}
