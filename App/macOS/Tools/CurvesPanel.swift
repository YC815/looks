import SwiftUI
import LooksEngine

struct CurvesPanel: View {
    let session: EditSession

    var body: some View {
        VStack(spacing: 6) {
        CurveEditor(curves: session.bindLook(\.curves, key: "curves"),
                    histograms: session.preview.histogram, probeX: session.probeX,
                    onEditingChanged: session.editingChanged)
            .padding(.horizontal, 4)
        HelpCaption(text: HelpText.curves)
        }
        .accessibilityIdentifier("panel.curves")
    }
}
