import SwiftUI
import LooksEngine

/// 手機版曲線編輯器：框是寬的（約 270×150），左邊四個起手形狀，右邊四個通道。
/// 拖點時手指會蓋住點，所以點上拉出十字線，並在手指上方（靠上緣時改在下方）顯示放大的點與「輸入→輸出」。
/// 與共用的 `CurveEditor` 相比只換版面與拖曳回饋，數學都用 `CurveMath`。
struct PhoneCurveEditor: View {
    @Binding var curves: Curves
    var histograms: [CurveChannel: [Double]] = [:]
    var probeX: Double?
    @State private var channel: CurveChannel = .luma
    @State private var active: Int?
    @State private var finger: CGPoint?
    @State private var pendingDelete = false
    @State private var moved = false
    @State private var lastTap: (index: Int, time: Date)?

    private let hit: CGFloat = 26
    private let removeMargin: CGFloat = 30

    private var points: [CurvePoint] { CurveMath.expanded(curves[channel]) }
    private func commit(_ p: [CurvePoint]) { curves[channel] = CurveMath.compacted(p) }

    var body: some View {
        HStack(spacing: 8) {
            presets
            box
            channels
        }
        .frame(height: 150)
        .onAppear { if ProcessInfo.processInfo.arguments.contains("-loupeDemo") { demoLoupe() } }
        .accessibilityElement(children: .contain).accessibilityIdentifier("panel.curves")
    }

    /// 除錯用（`-loupeDemo`）：假裝正在拖一個點，截圖檢查放大鏡。
    private func demoLoupe() {
        commit([.init(x: 0, y: 0), .init(x: 0.4, y: 0.55), .init(x: 1, y: 1)])
        active = 1
        finger = CGPoint(x: 110, y: 60)
    }

    // MARK: 兩側

    private var presets: some View {
        VStack(spacing: 2) {
            ForEach(Array(CurveMath.Preset.allCases.enumerated()), id: \.offset) { _, preset in
                Button { withAnimation(Tokens.Motion.spring) { commit(preset.points) }; Haptics.snap() } label: {
                    Glyph(points: preset.points).frame(width: 22, height: 22)
                        .frame(width: 38, height: 36)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name(preset)).accessibilityIdentifier("curve.preset.\(name(preset))")
            }
        }
    }

    private func name(_ p: CurveMath.Preset) -> String {
        switch p {
        case .line: "直線"
        case .sCurve: "S 型"
        case .invertedS: "反 S"
        case .liftBlacks: "黑色抬高"
        }
    }

