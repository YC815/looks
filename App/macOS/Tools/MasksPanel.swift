import SwiftUI
import LooksEngine

/// 遮罩：主體、背景、天空、線性、放射。
struct MasksPanel: View {
    let session: EditSession

    private static let names: [MaskKind: String] = [
        .subject: "主體", .background: "背景", .sky: "天空", .linear: "線性", .radial: "放射",
    ]
    private static let symbols: [MaskKind: String] = [
        .subject: "person.crop.circle", .background: "photo", .sky: "cloud",
        .linear: "square.tophalf.filled", .radial: "circle.dashed",
    ]

    private var masks: MaskSet? { session.current?.analysis?.masks }

    private func available(_ kind: MaskKind) -> Bool {
        switch kind {
        case .subject, .background: masks?.subject != nil
        case .sky: masks?.sky != nil
        default: true
        }
    }

    private var index: Int? { session.activeLook.masks.firstIndex { $0.kind == session.maskKind } }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                ForEach([MaskKind.subject, .background, .sky, .linear, .radial], id: \.self) { kind in
                    if kind != .sky || available(.sky) { typeButton(kind) }
                }
            }
            if index != nil { HelpCaption(text: HelpText.mask[session.maskKind.rawValue]) }
            if let i = index { sliders(i) }
        }
        .accessibilityIdentifier("panel.masks")
        .onAppear {
            if !available(session.maskKind) { session.maskKind = .linear }
        }
    }

    private func typeButton(_ kind: MaskKind) -> some View {
        let has = session.activeLook.masks.contains { $0.kind == kind }
        // 還沒加的類型不畫成選中（否則看起來像已選、其實沒有遮罩也沒有滑桿）。
        let on = session.maskKind == kind && has
        return Button { select(kind) } label: {
            VStack(spacing: 3) {
                Image(systemName: Self.symbols[kind] ?? "circle").font(.system(size: 18))
                Text(Self.names[kind] ?? "").font(Tokens.Font.caption)
            }
            .foregroundStyle(!available(kind) ? Tokens.Palette.textTertiary.opacity(0.5)
                             : on ? Color.black : Tokens.Palette.textSecondary)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background { if on { RoundedRectangle(cornerRadius: 12).fill(Tokens.Palette.fill) } }
            .overlay(alignment: .topTrailing) {
                if has { Circle().fill(on ? Color.black : Tokens.Palette.textPrimary).frame(width: 5, height: 5).padding(7) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!available(kind))
        .contextMenu {
            Button("刪除", role: .destructive) { remove(kind) }.disabled(!has)
        }
        .accessibilityLabel(Self.names[kind] ?? "")
        .accessibilityValue(has ? "已加" : "")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("mask.\(kind.rawValue)")
    }

    private func select(_ kind: MaskKind) {
        session.maskKind = kind
        if !session.activeLook.masks.contains(where: { $0.kind == kind }) {
            session.editLook("mask.add") { look in
                var m = MaskAdjustment(kind: kind)
                switch kind {
                case .linear: m.angle = 90; m.feather = 0.5
                case .radial: m.radiusX = 0.35; m.radiusY = 0.35; m.feather = 0.5
                default: break
                }
                look.masks.append(m)
            }
            session.endEditing()
        }
        session.pulseArea(hold: .milliseconds(1000))
    }

    private func remove(_ kind: MaskKind) {
        session.editLook("mask.remove") { $0.masks.removeAll { $0.kind == kind } }
        session.endEditing()
    }

    @ViewBuilder private func sliders(_ i: Int) -> some View {
        let kind = session.maskKind
        VStack(spacing: 0) {
            slider(i, \.exposure, scale: 100, range: -200...200, "曝光", format: { String(format: "%+.2f", $0 / 100) })
            slider(i, \.contrast, scale: 100, range: -100...100, "對比")
            slider(i, \.saturation, scale: 100, range: -100...100, "飽和度")
            slider(i, \.temperature, scale: 100 / 0.6, range: -100...100, "色溫", gradient: Tokens.Palette.temperature)
            if kind == .linear || kind == .radial {
                slider(i, \.angle, scale: 1, range: -180...180, "角度", format: { "\(Int($0))°" })
                slider(i, \.feather, scale: 100, range: 0...100, "羽化")
            }
            if kind == .radial {
                sizeSlider(i)
            }
        }
    }

    private func slider(_ i: Int, _ field: WritableKeyPath<MaskAdjustment, Double>, scale: Double,
                        range: ClosedRange<Double>, _ name: String, gradient: [Color]? = nil,
                        format: @escaping (Double) -> String = { String(Int($0.rounded())) }) -> some View {
        let kind = session.maskKind
        return LooksSlider(
            value: Binding(
                get: { (session.activeLook.masks.first(where: { $0.kind == kind })?[keyPath: field] ?? 0) * scale },
                set: { v in
                    session.editLook("mask.\(kind).\(name)") { look in
                        guard let j = look.masks.firstIndex(where: { $0.kind == kind }) else { return }
                        look.masks[j][keyPath: field] = v / scale
                    }
                    session.pulseArea(hold: .milliseconds(1000))
                }),
            range: range, label: .name(name), title: "\(Self.names[kind] ?? "")\(name)",
            gradient: gradient, format: format, help: HelpText.param[name],
            onEditingChanged: session.editingChanged)
    }

    private func sizeSlider(_ i: Int) -> some View {
        let kind = session.maskKind
        return LooksSlider(
            value: Binding(
                get: { (session.activeLook.masks.first { $0.kind == kind }?.radiusX ?? 0.35) * 100 },
                set: { v in
                    session.editLook("mask.radial.size") { look in
                        guard let j = look.masks.firstIndex(where: { $0.kind == kind }) else { return }
                        look.masks[j].radiusX = v / 100; look.masks[j].radiusY = v / 100
                    }
                    session.pulseArea(hold: .milliseconds(1000))
                }),
            range: 5...100, label: .name("大小"), title: "放射大小", help: HelpText.param["大小"],
            onEditingChanged: session.editingChanged)
    }
}
