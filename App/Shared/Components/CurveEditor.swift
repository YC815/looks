import SwiftUI
import LooksEngine

enum CurveChannel: String, CaseIterable, Identifiable {
    case luma, red, green, blue
    var id: String { rawValue }

    var title: String {
        switch self {
        case .luma: "亮度"
        case .red: "紅"
        case .green: "綠"
        case .blue: "藍"
        }
    }
    var color: Color {
        switch self {
        case .luma: Tokens.Palette.textPrimary
        case .red: Tokens.Palette.red
        case .green: Tokens.Palette.green
        case .blue: Tokens.Palette.blue
        }
    }
    /// 框上緣與下緣的顏色。亮度通道無。
    var edgeColors: (top: Color, bottom: Color)? {
        switch self {
        case .luma: nil
        case .red: (Tokens.Palette.red, Tokens.Palette.cyan)
        case .green: (Tokens.Palette.green, Tokens.Palette.magenta)
        case .blue: (Tokens.Palette.blue, Tokens.Palette.yellow)
        }
    }
}

extension Curves {
    subscript(channel: CurveChannel) -> [CurvePoint] {
        get {
            switch channel {
            case .luma: luma
            case .red: red
            case .green: green
            case .blue: blue
            }
        }
        set {
            switch channel {
            case .luma: luma = newValue
            case .red: red = newValue
            case .green: green = newValue
            case .blue: blue = newValue
            }
        }
    }
}

/// 曲線編輯器。
/// `stacked`（Mac）：通道在上、方框、起手形狀在下。
/// `wide`（手機）：寬框，起手形狀在左、通道在右，抽屜高度只要 150；拖點時手指會蓋住點，
/// 所以點上拉出十字線，並在手指上方（靠上緣時改在下方）顯示「輸入→輸出」。
struct CurveEditor: View {
    enum Layout { case stacked, wide }

    @Binding var curves: Curves
    /// 各通道 256 個值（0...1 或任意非負，內部正規化）。
    var histograms: [CurveChannel: [Double]] = [:]
    /// 照片上被點到的亮度（0...1），畫成一條直線。
    var probeX: Double?
    @State private var channel: CurveChannel
    @State private var draggingIndex: Int?
    @State private var pendingDelete = false
    @State private var grabOffset = CGSize.zero
    @State private var finger: CGPoint?
    private let layout: Layout
    /// 一次拖曳的開始與結束（復原把整次拖曳併成一步）。
    var onEditingChanged: (Bool) -> Void = { _ in }

    init(curves: Binding<Curves>, histograms: [CurveChannel: [Double]] = [:], probeX: Double? = nil,
         initialChannel: CurveChannel = .luma, layout: Layout = Platform.isPhone ? .wide : .stacked,
         onEditingChanged: @escaping (Bool) -> Void = { _ in }) {
        self.onEditingChanged = onEditingChanged
        self._curves = curves
        self.histograms = histograms
        self.probeX = probeX
        self._channel = State(initialValue: initialChannel)
        self.layout = layout
    }

    private let removeMargin: CGFloat = 28
    private var wide: Bool { layout == .wide }

