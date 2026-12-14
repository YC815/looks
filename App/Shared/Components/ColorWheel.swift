import SwiftUI

/// 色環上的一個照片顏色抽樣點。hue 為度，amount 為 0...1（離中心的比例）。
struct WheelSample: Hashable {
    var hue: Double
    var amount: Double
}

/// 方向＝色相（0° 在右、逆時針；黃在上、藍在下），離中心距離＝量。
struct ColorWheel: View {
    @Binding var hue: Double      // 0..<360
    @Binding var amount: Double   // 0...1
    var title: String = "色環"
    var samples: [WheelSample] = []
    /// 膚色參考線的色相。
    var skinHue: Double? = 52
    /// 一次拖曳的開始與結束（復原把整次拖曳併成一步）。
    var onEditingChanged: (Bool) -> Void = { _ in }

    private static let ringColors: [Color] = (0...72).map { i in
        // SwiftUI 角向漸層為順時針，色相為逆時針。
        Oklch.color(l: 0.66, c: 0.12, hDegrees: 360 - Double(i) * 5)
    }

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            let r = d / 2
            ZStack {
                disc(radius: r)
                Canvas { ctx, size in drawOverlay(&ctx, size: size, radius: r) }
                    .allowsHitTesting(false)
                handle(radius: r)
            }
            .frame(width: d, height: d)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    onEditingChanged(true)
                    move(to: g.location, center: CGPoint(x: r, y: r), radius: r)
                }
                .onEnded { _ in onEditingChanged(false) })
            .onTapGesture(count: 2) { withAnimation(Tokens.Motion.spring) { amount = 0 } }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("wheel.\(title)")
        .overlay { accessibilityPair }
    }

    private func disc(radius r: CGFloat) -> some View {
        let gray = Oklch.color(l: 0.58, c: 0, hDegrees: 0)
        return ZStack {
            Circle().fill(AngularGradient(colors: Self.ringColors, center: .center))
            Circle().fill(RadialGradient(colors: [gray, gray.opacity(0.0)], center: .center, startRadius: 0, endRadius: r * 0.95))
            Circle().stroke(Tokens.Palette.hairline, lineWidth: 1)
        }
    }

    private func point(hue: Double, amount: Double, center: CGPoint, radius: CGFloat) -> CGPoint {
        let a = hue * .pi / 180
        return CGPoint(x: center.x + cos(a) * amount * radius, y: center.y - sin(a) * amount * radius)
    }

    private func drawOverlay(_ ctx: inout GraphicsContext, size: CGSize, radius r: CGFloat) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        for f in [0.5, 1.0] {
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r * f, y: c.y - r * f, width: 2 * r * f, height: 2 * r * f)),
                       with: .color(.white.opacity(f == 1 ? 0 : 0.10)), lineWidth: 1)
        }
        if let skin = skinHue {
            var line = Path()
            line.move(to: c)
            line.addLine(to: point(hue: skin, amount: 1, center: c, radius: r))
            ctx.stroke(line, with: .color(Tokens.Palette.orange.opacity(0.85)), style: .init(lineWidth: 1.5, dash: [5, 4]))
        }
        for s in samples {
            let p = point(hue: s.hue, amount: min(s.amount, 1), center: c, radius: r)
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 1.8, y: p.y - 1.8, width: 3.6, height: 3.6)), with: .color(.white.opacity(0.55)))
        }
    }

    private func handle(radius r: CGFloat) -> some View {
        let p = point(hue: hue, amount: amount, center: CGPoint(x: r, y: r), radius: r)
        let color = Oklch.color(l: 0.78, c: 0.04 + 0.12 * amount, hDegrees: hue)
        return Circle().fill(color)
            .overlay(Circle().stroke(.white, lineWidth: 2.5))
            .frame(width: 26, height: 26)
            .shadow(color: .black.opacity(0.4), radius: 3)
            .position(p)
            .allowsHitTesting(false)
    }

    private func move(to loc: CGPoint, center: CGPoint, radius: CGFloat) {
        let dx = loc.x - center.x, dy = center.y - loc.y
        let dist = hypot(dx, dy)
        amount = min(dist / radius, 1)
        if dist > 3 {
            var h = atan2(dy, dx) * 180 / .pi
            if h < 0 { h += 360 }
            hue = h
        }
    }

    /// 兩個可調元素：色相、量。不攔截觸控。
    private var accessibilityPair: some View {
        VStack {
            Color.clear
                .accessibilityElement()
                .accessibilityLabel("\(title)色相")
                .accessibilityValue("\(Int(hue)) 度")
                .accessibilityIdentifier("wheel.\(title).hue")
                .accessibilityAdjustableAction { dir in
                    let v = hue + (dir == .increment ? 10 : -10)
                    hue = (v.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
                }
            Color.clear
                .accessibilityElement()
                .accessibilityLabel("\(title)量")
                .accessibilityValue("\(Int(amount * 100))")
                .accessibilityIdentifier("wheel.\(title).amount")
                .accessibilityAdjustableAction { dir in
                    amount = min(max(amount + (dir == .increment ? 0.05 : -0.05), 0), 1)
                }
        }
        .allowsHitTesting(false)
    }
}
