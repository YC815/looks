import SwiftUI

/// 手機版滑桿：軌道與共用的 `LooksSlider` 同款，另加兩件事。
/// 1. 精細微調：手指往上（或下）離開軌道，靈敏度逐步降到 1/10。
/// 2. 右側固定顯示目前數值（一次只有一根滑桿，不佔空間）。
struct PhoneSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = -100...100
    var title: String
    var suggested: Double?
    var safeRange: ClosedRange<Double>?
    var gradient: [Color]?
    var format: (Double) -> String = { String(Int($0.rounded())) }
    var resetTo: Double?
    var showsValue = true
    var onEditingChanged: (Bool) -> Void = { _ in }

    @State private var dragging = false
    @State private var raw: Double = 0
    @State private var lastX: CGFloat = 0
    @State private var factor: Double = 1
    @State private var snapped = false

    private var span: Double { range.upperBound - range.lowerBound }
    private var origin: Double { range.contains(0) && range.lowerBound < 0 ? 0 : range.lowerBound }
    private var resetValue: Double { resetTo ?? (range.contains(0) ? 0 : range.lowerBound) }
    private func fraction(_ v: Double) -> CGFloat { CGFloat((v - range.lowerBound) / span) }

    var body: some View {
        HStack(spacing: 8) {
            track
            if showsValue {
                Text(format(value)).font(Tokens.Font.value).foregroundStyle(Tokens.Palette.textSecondary)
                    .frame(width: 50, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
        .frame(height: Tokens.Size.touch)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(format(value))
        .accessibilityIdentifier("slider.\(title)")
        .accessibilityAdjustableAction { dir in
            set(value + (dir == .increment ? 5 : -5))
        }
    }

    private var track: some View {
        GeometryReader { geo in
            let usable = max(geo.size.width - Tokens.Size.thumb, 1)
            let x = Tokens.Size.thumb / 2 + usable * fraction(value)
            ZStack(alignment: .leading) {
                trackBody(usable: usable)
                    .frame(height: gradient == nil ? 4 : 8)
                    .padding(.horizontal, Tokens.Size.thumb / 2)
                Circle().fill(.white)
                    .frame(width: Tokens.Size.thumb, height: Tokens.Size.thumb)
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                    .scaleEffect(dragging ? 1.12 : 1)
                    .position(x: x, y: geo.size.height / 2)
                    .overlay(alignment: .topLeading) { bubble(x: x) }
            }
            .contentShape(Rectangle())
            .gesture(drag(usable: usable))
            .onTapGesture(count: 2) { set(resetValue) }
        }
        .frame(height: Tokens.Size.touch)
    }

    private func trackBody(usable: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(gradient.map { AnyShapeStyle(LinearGradient(colors: $0, startPoint: .leading, endPoint: .trailing)) }
                           ?? AnyShapeStyle(Tokens.Palette.track))
            if let safe = safeRange, gradient == nil {
                Capsule().fill(Color.white.opacity(0.14))
                    .frame(width: usable * (fraction(safe.upperBound) - fraction(safe.lowerBound)))
                    .offset(x: usable * fraction(safe.lowerBound))
            }
            if gradient == nil {
                let a = fraction(origin), b = fraction(value)
                Capsule().fill(Tokens.Palette.fill).frame(width: usable * abs(b - a)).offset(x: usable * min(a, b))
            }
            if range.contains(0) && range.lowerBound < 0 {
                Rectangle().fill(Color.white.opacity(0.5)).frame(width: 1.5, height: 10)
                    .offset(x: usable * fraction(origin) - 0.75)
            }
            if let s = suggested {
                RoundedRectangle(cornerRadius: 1).fill(Color.white.opacity(0.95))
                    .frame(width: 2, height: 12).offset(x: usable * fraction(s) - 1)
            }
        }
    }

    @ViewBuilder private func bubble(x: CGFloat) -> some View {
        if dragging {
            HStack(spacing: 4) {
                Text(format(value)).font(Tokens.Font.value)
                if factor < 0.95 { Text("×\(factor < 0.15 ? "0.1" : String(format: "%.1f", factor))").font(Tokens.Font.caption).foregroundStyle(Tokens.Palette.warning) }
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .glassEffect(.regular, in: Capsule())
            .fixedSize().position(x: x, y: -14)
        }
    }

    /// 垂直離開軌道 24 點內全速，之後每 100 點降 90%。
    static func sensitivity(dy: CGFloat) -> Double {
        let over = max(abs(dy) - 24, 0)
        return min(max(1 - Double(over) / 100, 0.1), 1)
    }

    private func drag(usable: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .local)
            .onChanged { g in
                if !dragging {
                    dragging = true
                    raw = value
                    lastX = g.startLocation.x
                    onEditingChanged(true)
                }
                factor = Self.sensitivity(dy: g.location.y - g.startLocation.y)
                raw += Double(g.location.x - lastX) / Double(usable) * span * factor
                raw = min(max(raw, range.lowerBound), range.upperBound)
                lastX = g.location.x
                set(raw, snapToSuggested: true)
            }
            .onEnded { _ in
                dragging = false; snapped = false; factor = 1
                onEditingChanged(false)
            }
    }

    private func set(_ new: Double, snapToSuggested: Bool = false) {
        var v = min(max(new, range.lowerBound), range.upperBound)
        if snapToSuggested, factor > 0.5, let s = suggested, abs(v - s) < span * 0.025 {
            v = s
            if !snapped { snapped = true; Haptics.snap() }
        } else {
            snapped = false
        }
        value = factor < 0.5 && snapToSuggested ? (v * 10).rounded() / 10 : v.rounded()
    }
}
