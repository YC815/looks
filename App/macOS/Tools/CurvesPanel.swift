import SwiftUI
import LooksEngine

struct CurvesPanel: View {
    let session: EditSession

    var body: some View {
        CurveEditor(curves: session.bindLook(\.curves, key: "curves"),
                    histograms: session.preview.histogram, probeX: session.probeX,
                    onEditingChanged: session.editingChanged)
            .padding(.horizontal, 4)
            .accessibilityIdentifier("panel.curves")
    }
}
