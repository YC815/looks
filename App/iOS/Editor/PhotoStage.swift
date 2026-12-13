import SwiftUI
import LooksEngine

/// 照片區：縮放、按住比較、分隔線、混色與曲線取色、遮罩拖曳。
struct PhotoStage: View {
    let session: EditSession
    @State private var split = 0.5
    @State private var mixerBase: (Double, Double)?
    @State private var maskBase: (Double, Double)?

    private var preview: PreviewState { session.preview }
    private var inCorrection: Bool { session.step == .correction }

    var body: some View {
        canvas
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 8)
    }

    // MARK: 影像

    /// 步驟一：原圖｜校正後。步驟二：成品；按住看沒套 Look，兩指按住看原圖。
    private var images: (main: CGImage, comparison: CGImage?)? {
        guard let final = preview.image else { return nil }
        let original = preview.originalPhotoID == preview.photoID ? preview.original : nil
        if session.holdMode == .original { return (original ?? final, nil) }
        if inCorrection { return original.map { ($0, final) } ?? (final, nil) }
        if session.holdMode == .noLook, let n = preview.noLook { return (n, nil) }
        return (final, nil)
    }

    @ViewBuilder private var canvas: some View {
        if let images {
            PhotoCanvas(image: images.main, overlay: preview.overlay, comparison: images.comparison, split: $split,
                        onTap: { tapped($0) },
                        onHoldBegan: { holdBegan($0) },
                        onHoldEnded: { _ in holdEnded() },
                        onHoldDrag: { holdDragged($0) },
                        canvasState: session.canvasState)
                .aspectRatio(CGFloat(images.main.width) / CGFloat(max(images.main.height, 1)), contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(alignment: .topLeading) { badges.padding(10).allowsHitTesting(false) }
        } else {
            Group {
                if session.current?.status == .failed {
                    Image(systemName: "photo.badge.exclamationmark").font(.system(size: 40, weight: .light))
                } else {
                    ProgressView()
                }
            }
            .foregroundStyle(Tokens.Palette.textTertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var badges: some View {
        VStack(alignment: .leading, spacing: 6) {
            if session.isAnalyzing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("\(session.analysisDone)/\(session.analysisTotal)").font(Tokens.Font.value)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .glassEffect(.regular, in: Capsule())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("分析進度")
                .accessibilityValue("\(session.analysisDone)/\(session.analysisTotal)")
                .accessibilityIdentifier("analysis.progress")
            }
            if session.holdMode != .none {
                FlagBadge(text: session.holdMode == .original ? "原圖" : "沒套 Look", symbol: "eye")
            } else if inCorrection, let e = session.current {
                ForEach(e.auto.flags, id: \.self) { flag in
                    FlagBadge(text: flag.label, symbol: flag.symbol, tone: flag.isCaution ? .caution : .info)
                }
            }
        }
    }

    // MARK: 互動

    private func tapped(_ p: CGPoint) {
        guard session.step == .look, let image = preview.image, let s = ColorSampling.sample(image, at: p) else { return }
        switch session.tool {
        case .mixer:
            if let band = ColorBand(rawValue: s.band) { session.mixerBand = band }
            Haptics.snap()
            session.pulseArea(hold: .milliseconds(1200))
        case .curves:
            session.probeX = s.lightness
            Haptics.snap()
        default: break
        }
    }

    private var dragsTool: Bool {
        session.step == .look && (session.tool == .mixer || (session.tool == .masks && [.linear, .radial].contains(session.maskKind)))
    }

    private func holdBegan(_ fingers: Int) {
        if dragsTool {
            if session.tool == .mixer {
                let band = session.activeLook.mixer.bandList[session.mixerBand.rawValue]
                mixerBase = (band.hue, band.saturation)
            } else if let m = session.activeLook.masks.first(where: { $0.kind == session.maskKind }) {
                maskBase = (m.centerX, m.centerY)
            }
            session.pulseArea(hold: .milliseconds(1200))
            return
        }
        session.holdMode = fingers >= 2 || inCorrection ? .original : .noLook
    }

    private func holdEnded() {
        mixerBase = nil
        maskBase = nil
        session.endEditing()
        if !dragsTool { session.holdMode = .none }
    }

    private func holdDragged(_ d: CGSize) {
        if let base = mixerBase {
            let i = session.mixerBand.rawValue
            session.editLook("mixer.drag") { look in
                look.mixer.updateBand(i) { b in
                    b.hue = min(max(base.0 + Double(d.width) / 200, -1), 1)
                    b.saturation = min(max(base.1 - Double(d.height) / 200, -1), 1)
                }
            }
            session.pulseArea(hold: .milliseconds(1200))
        } else if let base = maskBase {
            let fit = session.canvasState.fitRect
            guard fit.width > 0 else { return }
            let kind = session.maskKind
            session.editLook("mask.drag") { look in
                guard let i = look.masks.firstIndex(where: { $0.kind == kind }) else { return }
                look.masks[i].centerX = min(max(base.0 + Double(d.width / fit.width), 0), 1)
                look.masks[i].centerY = min(max(base.1 - Double(d.height / fit.height), 0), 1)
            }
            session.pulseArea(hold: .milliseconds(1200))
        }
    }
}
