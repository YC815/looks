import SwiftUI
import LooksEngine

/// 步驟一（單張，或批次裡點進來的那一張）：照片加上這張有動到的校正項目。
struct CorrectionScreen: View {
    let session: EditSession
    @Environment(PhoneFlow.self) private var flow
    @State private var expanded: CorrectionItem?

    private var id: UUID? { session.currentID }
    private var inBatchDetail: Bool { session.isBatch }

    var body: some View {
        VStack(spacing: 8) {
            PhotoStage(session: session)
            panel
        }
        .padding(.bottom, 6)
    }

    // MARK: 面板

    private var panel: some View {
        VStack(spacing: 8) {
            if let id, session.current?.status == .ready {
                rows(id)
            }
            HStack(spacing: 10) {
                if let id, session.correction(id) != session.entry(id)?.auto { resetButton(id) }
                PrimaryButton(title: inBatchDetail ? "好了" : "下一步", symbol: inBatchDetail ? "checkmark" : "arrow.right", action: advance)
                    .accessibilityIdentifier("correction.next")
            }
            .padding(.horizontal, 12)
        }
    }

    private func advance() {
        if inBatchDetail, let id {
            flow.seen.insert(id)
            withAnimation(Tokens.Motion.spring) { session.showWall = true }
        } else {
            session.step = .look
        }
    }

    private func resetButton(_ id: UUID) -> some View {
        Button { session.resetCorrection(id) } label: {
            Image(systemName: "arrow.counterclockwise").font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Tokens.Palette.textPrimary)
                .frame(width: 52, height: 52).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Circle())
        .accessibilityLabel("還原").accessibilityIdentifier("correction.reset")
    }

    @ViewBuilder private func rows(_ id: UUID) -> some View {
        let items = visibleItems(id)
        if items.isEmpty {
            Image(systemName: "checkmark.circle").font(.system(size: 30, weight: .light))
                .foregroundStyle(Tokens.Palette.textTertiary).frame(height: 52)
                .accessibilityLabel("不用校正").accessibilityIdentifier("correction.none")
        } else {
            FittedScroll(maxHeight: 300) {
                VStack(spacing: 6) { ForEach(items) { row($0, id: id) } }.padding(.horizontal, 12)
            }
        }
    }

    /// 這張有動到的項目；使用者關掉的仍然列出，才能再打開。
    private func visibleItems(_ id: UUID) -> [CorrectionItem] {
        let auto = session.entry(id)?.auto.touchedItems ?? []
        let now = session.correction(id).touchedItems
        return CorrectionItem.allCases.filter { auto.contains($0) || now.contains($0) }
    }

    private func row(_ item: CorrectionItem, id: UUID) -> some View {
        let on = session.isEnabled(item, id)
        let open = expanded == item
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { withAnimation(Tokens.Motion.spring) { expanded = open ? nil : item } } label: {
                    HStack(spacing: 12) {
                        Image(systemName: item.symbol).font(.system(size: 17)).frame(width: 26)
                        Text(item.title).font(.system(size: 16, weight: .medium))
                        Spacer()
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Tokens.Palette.textTertiary).rotationEffect(.degrees(open ? 180 : 0))
                    }
                    .foregroundStyle(on ? Tokens.Palette.textPrimary : Tokens.Palette.textTertiary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(item.title)選項").accessibilityIdentifier("expand.\(item.rawValue)")
                Toggle("", isOn: Binding(get: { on }, set: { session.setEnabled(item, $0, id: id); Haptics.snap() }))
                    .labelsHidden()
                    .accessibilityLabel(item.title).accessibilityIdentifier("toggle.\(item.rawValue)")
            }
            .padding(.horizontal, 14).frame(height: 52)
            if open {
                sliders(item, id: id).padding(.horizontal, 8).padding(.bottom, 6)
                    .disabled(!on).opacity(on ? 1 : 0.4)
            }
        }
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.07)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("correction.\(item.rawValue)")
    }

    @ViewBuilder private func sliders(_ item: CorrectionItem, id: UUID) -> some View {
        let auto = session.entry(id)?.auto ?? .neutral
        switch item {
        case .whiteBalance:
            LooksSlider(value: session.bindCorrection(\.whiteBalance.value.temperature, scale: 200, id: id, key: "temp"),
                        label: .icon("thermometer.medium"), title: "色溫", suggested: auto.whiteBalance.value.temperature * 200,
                        gradient: Tokens.Palette.temperature, onEditingChanged: session.editingChanged)
            LooksSlider(value: session.bindCorrection(\.whiteBalance.value.tint, scale: 250, id: id, key: "tint"),
                        label: .icon("drop.halffull"), title: "色調", suggested: auto.whiteBalance.value.tint * 250,
                        gradient: Tokens.Palette.tint, onEditingChanged: session.editingChanged)
        case .exposure:
            LooksSlider(value: session.bindCorrection(\.exposure.value, scale: 100, id: id, key: "ev"),
                        range: -300...300, label: .name("曝光"), title: "曝光", suggested: auto.exposure.value * 100,
                        format: { String(format: "%+.2f", $0 / 100) }, onEditingChanged: session.editingChanged)
            LooksSlider(value: session.bindCorrection(\.blackPoint.value, scale: 1000, id: id, key: "black"),
                        range: -20...100, label: .name("黑點"), title: "黑點", suggested: auto.blackPoint.value * 1000,
                        format: { String(format: "%+d", Int($0.rounded())) },
                        onEditingChanged: session.editingChanged)
            LooksSlider(value: session.bindCorrection(\.whitePoint.value, scale: 500, id: id, key: "white"),
                        range: -20...100, label: .name("白點"), title: "白點", suggested: auto.whitePoint.value * 500,
                        format: { String(format: "%+d", Int($0.rounded())) },
                        onEditingChanged: session.editingChanged)
            LooksSlider(value: session.bindCorrection(\.tone.value.highlights, scale: 100, id: id, key: "highlights"),
                        label: .name("亮部"), title: "亮部", suggested: auto.tone.value.highlights * 100,
                        onEditingChanged: session.editingChanged)
            LooksSlider(value: session.bindCorrection(\.tone.value.shadows, scale: 100, id: id, key: "shadows"),
                        label: .name("陰影"), title: "陰影", suggested: auto.tone.value.shadows * 100,
                        onEditingChanged: session.editingChanged)
        case .rescue:
            LooksSlider(value: session.bindCorrection(\.foregroundRescue.value, scale: 100, id: id, key: "rescue"),
                        range: 0...100, label: .name("強度"), title: "救前景強度", suggested: auto.foregroundRescue.value * 100,
                        onEditingChanged: session.editingChanged)
        }
    }
}