    private var channels: some View {
        VStack(spacing: 2) {
            ForEach(CurveChannel.allCases) { c in
                Button { withAnimation(Tokens.Motion.fade) { channel = c } } label: {
                    Circle().fill(c.color).frame(width: 16, height: 16)
                        .overlay(Circle().stroke(.white, lineWidth: channel == c ? 2 : 0).padding(-4))
                        .overlay(alignment: .trailing) {
                            if !curves[c].isEmpty { Circle().fill(Tokens.Palette.textSecondary).frame(width: 4, height: 4).offset(x: 11) }
                        }
                        .frame(width: 38, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(c.title).accessibilityValue(channel == c ? "已選" : "")
                .accessibilityAddTraits(channel == c ? .isSelected : [])
                .accessibilityIdentifier("curve.channel.\(c.rawValue)")
            }
        }
    }

    // MARK: 框

    private var box: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                RoundedRectangle(cornerRadius: Tokens.Radius.m).fill(Tokens.Palette.surface)
                Canvas { ctx, sz in draw(&ctx, sz) }.allowsHitTesting(false)
                edgeBands
                ForEach(Array(points.enumerated()), id: \.offset) { i, p in handle(i, p, size: size) }
                if let i = active, points.indices.contains(i), let f = finger { loupe(points[i], finger: f, size: size) }
            }
            .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.m))
            .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.m).stroke(Tokens.Palette.hairline, lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(dragGesture(size: size))
        }
    }

    @ViewBuilder private var edgeBands: some View {
        if let edge = channel.edgeColors {
            VStack(spacing: 0) {
                Rectangle().fill(edge.top).frame(height: 4)
                Spacer()
                Rectangle().fill(edge.bottom).frame(height: 4)
            }.allowsHitTesting(false)
        }
    }

    private func pos(_ p: CurvePoint, _ size: CGSize) -> CGPoint { CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height) }
    private func norm(_ l: CGPoint, _ size: CGSize) -> CurvePoint {
        CurvePoint(x: Double(l.x / size.width), y: Double(1 - l.y / size.height))
    }

    private func handle(_ i: Int, _ p: CurvePoint, size: CGSize) -> some View {
        let on = active == i
        return Circle().fill(channel.color)
            .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 1))
            .frame(width: on ? 14 : 11, height: on ? 14 : 11)
            .opacity(on && pendingDelete ? 0.3 : 1)
            .position(pos(p, size))
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(channel.title)控制點 \(i + 1)")
            .accessibilityValue("輸入 \(Int(p.x * 100)) 輸出 \(Int(p.y * 100))")
            .accessibilityIdentifier("curve.point.\(i)")
            .accessibilityAdjustableAction { dir in
                commit(CurveMath.moved(points, index: i, to: .init(x: p.x, y: p.y + (dir == .increment ? 0.02 : -0.02))))
            }
    }

    private func loupe(_ p: CurvePoint, finger: CGPoint, size: CGSize) -> some View {
        let at = pos(p, size)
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
                .font(Tokens.Font.value).foregroundStyle(pendingDelete ? Tokens.Palette.clipHighlight : Tokens.Palette.textPrimary)
                .frame(width: w, height: h)
                .glassEffect(.regular, in: Capsule())
                .position(x: cx, y: cy)
        }
        .allowsHitTesting(false)
    }

    // MARK: 手勢

    private func nearest(_ l: CGPoint, _ size: CGSize) -> Int? {
        points.enumerated().map { ($0.offset, hypot(pos($0.element, size).x - l.x, pos($0.element, size).y - l.y)) }
            .filter { $0.1 <= hit }.min { $0.1 < $1.1 }?.0
    }

    private func outside(_ l: CGPoint, _ size: CGSize) -> Bool {
        l.x < -removeMargin || l.x > size.width + removeMargin || l.y < -removeMargin || l.y > size.height + removeMargin
    }

    private func dragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { g in
                finger = g.location
                if active == nil {
                    active = nearest(g.startLocation, size)
                    moved = false
                }
                if !moved, hypot(g.translation.width, g.translation.height) > 4 {
                    moved = true
                    if active == nil, let r = CurveMath.inserted(points, at: norm(g.startLocation, size)) {
                        commit(r.points); active = r.index; Haptics.snap()
                    }
                }
                guard moved, let i = active else { return }
                let interior = i > 0 && i < points.count - 1
                let out = interior && outside(g.location, size)
                if out != pendingDelete { pendingDelete = out; if out { Haptics.snap() } }
                if !out { commit(CurveMath.moved(points, index: i, to: norm(g.location, size))) }
            }
            .onEnded { g in
                defer { active = nil; finger = nil; pendingDelete = false; moved = false }
                if moved, let i = active {
                    if pendingDelete { commit(CurveMath.removed(points, index: i)) }
                    return
                }
                tapped(g.startLocation, hitIndex: active, size: size)
            }
    }

    /// 沒移動的點一下：點在空白處加點；連點兩下已有的點，中間點刪除、端點歸位。
    private func tapped(_ l: CGPoint, hitIndex: Int?, size: CGSize) {
        guard let i = hitIndex else {
            if let r = CurveMath.inserted(points, at: norm(l, size)) { commit(r.points); Haptics.snap() }
            return
        }
        if let last = lastTap, last.index == i, Date().timeIntervalSince(last.time) < 0.35 {
            let isEnd = i == 0 || i == points.count - 1
            commit(isEnd ? CurveMath.moved(points, index: i, to: .init(x: i == 0 ? 0 : 1, y: i == 0 ? 0 : 1))
                         : CurveMath.removed(points, index: i))
            lastTap = nil
        } else {
            lastTap = (i, Date())
        }
    }

    // MARK: 繪製

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        if let h = histograms[channel], let peak = h.max(), peak > 0 {
            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height))
            for (i, v) in h.enumerated() {
                path.addLine(to: CGPoint(x: size.width * Double(i) / Double(h.count - 1),
                                         y: size.height * (1 - 0.85 * sqrt(v / peak))))
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            ctx.fill(path, with: .color(channel.color.opacity(channel == .luma ? 0.16 : 0.24)))
        }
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
        let spline = CurveMath.Spline(points: points)
        var curve = Path()
        for i in 0...96 {
            let x = Double(i) / 96
            let pt = CGPoint(x: x * size.width, y: (1 - spline.value(at: x)) * size.height)
            i == 0 ? curve.move(to: pt) : curve.addLine(to: pt)
        }
        ctx.stroke(curve, with: .color(channel.color), style: .init(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        if let x = probeX {
            var line = Path()
            line.move(to: CGPoint(x: x * size.width, y: 0)); line.addLine(to: CGPoint(x: x * size.width, y: size.height))
            ctx.stroke(line, with: .color(.white.opacity(0.8)), style: .init(lineWidth: 1, dash: [4, 3]))
            let y = spline.value(at: x)
            ctx.fill(Path(ellipseIn: CGRect(x: x * size.width - 4, y: (1 - y) * size.height - 4, width: 8, height: 8)), with: .color(.white))
        }
    }

    private struct Glyph: View {
        let points: [CurvePoint]
        var body: some View {
            Canvas { ctx, size in
                let s = CurveMath.Spline(points: points)
                var path = Path()
                for i in 0...32 {
                    let x = Double(i) / 32
                    let pt = CGPoint(x: x * size.width, y: (1 - s.value(at: x)) * size.height)
                    i == 0 ? path.move(to: pt) : path.addLine(to: pt)
                }
                ctx.stroke(path, with: .color(Tokens.Palette.textPrimary), style: .init(lineWidth: 2, lineCap: .round))
            }
        }
    }
}
