import SwiftUI
import LooksEngine

/// 曲線：通道、曲線框（控制點觸控範圍 44 點）、起手形狀。點照片在曲線上標出亮度。
struct CurvesTool: View {
    let session: EditSession

    var body: some View {
        CurveEditor(curves: session.bindLook(\.curves, key: "curves"),
                    histograms: session.preview.histogram, probeX: session.probeX)
            .frame(height: 300)
            .padding(.horizontal, 4)
            .accessibilityElement(children: .contain).accessibilityIdentifier("panel.curves")
    }
}
