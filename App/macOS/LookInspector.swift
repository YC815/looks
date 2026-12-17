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
            HStack(spacing: 2) {
                LooksToolBar(selection: $s.tool, modified: session.modifiedTools)
                HelpToggle()
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            ScrollView {
                panel.padding(.horizontal, 14).padding(.bottom, 14)
            }
            .scrollIndicators(.hidden)
            .frame(maxHeight: session.tool == nil ? 0 : .infinity)
            if session.tool == nil {
                Spacer(minLength: 0)
                PrimaryButton(title: "下一步", symbol: "arrow.right") { session.step = .export }
                    .padding(16)
                    .accessibilityIdentifier("look.next")
            }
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
            HStack(spacing: 8) {
                Text(session.library.item(session.activeSourceID)?.name ?? "無")
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .accessibilityIdentifier("look.current")
                if session.lookModified {
                    Circle().fill(Tokens.Palette.warning).frame(width: 7, height: 7)
                        .accessibilityLabel("已修改").accessibilityIdentifier("look.modified")
                }
                Spacer(minLength: 4)
                exploreButton
                if canSaveLook { saveButton }
                if session.lookModified { moreMenu }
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

    /// 有東西可存：改過的 Look，或是從「無」自己調出來的。
    private var canSaveLook: Bool { session.lookModified || (session.activeSourceID == nil && !session.activeLook.isIdentity) }

    /// 「找風格」：挑出來的，不用知道工具怎麼用。
    private var exploreButton: some View {
        Button { if session.explorer == nil { session.openExplorer() } else { session.explorer = nil } } label: {
            Image(systemName: "square.grid.3x3.square").font(.system(size: 16))
                .foregroundStyle(session.explorer == nil ? Tokens.Palette.textSecondary : Tokens.Palette.textPrimary)
                .frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .help("找風格（⌘F）")
        .keyboardShortcut("f", modifiers: .command)
        .accessibilityLabel("找風格").accessibilityIdentifier("look.explore")
        .accessibilityAddTraits(session.explorer == nil ? [] : .isSelected)
    }

    private var saveButton: some View {
        Button { model.sheet = .saveLook } label: {
            Label("存成 Look", systemImage: "plus.square.on.square")
                .font(Tokens.Font.caption)
                .foregroundStyle(Color.black)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(Tokens.Palette.fill))
        }
        .buttonStyle(.plain)
        .help("把目前的調整存成自己的 Look")
        .accessibilityLabel("存成 Look").accessibilityIdentifier("look.save")
    }

    private var moreMenu: some View {
        Menu {
            if let item = session.library.item(session.activeSourceID), !item.isBuiltin {
                Button("更新這個 Look") { updateSource(item) }
            }
            Button("還原") { revert() }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 15))
                .foregroundStyle(Tokens.Palette.textSecondary).frame(width: 24, height: 24)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("更多").accessibilityIdentifier("look.more")
    }

    private static let tileSize: CGFloat = 68
    private static let rowPitch: CGFloat = 93

    /// 格狀排列。三列以內全部看得到；更多時露出半列提示還能捲。
    private var thumbRow: some View {
        let rows = Int((Double(session.library.all.count + 1) / 4).rounded(.up))
        let height = rows <= 3 ? CGFloat(rows) * Self.rowPitch - 6 : 3.45 * Self.rowPitch
        return ScrollView(.vertical, showsIndicators: false) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .top), count: 4), spacing: 6) {
                LookThumbnail(image: session.preview.lookThumbs[PreviewState.noLookKey], name: "無",
                              selected: session.activeSourceID == nil && !session.lookModified, showsName: true, size: Self.tileSize,
                              action: { session.applyLook(nil) })
                ForEach(session.library.all) { item in tile(item) }
            }
        }
        .frame(height: height)
    }

    private func tile(_ item: LookItem) -> some View {
        let selected = session.activeSourceID == item.id
        let image = selected ? (session.preview.thumbs[session.currentID ?? UUID()] ?? session.preview.lookThumbs[item.id])
            : (session.preview.lookThumbs[item.id] ?? session.library.thumbnail(item.id))
        return LookThumbnail(image: image, name: item.name, selected: selected,
                             modified: selected && session.lookModified, size: Self.tileSize) {
            if selected { model.sheet = .lookDetail(item.id) } else { session.applyLook(item) }
        }
    }

    private func updateSource(_ item: LookItem) {
        var look = session.activeLook
        look.id = item.id
        look.name = item.name
        try? session.library.save(look)
        session.adoptSaved(look)
        session.invalidateLookThumbs()
        model.library.refreshThumbnails(sample: model.sample)
    }

    private func revert() {
        session.applyLook(session.library.item(session.activeSourceID))
    }

    // MARK: 旋鈕與對象

    /// 「全部｜這張」：目前這次操作改誰。換張不會偷偷改變它。
    @ViewBuilder private var scopeBar: some View {
        if session.isBatch {
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    segment(.all, symbol: "square.grid.2x2", title: "全部")
                    segment(.this, symbol: "photo", title: session.multiSelected ? "已選 \(session.selection.count)" : "這張")
                }
                .padding(2)
                .background(Capsule().fill(Color.white.opacity(0.1)))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("改動範圍")
                Spacer()
                if session.hasEditedTarget {
                    Button { session.clearDelta(session.editTargets) } label: {
                        Label("清除", systemImage: "arrow.uturn.backward.circle").font(Tokens.Font.caption)
                            .foregroundStyle(Tokens.Palette.textSecondary)
                            .padding(.vertical, 5).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("清掉這張跟整批的差異")
                    .accessibilityLabel("清除差異").accessibilityIdentifier("scope.clear")
                }
            }
            .frame(height: 30)
        }
    }

    private func segment(_ mode: EditScopeMode, symbol: String, title: String) -> some View {
        let on = session.scope == mode
        return Button {
            if mode == .all, session.multiSelected { session.selection = Set([session.currentID].compactMap { $0 }) }
            session.scope = mode
        } label: {
            Label(title, systemImage: symbol)
                .font(Tokens.Font.caption)
                .foregroundStyle(on ? Color.black : Tokens.Palette.textSecondary)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background { if on { Capsule().fill(Tokens.Palette.fill) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode == .all ? "全部" : "這張")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(mode == .all ? "scope.all" : "scope.this")
    }

    private var knobs: some View {
        VStack(spacing: 0) {
            LooksSlider(value: session.knobBinding(.strength), range: 0...100, label: .icon("dial.low"), title: "強度",
                        format: { "\(Int($0))%" }, resetTo: 100, help: HelpText.knob["強度"], onEditingChanged: session.editingChanged)
            LooksSlider(value: session.knobBinding(.warmth), label: .icon("thermometer.medium"), title: "冷暖",
                        gradient: Tokens.Palette.temperature, help: HelpText.knob["冷暖"], onEditingChanged: session.editingChanged)
            LooksSlider(value: session.knobBinding(.brightness), label: .icon("circle.lefthalf.filled"), title: "明暗",
                        help: HelpText.knob["明暗"], onEditingChanged: session.editingChanged)
        }
        .disabled(!session.knobsEnabled)
        .opacity(session.knobsEnabled ? 1 : 0.4)
    }
}
