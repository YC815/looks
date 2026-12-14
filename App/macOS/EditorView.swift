import SwiftUI
import LooksEngine

struct EditorView: View {
    let session: EditSession
    @Environment(AppModel.self) private var model

    private var showsFilmstrip: Bool { session.isBatch && !session.showWall && session.step != .export }

    var body: some View {
        HStack(spacing: 0) {
            if showsFilmstrip {
                Filmstrip(session: session)
                    .frame(width: 184)
            }
            center
            InspectorHost(session: session)
                .frame(width: 344)
        }
        .background(Tokens.Palette.background.ignoresSafeArea())
        .navigationTitle(session.current?.name ?? "Looks")
        .navigationSubtitle(session.isBatch ? "\(session.photos.count) 張" : "")
        .toolbar { EditorToolbar(session: session) }
        .modifier(KeyMonitor { handleKey($0) })
        .dropDestination(for: URL.self) { urls, _ in
            model.addToSession(urls: urls)
            return true
        }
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

    private enum Phase { case down, up, repeating }

    /// 全域鍵盤：不依賴 SwiftUI 焦點（點過面板後焦點會跑掉，鍵就失效）。
    /// 輸入框、對話框開著時不攔。←→ 永遠是換張；滑桿的鍵盤微調要加 ⌥（見 `LooksSlider`）。
    /// 用事件自己的視窗判斷，不查 `keyWindow`（滑鼠剛放開、視窗狀態切換的空檔 `keyWindow` 可能是 nil，鍵會被丟掉）。
    private func handleKey(_ event: NSEvent) -> Bool {
        guard let window = event.window ?? NSApp.keyWindow, window.sheetParent == nil,
              !(window.firstResponder is NSText) else { return false }
        let phase: Phase = event.type == .keyUp ? .up : (event.isARepeat ? .repeating : .down)
        let key = event.keyCode
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if key == Key.backslash {
            switch phase {
            case .down: session.holdMode = (session.step == .look && !mods.contains(.shift)) ? .noLook : .original
            case .up: session.holdMode = .none
            case .repeating: break
            }
            return true
        }
        guard phase != .up else { return false }
        if key == Key.escape, mods.isEmpty { window.makeFirstResponder(nil) }
        if key == Key.left || key == Key.right, mods.isEmpty {
            session.move(by: key == Key.left ? -1 : 1)
            return true
        }
        guard phase == .down, mods.isEmpty else { return false }
        if let n = Key.digits.firstIndex(of: key), session.step == .look {
            let tool = EditTool.allCases[n]
            session.tool = session.tool == tool ? nil : tool
            return true
        }
        if key == Key.g, session.isBatch, session.step != .export {
            session.showWall.toggle()
            return true
        }
        return false
    }

    /// 實體按鍵碼。不看字元：中文注音輸入法下 G、數字列打出來是注音符號。
    private enum Key {
        static let escape: UInt16 = 53, left: UInt16 = 123, right: UInt16 = 124, backslash: UInt16 = 42, g: UInt16 = 5
        static let digits: [UInt16] = [18, 19, 20, 21, 23, 22]
    }
}

/// 在視窗存在期間掛一個本機鍵盤監聽。
private struct KeyMonitor: ViewModifier {
    let handler: (NSEvent) -> Bool
    @State private var token = Token()

    final class Token { var monitor: Any?; var mouse: Any? }

    func body(content: Content) -> some View {
        content
            .onAppear {
                token.monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { event in
                    handler(event) ? nil : event
                }
                // 點任何地方先把鍵盤焦點還給照片；點到滑桿時它會在這之後重新拿到焦點。
                token.mouse = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { event in
                    if let w = event.window, w.sheetParent == nil, !(w.firstResponder is NSText) {
                        w.makeFirstResponder(nil)
                    }
                    return event
                }
            }
            .onDisappear {
                if let m = token.monitor { NSEvent.removeMonitor(m) }
                token.monitor = nil
                if let m = token.mouse { NSEvent.removeMonitor(m) }
                token.mouse = nil
            }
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
        if session.step != .export {
            ToolbarItem(placement: .primaryAction) {
                Button { model.startExport() } label: { Text("存檔") }
                    .buttonStyle(.borderedProminent)
                    .tint(.white)
                    .foregroundStyle(.black)
                    .accessibilityIdentifier("toolbar.export")
            }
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
