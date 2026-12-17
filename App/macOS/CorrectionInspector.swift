import SwiftUI
import LooksEngine

/// 步驟一右欄：這張實際有動到的校正項目，每項一個開關，點開有滑桿。
struct CorrectionInspector: View {
    let session: EditSession
    @State private var expanded: CorrectionItem?

    private var id: UUID? { session.currentID }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 10) {
                    header
                    if let id, session.current?.status == .ready {
                        let items = visibleItems(id)
                        if items.isEmpty {
                            Image(systemName: "checkmark.circle")
                                .font(.system(size: 44, weight: .light))
                                .foregroundStyle(Tokens.Palette.textTertiary)
                                .frame(maxWidth: .infinity).padding(.top, 60)
                                .accessibilityLabel("不用校正")
                                .accessibilityIdentifier("correction.none")
                        }
                        ForEach(items) { item in row(item, id: id) }
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                    }
                }
                .padding(16)
            }
            .scrollIndicators(.hidden)
            PrimaryButton(title: "下一步", symbol: "arrow.right") { session.step = .look }
                .padding(16)
                .accessibilityIdentifier("correction.next")
        }
    }

    /// 這張有動到的項目；使用者關掉的仍然列出，才能再打開。
    private func visibleItems(_ id: UUID) -> [CorrectionItem] {
        let auto = session.entry(id)?.auto.touchedItems ?? []
        let now = session.correction(id).touchedItems
        return CorrectionItem.allCases.filter { auto.contains($0) || now.contains($0) }
    }

    private var header: some View {
        HStack {
            if session.isBatch {
                let review = session.photos.filter(\.needsReview)
                let seen = review.filter { session.reviewed.contains($0.id) || $0.id == id }.count
                if !review.isEmpty {
                    Label("\(seen)/\(review.count)", systemImage: "eye")
                        .font(Tokens.Font.value).foregroundStyle(Tokens.Palette.textSecondary)
                        .accessibilityLabel("已看").accessibilityValue("\(seen)/\(review.count)")
                        .accessibilityIdentifier("correction.reviewed")
                }
            }
            Spacer()
            if let id, session.correction(id) != session.entry(id)?.auto {
                Button { session.resetCorrection(id) } label: {
                    Image(systemName: "arrow.counterclockwise").frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Tokens.Palette.textSecondary)
                .help("還原自動校正")
                .accessibilityLabel("還原").accessibilityIdentifier("correction.reset")
            }
        }
        .frame(minHeight: 32)
    }

    private func row(_ item: CorrectionItem, id: UUID) -> some View {
        let on = session.isEnabled(item, id)
        let open = expanded == item
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: item.symbol).font(.system(size: 16))
                    .frame(width: 24).foregroundStyle(on ? Tokens.Palette.textPrimary : Tokens.Palette.textTertiary)
                Text(item.title).font(.system(size: 15, weight: .medium))
                    .foregroundStyle(on ? Tokens.Palette.textPrimary : Tokens.Palette.textTertiary)
                Spacer()
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Tokens.Palette.textTertiary).rotationEffect(.degrees(open ? 180 : 0))
                Toggle("", isOn: Binding(get: { on }, set: { session.setEnabled(item, $0, id: id) }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    .accessibilityLabel(item.title).accessibilityIdentifier("toggle.\(item.rawValue)")
            }
            .padding(.horizontal, 14).frame(height: 52)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(Tokens.Motion.spring) { expanded = open ? nil : item } }
            if open {
                sliders(item, id: id).padding(.horizontal, 10).padding(.bottom, 8)
                    .disabled(!on).opacity(on ? 1 : 0.4)
            }
        }
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.06)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("correction.\(item.rawValue)")
    }

    @ViewBuilder private func sliders(_ item: CorrectionItem, id: UUID) -> some View {
        let auto = session.entry(id)?.auto ?? .neutral
        switch item {
        case .whiteBalance:
            LooksSlider(value: session.bindCorrection(\.whiteBalance.value.temperature, scale: 200, id: id, key: "temp"),
                        label: .icon("thermometer.medium"), title: "色溫", suggested: auto.whiteBalance.value.temperature * 200,
                        gradient: Tokens.Palette.temperature, help: HelpText.correction["色溫"], onEditingChanged: session.editingChanged)
            LooksSlider(value: session.bindCorrection(\.whiteBalance.value.tint, scale: 250, id: id, key: "tint"),
                        label: .icon("drop.halffull"), title: "色調", suggested: auto.whiteBalance.value.tint * 250,
                        gradient: Tokens.Palette.tint, help: HelpText.correction["色調"], onEditingChanged: session.editingChanged)
        case .exposure:
            LooksSlider(value: session.bindCorrection(\.exposure.value, scale: 100, id: id, key: "ev"),
                        range: -300...300, label: .name("曝光"), title: "曝光", suggested: auto.exposure.value * 100,
                        format: { String(format: "%+.2f", $0 / 100) }, help: HelpText.correction["曝光"], onEditingChanged: session.editingChanged)
            LooksSlider(value: session.bindCorrection(\.blackPoint.value, scale: 1000, id: id, key: "black"),
                        range: -20...100, label: .name("黑點"), title: "黑點", suggested: auto.blackPoint.value * 1000,
                        help: HelpText.correction["黑點"], onEditingChanged: session.editingChanged)
            LooksSlider(value: session.bindCorrection(\.whitePoint.value, scale: 500, id: id, key: "white"),
                        range: -20...100, label: .name("白點"), title: "白點", suggested: auto.whitePoint.value * 500,
                        help: HelpText.correction["白點"], onEditingChanged: session.editingChanged)
            LooksSlider(value: session.bindCorrection(\.tone.value.highlights, scale: 100, id: id, key: "highlights"),
                        label: .name("亮部"), title: "亮部", suggested: auto.tone.value.highlights * 100,
                        help: HelpText.param["亮部"], onEditingChanged: session.editingChanged)
            LooksSlider(value: session.bindCorrection(\.tone.value.shadows, scale: 100, id: id, key: "shadows"),
                        label: .name("陰影"), title: "陰影", suggested: auto.tone.value.shadows * 100,
                        help: HelpText.param["陰影"], onEditingChanged: session.editingChanged)
        case .rescue:
            LooksSlider(value: session.bindCorrection(\.foregroundRescue.value, scale: 100, id: id, key: "rescue"),
                        range: 0...100, label: .name("強度"), title: "救前景強度", suggested: auto.foregroundRescue.value * 100,
                        help: HelpText.correction["強度"], onEditingChanged: session.editingChanged)
        }
    }
}
