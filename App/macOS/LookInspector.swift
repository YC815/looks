import SwiftUI
import LooksEngine

/// 步驟二右欄：Look 列、三個旋鈕、六個工具、目前工具的面板。
struct LookInspector: View {
    let session: EditSession
    @Environment(AppModel.self) private var model
    @State private var height: CGFloat = 900

    /// 工具開著、右欄不夠高時，Look 縮圖列收起，把空間讓給工具面板。
    private var compact: Bool { session.tool != nil && height < 920 }

    var body: some View {
        @Bindable var s = session
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                lookRow
                scopeBar
                knobs
            }
            .padding(.horizontal, 14).padding(.top, 14)
            LooksToolBar(selection: $s.tool, modified: session.modifiedTools)
                .padding(.horizontal, 10).padding(.vertical, 8)
            ScrollView {
                panel.padding(.horizontal, 14).padding(.bottom, 14)
            }
            .scrollIndicators(.hidden)
            .frame(maxHeight: session.tool == nil ? 0 : .infinity)
            if session.tool == nil { Spacer(minLength: 0) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
    }

    @ViewBuilder private var panel: some View {
        switch session.tool {
        case .basic: BasicPanel(session: session)
        case .curves: CurvesPanel(session: session)
        case .mixer: MixerPanel(session: session)
        case .wheels: WheelsPanel(session: session)
        case .masks: MasksPanel(session: session)
        case .texture: TexturePanel(session: session)
        case nil: EmptyView()
        }
    }

    // MARK: Look 列

    private var lookRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(session.library.item(session.state.lookSourceID)?.name ?? "無")
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityIdentifier("look.current")
                if session.lookModified { modifiedMenu }
                Spacer()
                if compact {
                    Button { session.tool = nil } label: {
                        Image(systemName: "square.grid.2x2").frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Tokens.Palette.textSecondary)
                    .help("換 Look")
                    .accessibilityLabel("Look 列").accessibilityIdentifier("look.expand")
                }
            }
            .frame(height: 28)
            if !compact { thumbRow }
        }
    }

    /// 格狀排列：七顆以上也全部看得到，不必橫向捲。Look 很多時才在格內捲動。
    private var thumbRow: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 62, maximum: 70), spacing: 8, alignment: .top)], spacing: 6) {
                LookThumbnail(image: session.preview.lookThumbs[PreviewState.noLookKey], name: "無",
                              selected: session.state.lookSourceID == nil && !session.lookModified, showsName: true, size: 58,
                              action: { session.applyLook(nil) })
                ForEach(session.library.all) { item in tile(item) }
            }
            .padding(.vertical, 2)
        }
        .frame(maxHeight: 200)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func tile(_ item: LookItem) -> some View {
        let selected = session.state.lookSourceID == item.id
        let image = selected ? (session.preview.thumbs[session.currentID ?? UUID()] ?? session.preview.lookThumbs[item.id])
            : (session.preview.lookThumbs[item.id] ?? session.library.thumbnail(item.id))
        return LookThumbnail(image: image, name: item.name, selected: selected,
                             modified: selected && session.lookModified, size: 58) {
            if selected { model.sheet = .lookDetail(item.id) } else { session.applyLook(item) }
        }
    }

    private var modifiedMenu: some View {
        Menu {
            if let item = session.library.item(session.state.lookSourceID), !item.isBuiltin {
                Button("更新這個 Look") { updateSource(item) }
            }
            Button("另存新的 Look…") { model.sheet = .saveLook }
            Button("還原") { revert() }
        } label: {
            Label("已修改", systemImage: "pencil").font(Tokens.Font.caption)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(Capsule().fill(Color.white.opacity(0.12)))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityIdentifier("look.modified")
    }

    private func updateSource(_ item: LookItem) {
        var look = session.state.look
        look.id = item.id
        look.name = item.name
        try? session.library.save(look)
        session.edit { $0.look = look }
        session.invalidateLookThumbs()
        model.library.refreshThumbnails(sample: model.sample)
    }

    private func revert() {
        session.applyLook(session.library.item(session.state.lookSourceID))
    }

    // MARK: 旋鈕與對象

    @ViewBuilder private var scopeBar: some View {
        if session.isBatch {
            HStack(spacing: 8) {
                Button { session.onlyThisPhoto.toggle() } label: {
                    Label("只改這張", systemImage: "person.crop.square")
                        .font(Tokens.Font.caption)
                        .foregroundStyle(session.onlyThisPhoto ? Color.black : Tokens.Palette.textSecondary)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(session.onlyThisPhoto ? Tokens.Palette.fill : Color.white.opacity(0.1)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("只改這張")
                .accessibilityAddTraits(session.onlyThisPhoto ? .isSelected : [])
                .accessibilityIdentifier("scope.onlyThis")
                if let ids = session.targetIDs, ids.count > 1 {
                    Text("\(ids.count) 張").font(Tokens.Font.caption).foregroundStyle(Tokens.Palette.textSecondary)
                }
                Spacer()
                if let id = session.currentID, session.isEdited(id) || (session.targetIDs?.contains { session.isEdited($0) } ?? false) {
                    Button { session.clearDelta(session.targetIDs ?? [id]) } label: {
                        Label("清掉差異", systemImage: "xmark.circle").font(Tokens.Font.caption)
                            .foregroundStyle(Tokens.Palette.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("scope.clear")
                }
            }
            .frame(height: 26)
        }
    }

    private var knobs: some View {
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
