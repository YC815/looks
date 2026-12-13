import SwiftUI
import LooksEngine

struct CurvesPanel: View {
    let session: EditSession

    var body: some View {
        CurveEditor(curves: session.bindLook(\.curves, key: "curves"),
                    histograms: session.preview.histogram, probeX: session.probeX)
            .padding(.horizontal, 4)
            .accessibilityIdentifier("panel.curves")
    }
}
