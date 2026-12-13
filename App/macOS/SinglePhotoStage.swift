import SwiftUI
import LooksEngine

/// 中間的單張大圖，加上下方的代表照與標籤。
struct SinglePhotoStage: View {
    let session: EditSession
    @State private var split = 0.5
    @State private var dragStart: Double?

    private var preview: PreviewState { session.preview }
    private var inCorrection: Bool { session.step == .correction }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                canvas
                maskHandles
                statusBadges.padding(14)
            }
            bottomBar
        }
        .onChange(of: dragsTool, initial: true) { session.canvasState.dragEngages = dragsTool }
    }

    // MARK: 影像

    /// 左圖與右圖。步驟一：原圖｜校正後；步驟二：成品，按住 `\` 看沒套 Look。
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
            PhotoCanvas(image: images.main, overlay: preview.overlay, overlayOpacity: clippingOverlay ? 0.5 : 0.28, comparison: images.comparison, split: $split,
                        onTap: { tapped($0) },
                        onHoldBegan: { holdBegan($0) },
                        onHoldEnded: { _ in holdEnded() },
                        onHoldDrag: { holdDragged($0) },
                        onHover: { hovered($0) },
                        canvasState: session.canvasState)
                .padding(10)
        } else {
            VStack(spacing: 12) {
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

    /// 線性、放射遮罩：照片上畫出範圍與把手，直接拖。
    @ViewBuilder private var maskHandles: some View {
        if session.step == .look, session.tool == .masks, session.holdMode == .none, !inCorrection,
           let mask = session.activeLook.masks.first(where: { $0.kind == session.maskKind }),
           mask.kind == .linear || mask.kind == .radial {
            let kind = mask.kind
            MaskHandles(mask: mask, canvas: session.canvasState) { new in
                session.editLook("mask.handles") { look in
                    guard let i = look.masks.firstIndex(where: { $0.kind == kind }) else { return }
                    look.masks[i] = new
                }
            } onEnd: { session.endEditing() }
            .padding(10)
        }
    }

    private var clippingOverlay: Bool {
        if case .clipping = session.overlayKind { return true }
        return false
    }

    private var statusBadges: some View {
        VStack(alignment: .leading, spacing: 8) {
            if session.isAnalyzing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("\(session.analysisDone)/\(session.analysisTotal)").font(Tokens.Font.value)
                }
                .padding(.horizontal, 12).padding(.vertical, 7)
                .glassEffect(.regular, in: Capsule())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("分析進度")
                .accessibilityValue("\(session.analysisDone)/\(session.analysisTotal)")
                .accessibilityIdentifier("analysis.progress")
            }
            if session.holdMode != .none {
                FlagBadge(text: session.holdMode == .original ? "原圖" : "沒套 Look", symbol: "eye")
            }
        }
    }

    // MARK: 底部

    @ViewBuilder private var bottomBar: some View {
        if session.step == .look && session.isBatch && !session.representativeIDs.isEmpty {
            RepresentativeStrip(session: session)
        } else if let e = session.current, !e.auto.flags.isEmpty, inCorrection {
            HStack(spacing: 8) {
                ForEach(e.auto.flags, id: \.self) { flag in
                    FlagBadge(text: flag.label, symbol: flag.symbol, tone: flag.isCaution ? .caution : .info)
                }
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: 互動

    /// 游標移動：混色顯示游標下是哪個色帶，曲線顯示游標下的亮度，不必點。
    private func hovered(_ p: CGPoint?) {
        var band: ColorBand?
        var probe: Double?
        if session.step == .look, let p, let image = preview.image, let s = ColorSampling.sample(image, at: p) {
            switch session.tool {
            case .mixer: band = s.chroma > 0.02 ? ColorBand(rawValue: s.band) : nil
            case .curves: probe = s.lightness
            default: break
            }
        }
        if session.hoverBand != band { session.hoverBand = band }
        if session.tool == .curves, session.probeX != probe { session.probeX = probe }
    }

    private func tapped(_ p: CGPoint) {
        guard let image = preview.image, let s = ColorSampling.sample(image, at: p) else { return }
        switch session.tool {
        case .mixer:
            if let band = ColorBand(rawValue: s.band) { session.mixerBand = band }
            session.pulseArea(hold: .milliseconds(1200))
        case .curves:
            session.probeX = s.lightness
        default: break
        }
    }

    @State private var dragBase: (Double, Double)?
    @State private var maskBase: (Double, Double)?

    private var dragsTool: Bool {
        session.step == .look && (session.tool == .mixer || (session.tool == .masks && [.linear, .radial].contains(session.maskKind)))
    }

    private func holdBegan(_ fingers: Int) {
        if dragsTool {
            switch session.tool {
            case .mixer:
                let band = session.activeLook.mixer.bands[session.mixerBand.rawValue]
                dragBase = (band.hue, band.saturation)
            default:
                if let m = session.activeLook.masks.first(where: { $0.kind == session.maskKind }) {
                    maskBase = (m.centerX, m.centerY)
                }
            }
            session.pulseArea(hold: .milliseconds(1200))
            return
        }
        session.holdMode = fingers >= 2 || inCorrection ? .original : .noLook
    }

    private func holdEnded() {
        dragBase = nil
        maskBase = nil
        session.endEditing()
        if !dragsTool { session.holdMode = .none }
    }

    private func holdDragged(_ d: CGSize) {
        if let base = dragBase {
            let i = session.mixerBand.rawValue
            session.editLook("mixer.drag") { look in
                look.mixer.setBand(i) { b in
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

extension ColorMixer {
    var bands: [BandAdjustment] { [red, orange, yellow, green, aqua, blue, purple, magenta] }

    mutating func setBand(_ i: Int, _ body: (inout BandAdjustment) -> Void) {
        var b = bands[i]
        body(&b)
        switch i {
        case 0: red = b
        case 1: orange = b
        case 2: yellow = b
        case 3: green = b
        case 4: aqua = b
        case 5: blue = b
        case 6: purple = b
        default: magenta = b
        }
    }
}

/// 代表照：同步預覽，點了換主照片。
struct RepresentativeStrip: View {
    let session: EditSession

    var body: some View {
        let current = session.currentID
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(session.representativeIDs, id: \.self) { id in
                    if let e = session.entry(id) { cell(e, current: current) }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(maxWidth: .infinity)
        }
        .frame(height: 88)
    }

    private func cell(_ e: PhotoEntry, current: UUID?) -> some View {
        let selected = e.id == current
        return Button { session.select(e.id) } label: {
            ZStack {
                if let img = session.preview.thumbs[e.id] {
                    Image(decorative: img, scale: 1).resizable().scaledToFill()
                } else {
                    Rectangle().fill(Tokens.Palette.surface)
                }
            }
            .frame(width: e.isPortrait ? 48 : 84, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.white : Tokens.Palette.hairline, lineWidth: selected ? 2.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("代表照 \(e.name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("rep.\(e.name)")
    }
}