    var body: some View {
        Group {
            if wide {
                HStack(spacing: 8) { presetRow; box; channelPicker }.frame(height: 150)
            } else {
                VStack(spacing: Tokens.Space.m) {
                    channelPicker
                    // 1100×700 的最小視窗，右欄在曲線下不必捲動：方框不超過 210 點。
                    box.aspectRatio(1, contentMode: .fit).frame(maxWidth: 210)
                    presetRow
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("curve.editor")
        .onAppear { if wide, ProcessInfo.processInfo.arguments.contains("-loupeDemo") { demoLoupe() } }
    }

    /// 除錯用（`-loupeDemo`）：假裝正在拖一個點，截圖檢查放大圈。
    private func demoLoupe() {
        commit([.init(x: 0, y: 0), .init(x: 0.4, y: 0.55), .init(x: 1, y: 1)])
        draggingIndex = 1
        finger = CGPoint(x: 110, y: 60)
    }

    /// 通道鈕與起手形狀鈕共用的排列：Mac 橫排，手機直排。
    private var rowLayout: AnyLayout {
        wide ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: Tokens.Space.s))
    }
    private var cell: CGSize { wide ? CGSize(width: 38, height: 36) : CGSize(width: Tokens.Size.touch, height: Tokens.Size.touch) }

    private var points: [CurvePoint] { CurveMath.expanded(curves[channel]) }

    private func commit(_ p: [CurvePoint]) { curves[channel] = CurveMath.compacted(p) }

    // MARK: 通道

    private var channelPicker: some View {
        rowLayout {
            ForEach(CurveChannel.allCases) { c in
                Button { withAnimation(Tokens.Motion.fade) { channel = c } } label: {
                    Circle().fill(c.color)
                        .frame(width: 16, height: 16)
                        .overlay(Circle().stroke(.white, lineWidth: channel == c ? 2 : 0).padding(-4))
                        .overlay(alignment: wide ? .trailing : .bottom) {
                            if !curves[c].isEmpty {
                                Circle().fill(Tokens.Palette.textSecondary).frame(width: 4, height: 4)
                                    .offset(x: wide ? 11 : 0, y: wide ? 0 : 12)
                            }
                        }
                        .frame(width: cell.width, height: cell.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(c.title)
                .accessibilityValue(channel == c ? "已選" : "")
                .accessibilityAddTraits(channel == c ? .isSelected : [])
                .accessibilityIdentifier("curve.channel.\(c.rawValue)")
            }
        }
        .frame(maxWidth: wide ? nil : .infinity)
    }

    // MARK: 框

    /// 手勢區比畫出來的方框每邊多 `handleInset` 點：兩個端點正好在方框的角上，
    /// 沒有這圈緣，點的外半邊按下去不屬於任何東西（獨立測試：端點拖不動）。
    private var inset: CGFloat { CurveMath.handleInset }

    private var box: some View {
        GeometryReader { geo in
            let outer = geo.size
            let size = CGSize(width: max(outer.width - 2 * inset, 1), height: max(outer.height - 2 * inset, 1))
            ZStack(alignment: .topLeading) {
                ZStack {
                    RoundedRectangle(cornerRadius: Tokens.Radius.m)
                        .fill(Tokens.Palette.surface)
                    CurveCanvas(points: points, histogram: histograms[channel], channel: channel,
                                probeX: probeX, dimmedDelete: pendingDelete)
                }
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.m))
                .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.m).stroke(Tokens.Palette.hairline, lineWidth: 1))
                .offset(x: inset, y: inset)
                // 控制點不裁切：角上的端點要完整畫出來。
                ZStack {
                    ForEach(Array(points.enumerated()), id: \.offset) { i, p in
                        pointHandle(i, p, size: size)
                    }
                    if wide, let i = draggingIndex, points.indices.contains(i), let f = finger {
                        loupe(points[i], finger: f, size: size)
                    }
                }
                .frame(width: size.width, height: size.height)
                .offset(x: inset, y: inset)
            }
            .frame(width: outer.width, height: outer.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(editGesture(size: size))
            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { v in
                if let i = nearestPoint(to: inBox(v.location), size: size) { removeOrReset(i) }
            })
        }
    }

    /// 手勢座標（含外圈）→ 方框座標。
    private func inBox(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - inset, y: p.y - inset) }

    private func position(_ p: CurvePoint, in size: CGSize) -> CGPoint {
        CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height)
    }

    /// 控制點只負責畫與輔助使用；手勢全部由框上的 editGesture 處理，避免子層與父層搶手勢。
    private func pointHandle(_ i: Int, _ p: CurvePoint, size: CGSize) -> some View {
        let active = draggingIndex == i
        return Circle()
            .fill(channel.color)
            .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 1))
            .frame(width: active ? 16 : 12, height: active ? 16 : 12)
            .opacity(active && pendingDelete ? 0.35 : 1)
            .frame(width: Tokens.Size.touch, height: Tokens.Size.touch)
            .allowsHitTesting(false)
            .position(position(p, in: size))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(channel.title)控制點 \(i + 1)")
            .accessibilityValue("輸入 \(Int(p.x * 100)) 輸出 \(Int(p.y * 100))")
            .accessibilityIdentifier("curve.point.\(i)")
            .accessibilityAdjustableAction { dir in
                let dy = dir == .increment ? 0.02 : -0.02
                commit(CurveMath.moved(points, index: i, to: .init(x: p.x, y: p.y + dy)))
            }
    }

    /// 離點最近、且在觸控半徑內的控制點。
    private func nearestPoint(to loc: CGPoint, size: CGSize) -> Int? {
        CurveMath.nearestPoint(points, to: loc, size: size, radius: Tokens.Size.touch / 2)
    }

    private func normalized(_ loc: CGPoint, size: CGSize) -> CurvePoint {
        CurvePoint(x: Double(loc.x / size.width), y: Double(1 - loc.y / size.height))
    }

    private func isOutside(_ loc: CGPoint, size: CGSize) -> Bool {
        loc.x < -removeMargin || loc.x > size.width + removeMargin
            || loc.y < -removeMargin || loc.y > size.height + removeMargin
    }

    private func drag(index: Int, to loc: CGPoint, size: CGSize) {
        draggingIndex = index
        let interior = index > 0 && index < points.count - 1
        let out = interior && isOutside(loc, size: size)
        if out != pendingDelete { pendingDelete = out; if out { Haptics.snap() } }
        guard !out else { return }
        commit(CurveMath.moved(points, index: index, to: normalized(loc, size: size)))
    }

    private func endDrag(index: Int) {
        if pendingDelete { commit(CurveMath.removed(points, index: index)) }
        draggingIndex = nil
        pendingDelete = false
    }

    private func removeOrReset(_ i: Int) {
        let isEnd = i == 0 || i == points.count - 1
        if isEnd {
            commit(CurveMath.moved(points, index: i, to: .init(x: i == 0 ? 0 : 1, y: i == 0 ? 0 : 1)))
        } else {
            commit(CurveMath.removed(points, index: i))
        }
    }

    /// 按在控制點上就拖那個點；按在空白處就加點並接著拖。
    private func editGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { g in
                let location = inBox(g.location)
                finger = location
                if draggingIndex == nil { onEditingChanged(true); beginDrag(at: inBox(g.startLocation), size: size) }
                if let i = draggingIndex {
                    drag(index: i, to: CGPoint(x: location.x + grabOffset.width, y: location.y + grabOffset.height), size: size)
                }
            }
            .onEnded { _ in
                if let i = draggingIndex { endDrag(index: i) }
                grabOffset = .zero
                finger = nil
                onEditingChanged(false)
            }
    }

    private func beginDrag(at start: CGPoint, size: CGSize) {
        if let i = nearestPoint(to: start, size: size) {
            let p = position(points[i], in: size)
            grabOffset = CGSize(width: p.x - start.x, height: p.y - start.y)
            draggingIndex = i
            return
        }
        grabOffset = .zero
        // 外圈只為了按得到角上的端點；在外圈空白處按下不加點。
        guard start.x >= 0, start.x <= size.width, start.y >= 0, start.y <= size.height,
              let r = CurveMath.inserted(points, at: normalized(start, size: size)) else { return }
        commit(r.points)
        draggingIndex = r.index
        Haptics.snap()
    }

    /// 拖點時的放大圈：十字線、點上的圓圈、手指上方的「輸入→輸出」。
    private func loupe(_ p: CurvePoint, finger: CGPoint, size: CGSize) -> some View {
        let at = position(p, in: size)
        let above = finger.y > 64
        let w: CGFloat = 78, h: CGFloat = 30
        let cx = min(max(at.x, w / 2 + 2), size.width - w / 2 - 2)
        let cy = above ? finger.y - 52 : finger.y + 52
        return ZStack {
            Path { path in
                path.move(to: CGPoint(x: at.x, y: 0)); path.addLine(to: CGPoint(x: at.x, y: size.height))
                path.move(to: CGPoint(x: 0, y: at.y)); path.addLine(to: CGPoint(x: size.width, y: at.y))
            }
            .stroke(Color.white.opacity(0.5), style: .init(lineWidth: 1, dash: [3, 3]))
            Circle().stroke(Color.white, lineWidth: 2).frame(width: 22, height: 22).position(at)
            Text("\(Int((p.x * 100).rounded()))→\(Int((p.y * 100).rounded()))")
                .font(Tokens.Font.value)
                .foregroundStyle(pendingDelete ? Tokens.Palette.clipHighlight : Tokens.Palette.textPrimary)
                .frame(width: w, height: h)
                .glassEffect(.regular, in: Capsule())
                .position(x: cx, y: cy)
        }
        .allowsHitTesting(false)
    }

    // MARK: 起手形狀

    private var presetRow: some View {
        rowLayout {
            ForEach(Array(CurveMath.Preset.allCases.enumerated()), id: \.offset) { _, preset in
                Button { withAnimation(Tokens.Motion.spring) { commit(preset.points) }; if wide { Haptics.snap() } } label: {
                    PresetGlyph(points: preset.points)
                        .frame(width: wide ? 22 : 28, height: wide ? 22 : 28)
                        .frame(width: cell.width, height: cell.height)
                        .modifier(PresetBackground(flat: wide))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(presetName(preset))
                .accessibilityIdentifier("curve.preset.\(presetName(preset))")
            }
        }
    }

    private func presetName(_ p: CurveMath.Preset) -> String {
        switch p {
        case .line: "直線"
        case .sCurve: "S 型"
        case .invertedS: "反 S"
        case .liftBlacks: "黑色抬高"
        }
    }
}

