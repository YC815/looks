import SwiftUI
import LooksEngine

/// 照片區：縮放、按住比較、分隔線、混色與曲線取色、遮罩拖曳。
struct PhotoStage: View {
    let session: EditSession
    @State private var split = 0.5
    @State private var mixerBase: (Double, Double)?
    @State private var pressStart: Date?
    @State private var wasOn = false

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

    /// 過曝警示要看得清楚；遮罩範圍只淡淡標出；色帶與亮度區間：範圍外變灰，範圍內留彩色。
    private var overlayOpacity: Double {
        switch session.overlayKind {
        case .clipping: 0.5
        case .mask: 0.12
        default: 0.85
        }
    }

    @ViewBuilder private var canvas: some View {
        if let images {
            PhotoCanvas(image: images.main, overlay: preview.overlay, overlayOpacity: overlayOpacity, comparison: images.comparison, split: $split,
                        onTap: { tapped($0) },
                        onHoldBegan: { holdBegan($0) },
                        onHoldEnded: { _ in holdEnded() },
                        onHoldDrag: { holdDragged($0) },
                        canvasState: session.canvasState,
                        splitLabels: images.comparison == nil ? nil : ("校正前", "校正後"))
                .aspectRatio(CGFloat(images.main.width) / CGFloat(max(images.main.height, 1)), contentMode: .fit)
                .overlay { maskHandles }
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(alignment: .topLeading) { badges.padding(10).allowsHitTesting(false) }
                .overlay(alignment: .bottomTrailing) { compareButton.padding(10) }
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

    /// 線性、放射遮罩：照片上畫出範圍與把手，直接拖（把手觸控範圍 44 點）。
    @ViewBuilder private var maskHandles: some View {
        if session.step == .look, session.tool == .masks, session.holdMode == .none,
           let mask = session.activeLook.masks.first(where: { $0.kind == session.maskKind }),
           mask.kind == .linear || mask.kind == .radial {
            let kind = mask.kind
            MaskHandles(mask: mask, canvas: session.canvasState) { new in
                session.editLook("mask.handles") { look in
                    guard let i = look.masks.firstIndex(where: { $0.kind == kind }) else { return }
                    look.masks[i] = new
                }
            } onEnd: { session.endEditing() } onBegin: { session.editingChanged(true) }
        }
    }

    // MARK: 比較按鈕

    /// 按住＝看比較圖（步驟一：原圖；步驟二：沒套 Look）；快點一下＝固定開著，再點關掉。
    private var compareButton: some View {
        let on = session.holdMode != .none
        return Image(systemName: "eye")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(on ? Color.black : Tokens.Palette.textPrimary)
            .frame(width: 44, height: 44)
            .background(Circle().fill(on ? Tokens.Palette.fill : Color.black.opacity(0.35)))
            .glassEffect(.regular, in: Circle())
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard pressStart == nil else { return }
                    pressStart = Date()
                    wasOn = session.holdMode != .none
                    session.holdMode = wasOn ? .none : (inCorrection ? .original : .noLook)
                }
                .onEnded { _ in
                    // 長按：放開就回來。快點：維持剛切換的狀態。
                    if let t = pressStart, Date().timeIntervalSince(t) > 0.3 { session.holdMode = .none }
                    pressStart = nil
                })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("比較").accessibilityValue(on ? "開" : "關")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { session.holdMode = on ? .none : (inCorrection ? .original : .noLook) }
            .accessibilityIdentifier("compare.button")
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
            if preview.areaVisible, preview.overlay != nil, session.tool == .mixer || session.tool == .wheels {
                FlagBadge(text: "亮處會變", symbol: "circle.lefthalf.filled")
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
            session.pulseArea(hold: .milliseconds(2000))
        case .curves:
            session.probeX = s.lightness
            Haptics.snap()
        default: break
        }
    }

    private var dragsTool: Bool {
        session.step == .look && session.tool == .mixer
    }

    private func holdBegan(_ fingers: Int) {
        if dragsTool {
            let band = session.activeLook.mixer.bands[session.mixerBand.rawValue]
            mixerBase = (band.hue, band.saturation)
            session.editingChanged(true)
            session.pulseArea(hold: .milliseconds(1200))
            return
        }
        session.holdMode = fingers >= 2 || inCorrection ? .original : .noLook
    }

    private func holdEnded() {
        mixerBase = nil
        session.endEditing()
        if !dragsTool { session.holdMode = .none }
    }

    private func holdDragged(_ d: CGSize) {
        if let base = mixerBase {
            let i = session.mixerBand.rawValue
            session.editLook("mixer.drag") { look in
                look.mixer.setBand(i) { b in
                    b.hue = min(max(base.0 + Double(d.width) / 200, -1), 1)
                    b.saturation = min(max(base.1 - Double(d.height) / 200, -1), 1)
                }
            }
            session.pulseArea(hold: .milliseconds(1200))
        }
    }
}
