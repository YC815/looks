import SwiftUI
import LooksEngine

/// 線性、放射遮罩的幾何與拖曳換算。座標是「適合視窗的照片矩形」內、原點在左下（y 向上）的點，
/// 單位與引擎一致：中心 0...1 乘寬高，線性的過渡帶半寬＝羽化 × 對角線 × 0.5。
struct MaskGeometry {
    var mask: MaskAdjustment
    /// 照片適合視窗後的大小。
    var size: CGSize

    private var diagonal: Double { Double(hypot(size.width, size.height)) }
    private var theta: Double { mask.angle * .pi / 180 }
    var dir: CGPoint { CGPoint(x: cos(theta), y: sin(theta)) }
    var perp: CGPoint { CGPoint(x: -sin(theta), y: cos(theta)) }
    var center: CGPoint { CGPoint(x: mask.centerX * size.width, y: mask.centerY * size.height) }

    private func along(_ v: CGPoint, _ t: Double) -> CGPoint {
        CGPoint(x: center.x + v.x * t, y: center.y + v.y * t)
    }

    // 線性：起點（遮罩 0）、終點（遮罩 1）。
    private var half: Double { max(mask.feather, 0.01) * 0.5 * diagonal }
    var linearStart: CGPoint { along(dir, -half) }
    var linearEnd: CGPoint { along(dir, half) }

    // 放射：邊緣（沿主軸）、羽化內緣（沿副軸）。
    var radiusPixels: Double { mask.radiusX * Double(size.width) }
    var radialEdge: CGPoint { along(dir, radiusPixels) }
    var radialFeather: CGPoint { along(perp, mask.radiusY * Double(size.height) * (1 - max(mask.feather, 0.02))) }

    mutating func moveCenter(to p: CGPoint) {
        mask.centerX = min(max(Double(p.x / size.width), 0), 1)
        mask.centerY = min(max(Double(p.y / size.height), 0), 1)
    }

    /// 拖起點或終點：另一端不動，中心、角度、羽化跟著變。
    mutating func moveLinear(end isEnd: Bool, to p: CGPoint) {
        let fixed = isEnd ? linearStart : linearEnd
        let a = isEnd ? fixed : p, b = isEnd ? p : fixed
        let v = CGPoint(x: b.x - a.x, y: b.y - a.y)
        guard hypot(v.x, v.y) > 2 else { return }
        mask.centerX = min(max(Double((a.x + b.x) / 2 / size.width), 0), 1)
        mask.centerY = min(max(Double((a.y + b.y) / 2 / size.height), 0), 1)
        mask.angle = Double(atan2(v.y, v.x)) * 180 / .pi
        mask.feather = min(max(Double(hypot(v.x, v.y)) / diagonal, 0.01), 1)
    }

    mutating func moveRadialEdge(to p: CGPoint) {
        let d = Double((p.x - center.x) * dir.x + (p.y - center.y) * dir.y)
        let r = min(max(d / Double(size.width), 0.05), 1)
        mask.radiusX = r
        mask.radiusY = r
    }

    mutating func moveRadialFeather(to p: CGPoint) {
        let d = Double((p.x - center.x) * perp.x + (p.y - center.y) * perp.y)
        let ry = max(mask.radiusY * Double(size.height), 1)
        mask.feather = min(max(1 - d / ry, 0.02), 1)
    }
}

/// 照片上的遮罩把手與範圍。只有把手吃滑鼠，其餘穿透給照片（縮放、平移照舊）。
struct MaskHandles: View {
    let mask: MaskAdjustment
    let canvas: PhotoCanvasState
    var onChange: (MaskAdjustment) -> Void
    var onEnd: () -> Void
    /// 拖曳中每次移動前呼叫（要可重複呼叫）。
    var onBegin: () -> Void = {}

    private static let space = "maskHandles"
    /// 觸控範圍：圓點很小，點得到的區域至少 44 點。
    static let hitSize: CGFloat = 44

    private enum Handle: Hashable { case center, a, b }

    var body: some View {
        let fit = canvas.fitRect
        let g = MaskGeometry(mask: mask, size: fit.size)
        ZStack {
            Canvas { ctx, _ in draw(&ctx, g: g, fit: fit) }
                .allowsHitTesting(false)
            handle(.center, at: g.center, fit: fit, g: g, filled: true)
            if mask.kind == .linear {
                handle(.a, at: g.linearStart, fit: fit, g: g)
                handle(.b, at: g.linearEnd, fit: fit, g: g)
            } else {
                handle(.a, at: g.radialEdge, fit: fit, g: g)
                handle(.b, at: g.radialFeather, fit: fit, g: g)
            }
        }
        .coordinateSpace(name: Self.space)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mask.handles")
    }

    // MARK: 座標

    /// 適合矩形內（y 向上）→ 視圖座標（含縮放、平移）。
    private func toView(_ p: CGPoint, fit: CGRect) -> CGPoint {
        let cx = canvas.viewSize.width / 2, cy = canvas.viewSize.height / 2
        let ux = fit.minX + p.x, uy = fit.minY + (fit.height - p.y)
        return CGPoint(x: (ux - cx) * canvas.scale + cx + canvas.offset.width,
                       y: (uy - cy) * canvas.scale + cy + canvas.offset.height)
    }