/// 手機的抽屜本身已是玻璃，鈕用平底；Mac 的鈕用互動玻璃。
private struct PresetBackground: ViewModifier {
    let flat: Bool

    func body(content: Content) -> some View {
        if flat {
            content.background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.08)))
        } else {
            content.glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: Tokens.Radius.s))
        }
    }
}

private struct PresetGlyph: View {
    let points: [CurvePoint]
    var body: some View {
        Canvas { ctx, size in
            let s = CurveMath.Spline(points: points)
            let steps = 32
            // 曲線與對角線之間上色：高於對角線（提亮）暖色，低於（壓暗）冷色。直線沒有色塊。
            for i in 0..<steps {
                let x0 = Double(i) / Double(steps)
                let m = x0 + 0.5 / Double(steps)
                let c = s.value(at: m)
                guard abs(c - m) > 0.01 else { continue }
                let rect = CGRect(x: x0 * size.width, y: (1 - max(c, m)) * size.height,
                                  width: size.width / Double(steps) + 0.5, height: abs(c - m) * size.height)
                ctx.fill(Path(rect), with: .color((c > m ? Tokens.Palette.warning : Tokens.Palette.clipShadow).opacity(0.55)))
            }
            var ref = Path()
            ref.move(to: CGPoint(x: 0, y: size.height)); ref.addLine(to: CGPoint(x: size.width, y: 0))
            ctx.stroke(ref, with: .color(Tokens.Palette.textTertiary.opacity(0.7)), style: .init(lineWidth: 1, dash: [2, 2]))
            var path = Path()
            for i in 0...steps {
                let x = Double(i) / Double(steps)
                let pt = CGPoint(x: x * size.width, y: (1 - s.value(at: x)) * size.height)
                i == 0 ? path.move(to: pt) : path.addLine(to: pt)
            }
            ctx.stroke(path, with: .color(Tokens.Palette.textPrimary), style: .init(lineWidth: 2, lineCap: .round))
            // 兩個端點畫成圓點：黑色抬高的左端點離開角落。
            for p in [points.first, points.last].compactMap({ $0 }) {
                let c = CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 2.5, y: c.y - 2.5, width: 5, height: 5)), with: .color(Tokens.Palette.textPrimary))
            }
        }
    }
}

