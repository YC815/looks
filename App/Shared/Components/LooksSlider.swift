import SwiftUI
#if os(macOS)
import AppKit
#endif

/// 左側標籤：圖示或短名稱。
enum SliderLabel: Equatable {
    case none
    case icon(String)
    case name(String)
}

/// 雙向（中點 0）或單向滑桿。
/// 軌道上：從原點長出的填色、建議值刻度、安全範圍亮段。
/// 右側固定顯示目前數值（`showsValue`）。手機另有精細微調（手指往上或下離開軌道，靈敏度逐步降到 1/10，
/// 氣泡顯示倍率），拖動時拇指上方顯示氣泡；Mac 沒有氣泡。
struct LooksSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = -100...100
    /// 填色起點。預設：範圍跨過 0 時為 0，否則為下限。
    var origin: Double?
    var label: SliderLabel = .none
    /// 無障礙名稱與識別碼。
    var title: String
    var suggested: Double?
    var safeRange: ClosedRange<Double>?
    /// 有值時軌道畫成漸層（色相、色溫、色調），不畫填色。
    var gradient: [Color]?
    /// 顯示用格式。
    var format: (Double) -> String = { String(Int($0.rounded())) }
    var step: Double = 1
    /// 雙擊重設的目標；預設 0（範圍不含 0 時為下限）。
    var resetTo: Double?

    /// 手指離開軌道降低靈敏度。
    var fineTuning = Platform.isPhone
    /// 右側固定顯示數值（一次只有一根滑桿時用，不佔位置）。
    var showsValue = true
    /// 右側數值欄寬度。
    var valueWidth: CGFloat = 50
    /// 滑桿下方的小字說明；「顯示說明」關掉時只留給無障礙提示。
    var help: String?
    var onEditingChanged: (Bool) -> Void = { _ in }

    @AppStorage(HelpText.key) private var showHelp = true
    @State private var dragging = false
    @State private var raw: Double = 0
    @State private var lastX: CGFloat = 0
    @State private var factor: Double = 1
    @State private var snapped = false
    @FocusState private var focused: Bool

    private var originValue: Double {
        origin ?? (range.contains(0) && range.lowerBound < 0 ? 0 : range.lowerBound)
    }
    private var span: Double { range.upperBound - range.lowerBound }
    private func fraction(_ v: Double) -> CGFloat { CGFloat((v - range.lowerBound) / span) }
    private var snapDistance: Double { span * 0.025 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            control
            if showHelp, let help {
                Text(help).font(Tokens.Font.caption).foregroundStyle(Tokens.Palette.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.top, -6).padding(.bottom, 4)
                    .accessibilityHidden(true)
            }
        }
    }

    private var control: some View {
        HStack(spacing: Tokens.Space.m) {
            labelView
            track
            if showsValue {
                Text(format(value)).font(Tokens.Font.value).foregroundStyle(Tokens.Palette.textSecondary)
                    .frame(width: valueWidth, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
        .frame(height: Tokens.Size.touch)
        .contentShape(Rectangle())
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat]) { press in handleKey(press) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(format(value))
        .accessibilityIdentifier("slider.\(title)")
        .accessibilityHint(help ?? "")
        .accessibilityAdjustableAction { direction in
            let delta = direction == .increment ? step * 5 : -step * 5
            set(value + delta)
        }
        #if os(macOS)
        // 輔助工具要讀得到目前數值、也要能直接設值：對外呈現成標準滑桿。
        .accessibilityRepresentation {
            Slider(value: Binding(get: { value }, set: { set($0) }), in: range) { Text(title) }
                .accessibilityValue(format(value))
                .accessibilityIdentifier("slider.\(title)")
        .accessibilityHint(help ?? "")
        }
        #endif
    }

    @ViewBuilder private var labelView: some View {
        switch label {
        case .none:
            EmptyView()
        case .icon(let symbol):
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Tokens.Palette.textSecondary)
                .frame(width: Tokens.Size.touch, alignment: .leading)
        case .name(let text):
            Text(text)
                .font(Tokens.Font.label)
                .foregroundStyle(Tokens.Palette.textSecondary)
                .frame(width: Tokens.Size.touch, alignment: .leading)
        }
    }

    private var track: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let usable = max(width - Tokens.Size.thumb, 1)
            let thumbX = Tokens.Size.thumb / 2 + usable * fraction(value)
            ZStack(alignment: .leading) {
                trackBody(width: width, usable: usable)
                    .frame(height: gradient == nil ? 4 : 8)
                    .padding(.horizontal, Tokens.Size.thumb / 2)
                Circle()
                    .fill(.white)
                    .frame(width: Tokens.Size.thumb, height: Tokens.Size.thumb)
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                    .scaleEffect(dragging ? 1.12 : 1)
                    .position(x: thumbX, y: geo.size.height / 2)
                    .overlay(alignment: .topLeading) { bubble(x: thumbX) }
                    .overlay(focusRing(x: thumbX, height: geo.size.height))
            }
            .contentShape(Rectangle())
            .gesture(drag(usable: usable))
            .onTapGesture(count: 2) { set(resetValue) }
            .animation(Tokens.Motion.fade, value: dragging)
        }
        .frame(height: Tokens.Size.touch)
    }

    private var resetValue: Double { resetTo ?? (range.contains(0) ? 0 : range.lowerBound) }

    /// Mac 預設不畫焦點環（啟動時第一根滑桿自動拿到焦點，會像被選中）；開了「全鍵盤操作」才畫。
    private var showsFocusRing: Bool {
        #if os(macOS)
        NSApplication.shared.isFullKeyboardAccessEnabled
        #else
        true
        #endif
    }

    @ViewBuilder private func focusRing(x: CGFloat, height: CGFloat) -> some View {
        if focused && showsFocusRing {
            Circle().stroke(Tokens.Palette.textSecondary, lineWidth: 1.5)
                .frame(width: Tokens.Size.thumb + 8, height: Tokens.Size.thumb + 8)
                .position(x: x, y: height / 2)
        }
    }

    private func trackBody(width: CGFloat, usable: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(gradient.map { AnyShapeStyle(LinearGradient(colors: $0, startPoint: .leading, endPoint: .trailing)) }
                           ?? AnyShapeStyle(Tokens.Palette.track))
            if let safe = safeRange, gradient == nil {
                Capsule().fill(Color.white.opacity(0.14))
                    .frame(width: usable * (fraction(safe.upperBound) - fraction(safe.lowerBound)))
                    .offset(x: usable * fraction(safe.lowerBound))
            }
            if gradient == nil { fillBar(usable: usable) }
            if range.contains(0) && range.lowerBound < 0 {
                Rectangle().fill(Color.white.opacity(0.5))
                    .frame(width: 1.5, height: 10)
                    .offset(x: usable * fraction(originValue) - 0.75)
            }
            if let s = suggested {
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.white.opacity(0.95))
                    .frame(width: 2, height: 12)
                    .offset(x: usable * fraction(s) - 1)
            }
        }
    }

    private func fillBar(usable: CGFloat) -> some View {
        let a = fraction(originValue), b = fraction(value)
        return Capsule().fill(Tokens.Palette.fill)
            .frame(width: usable * abs(b - a))
            .offset(x: usable * min(a, b))
    }

    @ViewBuilder private func bubble(x: CGFloat) -> some View {
        // 右側已固定顯示數值時，泡泡只在精細微調時出現（只放倍率），免得跟右側數字重複又蓋住上方圖示。
        if dragging && (!showsValue || factor < 0.95) {
            HStack(spacing: 4) {
                if !showsValue { Text(format(value)).font(Tokens.Font.value) }
                if factor < 0.95 {
                    Text("×\(factor < 0.15 ? "0.1" : String(format: "%.1f", factor))")
                        .font(Tokens.Font.caption).foregroundStyle(Tokens.Palette.warning)
                }
            }
                .foregroundStyle(Tokens.Palette.textPrimary)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .glassEffect(.regular, in: Capsule())
                .fixedSize()
                .position(x: x, y: fineTuning ? -14 : -6)
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
        }
    }

    /// 垂直離開軌道 24 點內全速，之後每 100 點降 90%。
    static func sensitivity(dy: CGFloat) -> Double {
        let over = max(abs(dy) - 24, 0)
        return min(max(1 - Double(over) / 100, 0.1), 1)
    }

    private func drag(usable: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { g in
                if !dragging {
                    dragging = true
                    raw = value
                    lastX = g.startLocation.x
                    onEditingChanged(true)
                }
                factor = fineTuning ? Self.sensitivity(dy: g.location.y - g.startLocation.y) : 1
                raw += Double(g.location.x - lastX) / Double(usable) * span * factor
                lastX = g.location.x
                set(raw, snapToSuggested: true)
            }
            .onEnded { _ in
                dragging = false
                snapped = false
                factor = 1
                onEditingChanged(false)
            }
    }

    private func set(_ new: Double, snapToSuggested: Bool = false) {
        var v = min(max(new, range.lowerBound), range.upperBound)
        if snapToSuggested, factor > 0.5, let s = suggested, abs(v - s) < snapDistance {
            v = s
            if !snapped { snapped = true; Haptics.snap() }
        } else {
            snapped = false
        }
        // 精細微調時多留一位小數。
        let fine = snapToSuggested && factor < 0.5
        if fine { v = (v * 10 / step).rounded() * step / 10 } else if step >= 1 { v = (v / step).rounded() * step }
        value = v
    }

    /// Mac：⌥←→ 每次 1、⌥⇧←→ 每次 10。不加 ⌥ 的方向鍵留給換張，Esc 不動數值。
    /// iPad 外接鍵盤維持原樣（方向鍵直接微調）。
    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        #if os(macOS)
        guard press.modifiers.contains(.option) else { return .ignored }
        #endif
        let amount = press.modifiers.contains(.shift) ? 10.0 : 1.0
        switch press.key {
        case .leftArrow: set(value - amount * step)
        case .rightArrow: set(value + amount * step)
        default: return .ignored
        }
        return .handled
    }
}

enum Platform {
    #if os(iOS)
    static let isPhone = true
    #else
    static let isPhone = false
    #endif
}
