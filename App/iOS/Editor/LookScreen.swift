import SwiftUI
import LooksEngine

/// 步驟二：照片（或縮圖牆）在上，Look、旋鈕、工具在下。抽屜一律只佔約 150 點，照片至少約 55%。
struct LookScreen: View {
    let session: EditSession

    var body: some View {
        if let x = session.explorer {
            StyleExplorerView(session: session, model: x)
        } else {
            VStack(spacing: 6) {
                if session.isBatch && session.showWall { PhoneWall(session: session) } else { PhotoStage(session: session) }
                LookControls(session: session)
            }
            .padding(.bottom, 2)
        }
    }
}

/// 底部：抽屜（Look 列加旋鈕，或目前工具的面板）加工具列。
/// 批次多一列：代表照、清除差異、「全部｜這張」兩段切換。
struct LookControls: View {
    let session: EditSession
    @State private var group: Int?
    @State private var picker = false

    var body: some View {
        @Bindable var s = session
        VStack(spacing: 6) {
            VStack(spacing: 4) {
                if session.isBatch { scopeRow }
                if let tool = session.tool {
                    panel(tool)
                } else if picker {
                    LookStrip(session: session, onPick: { withAnimation(Tokens.Motion.fade) { picker = false } },
                              onClose: { withAnimation(Tokens.Motion.fade) { picker = false } })
                } else {
                    lookRow
                    knobs
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .glassEffect(session.isBatch && session.scope == .this ? .regular.tint(Tokens.Palette.warning.opacity(0.3)) : .regular,
                         in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(.horizontal, 8)
            LooksToolBar(selection: $s.tool, modified: session.phoneModifiedTools)
                .padding(.horizontal, 8)
        }
        .onChange(of: session.tool) { _, _ in picker = false }
    }

    @ViewBuilder private func panel(_ tool: EditTool) -> some View {
        switch tool {
        case .basic: BasicTool(session: session)
        case .curves: CurvesTool(session: session)
        case .mixer: MixerTool(session: session)
        case .wheels: WheelsTool(session: session)
        case .masks: MasksTool(session: session)
        case .texture: TextureTool(session: session)
        }
    }

    // MARK: Look 列

    @ViewBuilder private var lookRow: some View {
        if session.isBatch {
            HStack(spacing: 8) {
                Button { withAnimation(Tokens.Motion.fade) { picker = true } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "camera.filters").font(.system(size: 15))
                        Text(lookName).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        if session.lookModified { modifiedMark }
                    }
                    .foregroundStyle(Tokens.Palette.textPrimary)
                    .padding(.horizontal, 12).frame(height: 40).fixedSize()
                    .background(Capsule().fill(Color.white.opacity(0.1)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain).layoutPriority(1)
                .accessibilityLabel("Look").accessibilityValue(lookName)
                .accessibilityIdentifier("look.current")
                groupRow
                Spacer(minLength: 0)
                exploreButton
                SaveLookButton(session: session)
            }
        } else {
            HStack(spacing: 6) {
                exploreButton
                LookStrip(session: session, onPick: {})
            }
        }
    }

    /// 「找風格」：用挑的，不用懂工具。
    private var exploreButton: some View {
        Button { session.openExplorer(); Haptics.snap() } label: {
            Image(systemName: "square.grid.3x3.square").font(.system(size: 20))
                .foregroundStyle(Tokens.Palette.textPrimary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("找風格").accessibilityIdentifier("look.explore")
    }

    private var lookName: String { session.library.item(session.activeSourceID)?.name ?? "無" }

    private var modifiedMark: some View {
        Image(systemName: "pencil.circle.fill").symbolRenderingMode(.palette)
            .foregroundStyle(.black, .white).font(.system(size: 16))
            .accessibilityLabel("已修改").accessibilityIdentifier("look.modified")
    }

    // MARK: 對象

    /// 代表照（點了換主照片）、清除差異、「全部｜這張」。切換固定顯示，換張不會改變它。
    private var scopeRow: some View {
        HStack(spacing: 8) {
            PhoneRepStrip(session: session)
            if session.hasEditedTarget {
                scopeButton("arrow.uturn.backward.circle", "清掉差異", id: "scope.clear", on: false) {
                    session.clearDelta(session.editTargets)
                }
            }
            HStack(spacing: 0) {
                segment(.all, symbol: "square.grid.2x2", label: "全部", id: "scope.all")
                segment(.this, symbol: "photo", label: "這張", id: "scope.this")
            }
            .padding(2)
            .background(Capsule().fill(Color.white.opacity(0.1)))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("改動範圍")
        }
    }

    private func segment(_ mode: EditScopeMode, symbol: String, label: String, id: String) -> some View {
        let on = session.scope == mode
        return Button { session.scope = mode; Haptics.snap() } label: {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                .foregroundStyle(on ? Color.black : Tokens.Palette.textSecondary)
                .frame(width: 44, height: 40)
                .background { if on { Capsule().fill(Tokens.Palette.fill) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func scopeButton(_ symbol: String, _ label: String, id: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium))
                .foregroundStyle(on ? Color.black : Tokens.Palette.textSecondary)
                .frame(width: 44, height: 44)
                .background(Circle().fill(on ? Tokens.Palette.fill : Color.white.opacity(0.1)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    @ViewBuilder private var groupRow: some View {
        let groups = session.state.groups
        if groups.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(groups.enumerated()), id: \.offset) { i, g in
                        Button { withAnimation(Tokens.Motion.fade) { group = group == i ? nil : i } } label: {
                            GroupChip(symbol: g.symbol, count: g.photoIDs.count,
                                      percent: Int((g.strengthScale * 100).rounded()), selected: group == i)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("第 \(i + 1) 組 \(g.photoIDs.count) 張")
                        .accessibilityAddTraits(group == i ? .isSelected : [])
                        .accessibilityIdentifier("group.\(i)")
                    }
                }
            }
        }
    }

    // MARK: 旋鈕

    @ViewBuilder private var knobs: some View {
        if let g = group, session.state.groups.indices.contains(g) {
            LooksSlider(value: session.groupStrengthBinding(g), range: 0...100, title: "組強度",
                        format: { "\(Int($0))%" }, resetTo: 100, onEditingChanged: session.editingChanged)
        } else {
            ParamPanel(key: "knobs", params: [
                Param(id: "強度", icon: "dial.low", name: "強度", modified: session.knob(.strength) < 99.5) {
                    AnyView(LooksSlider(value: session.knobBinding(.strength), range: 0...100, title: "強度",
                                        format: { "\(Int($0))%" }, resetTo: 100, onEditingChanged: session.editingChanged))
                },
                Param(id: "冷暖", icon: "thermometer.medium", name: "冷暖", modified: abs(session.knob(.warmth)) > 0.5) {
                    AnyView(LooksSlider(value: session.knobBinding(.warmth), title: "冷暖",
                                        gradient: Tokens.Palette.temperature, onEditingChanged: session.editingChanged))
                },
                Param(id: "明暗", icon: "circle.lefthalf.filled", name: "明暗", modified: abs(session.knob(.brightness)) > 0.5) {
                    AnyView(LooksSlider(value: session.knobBinding(.brightness), title: "明暗", onEditingChanged: session.editingChanged))
                },
            ])
            .disabled(!session.knobsEnabled)
            .opacity(session.knobsEnabled ? 1 : 0.4)
        }
    }
}

/// 橫向 Look 列：縮圖是目前這張照片的即時預覽。再點一次已選的 Look 開詳情。
struct LookStrip: View {
    let session: EditSession
    var onPick: () -> Void
    /// 有值時，標題列右側出現收起鈕（批次的 Look 選擇層）。
    var onClose: (() -> Void)?
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(session.library.item(session.activeSourceID)?.name ?? "無")
                    .font(.system(size: 15, weight: .semibold)).accessibilityIdentifier("look.current")
                if session.lookModified {
                    Image(systemName: "pencil.circle.fill").symbolRenderingMode(.palette)
                        .foregroundStyle(.black, .white).font(.system(size: 15))
                        .accessibilityLabel("已修改").accessibilityIdentifier("look.modified")
                }
                Spacer()
                SaveLookButton(session: session)
                if let onClose {
                    Button(action: onClose) {
                        Image(systemName: "chevron.down").font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Tokens.Palette.textPrimary)
                            .frame(width: 44, height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("收起").accessibilityIdentifier("look.picker.close")
                }
            }
            .frame(height: 32).padding(.horizontal, 4)
            // 永遠從最左邊（「無」、內建）開始；自己的 Look 多時，選中的那格在右邊也不會把內建擠出畫面。
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    LookThumbnail(image: session.preview.lookThumbs[PreviewState.noLookKey], name: "無",
                                  selected: session.activeSourceID == nil && !session.lookModified, size: 60,
                                  action: { session.applyLook(nil); Haptics.commit(); onPick() })
                    ForEach(session.library.all) { item in tile(item) }
                }
                .padding(.vertical, 2).padding(.horizontal, 2)
            }
        }
    }

    private func tile(_ item: LookItem) -> some View {
        let selected = session.activeSourceID == item.id
        let image = selected ? (session.preview.thumbs[session.currentID ?? UUID()] ?? session.preview.lookThumbs[item.id])
            : (session.preview.lookThumbs[item.id] ?? session.library.thumbnail(item.id))
        return LookThumbnail(image: image, name: item.name, selected: selected,
                             modified: selected && session.lookModified, size: 60) {
            if selected { model.sheet = .lookDetail(item.id) } else {
                session.applyLook(item)
                Haptics.commit()
                onPick()
            }
        }
    }
}