/// 曲線框的繪製層：直方圖、格線、上下緣色帶、曲線、探針。
private struct CurveCanvas: View {
    let points: [CurvePoint]
    let histogram: [Double]?
    let channel: CurveChannel
    let probeX: Double?
    let dimmedDelete: Bool

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                drawHistogram(&ctx, size)
                drawGrid(&ctx, size)
                drawCurve(&ctx, size)
                drawProbe(&ctx, size)
            }
            edgeBands
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder private var edgeBands: some View {
        if let edge = channel.edgeColors {
            VStack(spacing: 0) {
                Rectangle().fill(edge.top).frame(height: 4)
                Spacer()
                Rectangle().fill(edge.bottom).frame(height: 4)
            }
        }
    }

    private func drawHistogram(_ ctx: inout GraphicsContext, _ size: CGSize) {
        guard let h = histogram, let peak = h.max(), peak > 0 else { return }
        var path = Path()
        path.move(to: CGPoint(x: 0, y: size.height))
        for (i, v) in h.enumerated() {
            let x = size.width * Double(i) / Double(h.count - 1)
            path.addLine(to: CGPoint(x: x, y: size.height * (1 - 0.85 * sqrt(v / peak))))
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()
        ctx.fill(path, with: .color(channel.color.opacity(channel == .luma ? 0.16 : 0.24)))
    }

    private func drawGrid(_ ctx: inout GraphicsContext, _ size: CGSize) {
        var grid = Path()
        for i in 1..<4 {
            let f = CGFloat(i) / 4
            grid.move(to: CGPoint(x: f * size.width, y: 0)); grid.addLine(to: CGPoint(x: f * size.width, y: size.height))
            grid.move(to: CGPoint(x: 0, y: f * size.height)); grid.addLine(to: CGPoint(x: size.width, y: f * size.height))
        }
        ctx.stroke(grid, with: .color(.white.opacity(0.07)), lineWidth: 1)
        var diag = Path()
        diag.move(to: CGPoint(x: 0, y: size.height)); diag.addLine(to: CGPoint(x: size.width, y: 0))
        ctx.stroke(diag, with: .color(.white.opacity(0.14)), style: .init(lineWidth: 1, dash: [3, 4]))
    }

    private func drawCurve(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let spline = CurveMath.Spline(points: points)
        var path = Path()
        let n = 96
        for i in 0...n {
            let x = Double(i) / Double(n)
            let pt = CGPoint(x: x * size.width, y: (1 - spline.value(at: x)) * size.height)
            i == 0 ? path.move(to: pt) : path.addLine(to: pt)
        }
        ctx.stroke(path, with: .color(channel.color), style: .init(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
    }

    private func drawProbe(_ ctx: inout GraphicsContext, _ size: CGSize) {
        guard let x = probeX else { return }
        var line = Path()
        line.move(to: CGPoint(x: x * size.width, y: 0))
        line.addLine(to: CGPoint(x: x * size.width, y: size.height))
        ctx.stroke(line, with: .color(.white.opacity(0.8)), style: .init(lineWidth: 1, dash: [4, 3]))
        let y = CurveMath.Spline(points: points).value(at: x)
        let dot = CGRect(x: x * size.width - 4, y: (1 - y) * size.height - 4, width: 8, height: 8)
        ctx.fill(Path(ellipseIn: dot), with: .color(.white))
    }
}