    private func fromView(_ v: CGPoint, fit: CGRect) -> CGPoint {
        let cx = canvas.viewSize.width / 2, cy = canvas.viewSize.height / 2
        let ux = (v.x - cx - canvas.offset.width) / canvas.scale + cx
        let uy = (v.y - cy - canvas.offset.height) / canvas.scale + cy
        return CGPoint(x: ux - fit.minX, y: fit.height - (uy - fit.minY))
    }

    // MARK: 繪製

    private func draw(_ ctx: inout GraphicsContext, g: MaskGeometry, fit: CGRect) {
        let line = GraphicsContext.Shading.color(.white)
        let shadow = GraphicsContext.Shading.color(.black.opacity(0.55))
        func stroke(_ path: Path, dash: [CGFloat] = []) {
            ctx.stroke(path, with: shadow, style: StrokeStyle(lineWidth: 3.5, dash: dash))
            ctx.stroke(path, with: line, style: StrokeStyle(lineWidth: 1.5, dash: dash))
        }
        // 只畫在照片範圍內。
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: fit.width, y: 0),
                       CGPoint(x: fit.width, y: fit.height), CGPoint(x: 0, y: fit.height)].map { toView($0, fit: fit) }
        var clip = Path()
        clip.move(to: corners[0])
        corners.dropFirst().forEach { clip.addLine(to: $0) }
        clip.closeSubpath()
        ctx.clip(to: clip)
        if g.mask.kind == .linear {
            let a = toView(g.linearStart, fit: fit), b = toView(g.linearEnd, fit: fit)
            let n = CGPoint(x: -(b.y - a.y), y: b.x - a.x)
            let len = max(hypot(n.x, n.y), 1)
            let reach = (canvas.viewSize.width + canvas.viewSize.height) / len
            for p in [a, b] {
                var path = Path()
                path.move(to: CGPoint(x: p.x - n.x * reach, y: p.y - n.y * reach))
                path.addLine(to: CGPoint(x: p.x + n.x * reach, y: p.y + n.y * reach))
                stroke(path, dash: p == a ? [6, 5] : [])
            }
            var axis = Path()
            axis.move(to: a); axis.addLine(to: b)
            stroke(axis)
        } else {
            for scale in [1.0, 1 - max(g.mask.feather, 0.02)] {
                var path = Path()
                for i in 0...72 {
                    let t = Double(i) / 72 * 2 * .pi
                    let u = cos(t) * g.radiusPixels * scale, v = sin(t) * g.mask.radiusY * Double(fit.height) * scale
                    let p = CGPoint(x: g.center.x + g.dir.x * u + g.perp.x * v, y: g.center.y + g.dir.y * u + g.perp.y * v)
                    let vp = toView(p, fit: fit)
                    if i == 0 { path.move(to: vp) } else { path.addLine(to: vp) }
                }
                path.closeSubpath()
                stroke(path, dash: scale == 1 ? [] : [6, 5])
            }
        }
    }

    // MARK: 把手

    private func handle(_ h: Handle, at p: CGPoint, fit: CGRect, g: MaskGeometry, filled: Bool = false) -> some View {
        let v = toView(p, fit: fit)
        return Circle()
            .fill(filled ? Color.white : Color.black.opacity(0.35))
            .overlay(Circle().stroke(Color.white, lineWidth: 2))
            .frame(width: filled ? 14 : 16, height: filled ? 14 : 16)
            .shadow(color: .black.opacity(0.5), radius: 2)
            .frame(width: Self.hitSize, height: Self.hitSize)
            .contentShape(Circle())
            .position(v)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                .onChanged { drag in
                    onBegin()
                    var geo = g
                    let raw = fromView(drag.location, fit: fit)
                    // 把手不離開照片邊緣。
                    let q = CGPoint(x: min(max(raw.x, 0), fit.width), y: min(max(raw.y, 0), fit.height))
                    switch (h, mask.kind) {
                    case (.center, _): geo.moveCenter(to: q)
                    case (.a, .linear): geo.moveLinear(end: false, to: q)
                    case (.b, .linear): geo.moveLinear(end: true, to: q)
                    case (.a, _): geo.moveRadialEdge(to: q)
                    case (.b, _): geo.moveRadialFeather(to: q)
                    }
                    onChange(geo.mask)
                }
                .onEnded { _ in onEnd() })
            .accessibilityLabel(label(h))
            .accessibilityIdentifier("mask.handle.\(h)")
    }

    private func label(_ h: Handle) -> String {
        switch (h, mask.kind) {
        case (.center, _): "遮罩中心"
        case (.a, .linear): "遮罩起點"
        case (.b, .linear): "遮罩終點"
        case (.a, _): "遮罩大小"
        default: "遮罩羽化"
        }
    }
}
