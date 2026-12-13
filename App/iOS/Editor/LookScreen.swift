import SwiftUI
import LooksEngine

/// 步驟二：照片（或縮圖牆）在上，Look、旋鈕、工具在下。
struct LookScreen: View {
    let session: EditSession

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 8) {
                stage
                LookControls(session: session, drawerMax: geo.size.height * 0.46)
            }
        }
        .padding(.bottom, 2)
    }

    @ViewBuilder private var stage: some View {
        if session.isBatch && session.showWall {
            PhoneWall(session: session)
        } else {
            VStack(spacing: 6) {
                PhotoStage(session: session)
                if session.isBatch && !session.representativeIDs.isEmpty { PhoneRepStrip(session: session) }
            }
        }
    }
}

/// 底部：抽屜（Look 列加旋鈕，或目前工具的面板）加工具列。
struct LookControls: View {
    let session: EditSession
    var drawerMax: CGFloat
    @State private var group: Int?
    @State private var picker = false

    var body: some View {
        @Bindable var s = session
        VStack(spacing: 8) {
            VStack(spacing: 6) {
                if session.isBatch { scopeRow }
                if let tool = session.tool {
                    FittedScroll(maxHeight: drawerMax) { panel(tool).padding(.bottom, 2) }
                } else {
                    lookRow
                    knobs
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(.horizontal, 8)
            LooksToolBar(selection: $s.tool, modified: session.phoneModifiedTools)
                .padding(.horizontal, 8)
        }
        .sheet(isPresented: $picker) {
            LookStrip(session: session, onPick: { picker = false })
                .padding(.top, 24).presentationDetents([.height(170)]).looksDarkSurface()
        }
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
            Button { picker = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "camera.filters").font(.system(size: 15))
                    Text(lookName).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    if session.lookModified { modifiedMark }
                    Spacer()
                    Image(systemName: "chevron.up").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Tokens.Palette.textTertiary)
                }
                .foregroundStyle(Tokens.Palette.textPrimary)
                .padding(.horizontal, 6).frame(height: Tokens.Size.touch).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Look").accessibilityValue(lookName)
            .accessibilityIdentifier("look.current")
        } else {
            LookStrip(session: session, onPick: {})
        }
    }

    private var lookName: String { session.library.item(session.state.lookSourceID)?.name ?? "無" }

    private var modifiedMark: some View {
        Image(systemName: "pencil.circle.fill").symbolRenderingMode(.palette)
            .foregroundStyle(.black, .white).font(.system(size: 16))
            .accessibilityLabel("已修改").accessibilityIdentifier("look.modified")
    }

    // MARK: 對象

    @ViewBuilder private var scopeRow: some View {
        VStack(spacing: 6) {
            groupRow
            HStack(spacing: 8) {
                Button { session.onlyThisPhoto.toggle(); Haptics.snap() } label: {
                    Label("只改這張", systemImage: "person.crop.square")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(session.onlyThisPhoto ? Color.black : Tokens.Palette.textSecondary)
                        .padding(.horizontal, 12).frame(height: 34)
                        .background(Capsule().fill(session.onlyThisPhoto ? Tokens.Palette.fill : Color.white.opacity(0.1)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("只改這張")
                .accessibilityAddTraits(session.onlyThisPhoto ? .isSelected : [])
                .accessibilityIdentifier("scope.onlyThis")
                if let id = session.currentID, session.isEdited(id) {
                    Button { session.clearDelta([id]) } label: {
                        Label("清除", systemImage: "xmark.circle").font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Tokens.Palette.textSecondary)
                            .padding(.horizontal, 10).frame(height: 34).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清掉差異").accessibilityIdentifier("scope.clear")
                }
                Spacer()
                if session.tool != nil { Text(lookName).font(.system(size: 13)).foregroundStyle(Tokens.Palette.textTertiary) }
            }
        }
    }

    @ViewBuilder private var groupRow: some View {
        let groups = session.state.groups
        if groups.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(groups.enumerated()), id: \.offset) { i, g in
                        Button { withAnimation(Tokens.Motion.fade) { group = group == i ? nil : i } } label: {
                            GroupChip(symbol: g.symbol, count: g.photoIDs.count,
                                      percent: Int((g.strengthScale * 100).rounded()), selected: group == i)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: 旋鈕

    @ViewBuilder private var knobs: some View {
        if let g = group, session.state.groups.indices.contains(g) {
            LooksSlider(value: session.groupStrengthBinding(g), range: 0...100, label: .icon("dial.low"), title: "組強度",
                        format: { "\(Int($0))%" }, resetTo: 100, onEditingChanged: { if !$0 { session.endEditing() } })
        } else {
            VStack(spacing: 0) {
                LooksSlider(value: session.knobBinding(.strength), range: 0...100, label: .icon("dial.low"), title: "強度",
                            format: { "\(Int($0))%" }, resetTo: 100, onEditingChanged: { if !$0 { session.endEditing() } })
                LooksSlider(value: session.knobBinding(.warmth), label: .icon("thermometer.medium"), title: "冷暖",
                            gradient: Tokens.Palette.temperature, onEditingChanged: { if !$0 { session.endEditing() } })
                LooksSlider(value: session.knobBinding(.brightness), label: .icon("circle.lefthalf.filled"), title: "明暗",
                            onEditingChanged: { if !$0 { session.endEditing() } })
            }
            .disabled(!session.knobsEnabled)
            .opacity(session.knobsEnabled ? 1 : 0.4)
        }
    }
}

/// 橫向 Look 列：縮圖是目前這張照片的即時預覽。再點一次已選的 Look 開詳情。
struct LookStrip: View {
    let session: EditSession
    var onPick: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(session.library.item(session.state.lookSourceID)?.name ?? "無")
                    .font(.system(size: 15, weight: .semibold)).accessibilityIdentifier("look.current")
                if session.lookModified {
                    Image(systemName: "pencil.circle.fill").symbolRenderingMode(.palette)
                        .foregroundStyle(.black, .white).font(.system(size: 15))
                        .accessibilityLabel("已修改").accessibilityIdentifier("look.modified")
                }
                Spacer()
            }
            .frame(height: 24).padding(.horizontal, 4)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        LookThumbnail(image: session.preview.lookThumbs[PreviewState.noLookKey], name: "無",
                                      selected: session.state.lookSourceID == nil && !session.lookModified, size: 60)
                            .onTapGesture { session.applyLook(nil); Haptics.commit(); onPick() }
                            .id(UUID.zero)
                        ForEach(session.library.all) { item in tile(item).id(item.id) }
                    }
                    .padding(.vertical, 2).padding(.horizontal, 2)
                }
                .onAppear { proxy.scrollTo(session.state.lookSourceID ?? UUID.zero, anchor: .center) }
            }
        }
    }

    private func tile(_ item: LookItem) -> some View {
        let selected = session.state.lookSourceID == item.id
        let image = selected ? (session.preview.thumbs[session.currentID ?? UUID()] ?? session.preview.lookThumbs[item.id])
            : (session.preview.lookThumbs[item.id] ?? session.library.thumbnail(item.id))
        return LookThumbnail(image: image, name: item.name, selected: selected,
                             modified: selected && session.lookModified, size: 60)
            .onTapGesture {
                if selected { model.sheet = .lookDetail(item.id) } else {
                    session.applyLook(item)
                    Haptics.commit()
                    onPick()
                }
            }
    }
}

extension UUID {
    static let zero = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
}
