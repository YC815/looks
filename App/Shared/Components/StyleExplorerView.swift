import SwiftUI
import LooksEngine

/// 「找風格」的九宮格。兩個平台共用：Mac 放在照片區，iPhone 全螢幕。
struct StyleExplorerView: View {
    let session: EditSession
    @Bindable var model: StyleExplorerModel

    var body: some View {
        VStack(spacing: Tokens.Space.m) {
            header
            grid
            footer
        }
        .padding(Tokens.Space.l)
        .background(Tokens.Palette.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("explorer")
    }

    // MARK: 上方：第幾輪、軸

    @ViewBuilder private var header: some View {
        HStack(spacing: Tokens.Space.s) {
            Button { session.explorer = nil } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).frame(width: 36, height: 36)
            }
            .buttonStyle(.plain).foregroundStyle(Tokens.Palette.textSecondary)
            .accessibilityLabel("取消").accessibilityIdentifier("explorer.cancel")
            .keyboardShortcut(.cancelAction)
            Text(model.stage == .directions ? "挑一個方向" : (model.directionName ?? "微調"))
                .font(Tokens.Font.title).foregroundStyle(Tokens.Palette.textPrimary)
            Spacer()
            if model.stage == .ring {
                axisChips
            }
        }
        HelpCaption(text: model.stage == .directions ? "點最喜歡的那張" : "點比中間更好看的那張")
    }

    private var axisChips: some View {
        HStack(spacing: 4) {
            ForEach(StyleExplorer.axisPairs.indices, id: \.self) { i in
                let (x, y) = StyleExplorer.axisPairs[i]
                let on = model.pair == i
                Button { withAnimation(Tokens.Motion.fade) { model.pair = i } } label: {
                    Text("\(x.name) × \(y.name)")
                        .font(Tokens.Font.label)
                        .foregroundStyle(on ? Color.black : Tokens.Palette.textSecondary)
                        .padding(.horizontal, 10).frame(height: 30)
                        .background { Capsule().fill(on ? Tokens.Palette.fill : Tokens.Palette.surface) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(x.tool)與\(y.tool)")
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("explorer.pair.\(i)")
            }
        }
    }

    // MARK: 九宮格

    private var grid: some View {
        let cells = model.cells
        let ring = model.stage == .ring
        return VStack(spacing: 6) {
            if ring { edgeLabel(model.axes.y.ends.plus) }
            HStack(spacing: 6) {
                if ring { edgeLabel(model.axes.x.ends.minus) }
                Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(0..<3, id: \.self) { r in
                        GridRow {
                            ForEach(0..<3, id: \.self) { c in cell(cells[r * 3 + c], ring: ring) }
                        }
                    }
                }
                if ring { edgeLabel(model.axes.x.ends.plus) }
            }
            if ring { edgeLabel(model.axes.y.ends.minus) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func edgeLabel(_ text: String) -> some View {
        Text(text).font(Tokens.Font.caption).foregroundStyle(Tokens.Palette.textTertiary)
            .accessibilityHidden(true)
    }

    private func cell(_ cell: StyleExplorerModel.Cell, ring: Bool) -> some View {
        let image = model.images[cell.vector]
        return Button { withAnimation(Tokens.Motion.spring) { model.pick(cell) } } label: {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.s))
                .overlay {
                    if cell.isCenter {
                        RoundedRectangle(cornerRadius: Tokens.Radius.s).strokeBorder(Tokens.Palette.fill, lineWidth: 2)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    // 第一輪的方向要有名字才知道挑了什麼；環形對照靠邊上的字與位置表達，不再寫字。
                    if !ring {
                        Text(cell.name).font(Tokens.Font.caption).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Capsule().fill(.black.opacity(0.5)))
                            .padding(6)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!(ring && cell.isCenter))
        .accessibilityLabel(cell.name)
        .accessibilityIdentifier("explorer.cell.\(cell.id)")
    }

    // MARK: 下方：動了哪些工具、上一步、套用

    private var footer: some View {
        HStack(spacing: Tokens.Space.m) {
            Button { model.back() } label: { Label("上一步", systemImage: "arrow.uturn.backward") }
                .disabled(!model.canGoBack)
                .accessibilityIdentifier("explorer.back")
            if model.stage == .ring {
                Button { model.restartDirections() } label: { Label("換方向", systemImage: "square.grid.3x3") }
                    .accessibilityIdentifier("explorer.directions")
                if model.axes.x == .split || model.axes.y == .split { palettePicker }
            }
            Spacer()
            if !model.touchedTools.isEmpty {
                Text(model.touchedTools.joined(separator: "・"))
                    .font(Tokens.Font.caption).foregroundStyle(Tokens.Palette.textSecondary)
                    .accessibilityLabel("動了：\(model.touchedTools.joined(separator: "、"))")
                    .accessibilityIdentifier("explorer.tools")
            }
            PrimaryButton(title: "套用", symbol: "checkmark") { session.commitExplorer() }
                .frame(maxWidth: 180)
                .disabled(model.look == model.base)
                .keyboardShortcut(.defaultAction)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Tokens.Palette.textSecondary)
    }

    private var palettePicker: some View {
        HStack(spacing: 6) {
            ForEach(SplitPalette.allCases, id: \.self) { p in
                let h = p.hues
                let on = model.vector.palette == p
                Button { model.setPalette(p) } label: {
                    HStack(spacing: 0) {
                        Color(hue: h.shadows / 360, saturation: 0.7, brightness: 0.7)
                        Color(hue: h.highlights / 360, saturation: 0.7, brightness: 0.95)
                    }
                    .frame(width: 26, height: 18)
                    .clipShape(Capsule())
                    .overlay { Capsule().strokeBorder(on ? Tokens.Palette.fill : .clear, lineWidth: 2) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.paletteNames[p] ?? "")
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("explorer.palette.\(p.rawValue)")
            }
        }
    }

    static let paletteNames: [SplitPalette: String] = [.tealOrange: "青橙", .filmGreen: "綠金", .bluePink: "藍粉"]
}
