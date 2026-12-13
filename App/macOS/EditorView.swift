import SwiftUI
import LooksEngine

struct EditorView: View {
    let session: EditSession
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool

    private var showsFilmstrip: Bool { session.isBatch && !session.showWall && session.step != .export }

    var body: some View {
        HStack(spacing: 0) {
            if showsFilmstrip {
                Filmstrip(session: session)
                    .frame(width: 184)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            center
            InspectorHost(session: session)
                .frame(width: 344)
        }
        .animation(Tokens.Motion.spring, value: showsFilmstrip)
        .background(Tokens.Palette.background.ignoresSafeArea())
        .navigationTitle(session.current?.name ?? "Looks")
        .navigationSubtitle(session.isBatch ? "\(session.photos.count) 張" : "")
        .toolbar { EditorToolbar(session: session) }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .up, .repeat]) { handle($0) }
        .onAppear { focused = true }
        .task { session.scheduleRender() }
    }

    @ViewBuilder private var center: some View {
        Group {
            switch session.step {
            case .export: ExportOverview(session: session)
            default:
                if session.showWall { ThumbnailWall(session: session) } else { SinglePhotoStage(session: session) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        let chars = press.characters
        if chars == "\\" || chars == "|" {
            switch press.phase {
            case .down: session.holdMode = (session.step == .look && chars == "\\") ? .noLook : .original
            case .up: session.holdMode = .none
            default: break
            }
            return .handled
        }
        guard press.phase != .up, press.modifiers.subtracting(.numericPad).isEmpty else { return .ignored }
        switch press.key {
        case .leftArrow: session.move(by: -1); return .handled
        case .rightArrow: session.move(by: 1); return .handled
        default: break
        }
        if press.phase == .repeat { return .ignored }
        if let n = Int(chars), (1...6).contains(n), session.step == .look {
            let tool = EditTool.allCases[n - 1]
            session.tool = session.tool == tool ? nil : tool
            return .handled
        }
        if chars.lowercased() == "g", session.isBatch, session.step != .export {
            session.showWall.toggle()
            return .handled
        }
        return .ignored
    }
}

/// 步驟指示、復原重做、單張／縮圖牆、存檔。
struct EditorToolbar: ToolbarContent {
    let session: EditSession
    @Environment(AppModel.self) private var model

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button { model.closeSession() } label: { Image(systemName: "chevron.left") }
                .help("回首頁")
                .accessibilityLabel("首頁")
                .accessibilityIdentifier("toolbar.home")
        }
        ToolbarItem(placement: .principal) { StepIndicator(session: session) }
        ToolbarItemGroup(placement: .primaryAction) {
            Button { session.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!session.history.canUndo)
                .help("復原")
                .accessibilityLabel("復原").accessibilityIdentifier("toolbar.undo")
            Button { session.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!session.history.canRedo)
                .help("重做")
                .accessibilityLabel("重做").accessibilityIdentifier("toolbar.redo")
        }
        if session.isBatch && session.step != .export {
            ToolbarItem(placement: .primaryAction) {
                Button { session.showWall.toggle() } label: {
                    Image(systemName: session.showWall ? "square" : "square.grid.3x3")
                }
                .help(session.showWall ? "單張 (G)" : "縮圖牆 (G)")
                .accessibilityLabel(session.showWall ? "單張" : "縮圖牆")
                .accessibilityIdentifier("toolbar.wall")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button { model.startExport() } label: { Text("存檔") }
                .buttonStyle(.borderedProminent)
                .tint(.white)
                .foregroundStyle(.black)
                .accessibilityIdentifier("toolbar.export")
        }
    }
}

struct StepIndicator: View {
    let session: EditSession

    var body: some View {
        HStack(spacing: 4) {
            ForEach(EditStep.allCases) { step in
                Button { session.step = step } label: {
                    HStack(spacing: 6) {
                        Text("\(step.index + 1)").font(.system(size: 11, weight: .bold).monospacedDigit())
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(session.step == step ? Color.black.opacity(0.15) : Color.white.opacity(0.12)))
                        Text(step.title).font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(session.step == step ? Color.black : Tokens.Palette.textSecondary)
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background { if session.step == step { Capsule().fill(Tokens.Palette.fill) } }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(step.title)
                .accessibilityAddTraits(session.step == step ? .isSelected : [])
                .accessibilityIdentifier("step.\(step.rawValue)")
                if step != .export {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Tokens.Palette.textTertiary)
                }
            }
        }
        .animation(Tokens.Motion.fade, value: session.step)
    }
}

/// 右欄：依步驟換內容，套一層玻璃。
struct InspectorHost: View {
    let session: EditSession

    var body: some View {
        Group {
            switch session.step {
            case .correction: CorrectionInspector(session: session)
            case .look: LookInspector(session: session)
            case .export: ExportInspector(session: session)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24))
        .padding(.trailing, 10).padding(.vertical, 10).padding(.leading, 4)
    }
}
