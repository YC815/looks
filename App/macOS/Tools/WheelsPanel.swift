import SwiftUI
import LooksEngine

/// 色環：暗部／中間調／亮部，加明度與平衡。
struct WheelsPanel: View {
    let session: EditSession

    private static let paths: [WritableKeyPath<Look, GradingWheel>] = [\.grading.shadows, \.grading.midtones, \.grading.highlights]
    private static let names = ["暗部", "中間調", "亮部"]
    private static let symbols = ["moon.fill", "circle.lefthalf.filled", "sun.max.fill"]

    private var zone: Int { session.wheelZone }
    private var path: WritableKeyPath<Look, GradingWheel> { Self.paths[zone] }

    var body: some View {
        VStack(spacing: 8) {
            IconTabs(items: (0..<3).map { ($0, Self.symbols[$0], Self.names[$0]) },
                     selection: Binding(get: { session.wheelZone }, set: { session.wheelZone = $0; session.pulseArea(hold: .milliseconds(1200)) }))
            ColorWheel(hue: session.bindLook(path.appending(path: \.hue), key: "wheel.\(zone)"),
                       amount: Binding(get: { session.activeLook[keyPath: path].amount },
                                       set: { v in session.editLook("wheel.\(zone)") { $0[keyPath: path].amount = v }; session.pulseArea() }),
                       title: Self.names[zone],
                       samples: session.preview.wheelSamples[zone],
                       onEditingChanged: session.editingChanged)
                .frame(height: 220)
                .padding(.horizontal, 24)
                .onChange(of: session.activeLook[keyPath: path].hue) { _, _ in session.pulseArea() }
            HelpCaption(text: HelpText.wheel)
            ToolSlider(session: session, path: path.appending(path: \.luminance), name: "明度", icon: "sun.max", pulse: true,
                       help: HelpText.wheelLuminance)
            ToolSlider(session: session, path: \.grading.balance, name: "平衡", icon: "scale.3d", pulse: true)
        }
        .accessibilityIdentifier("panel.wheels")
    }
}
