import SwiftUI

struct LooksCommands: Commands {
    let model: AppModel
    @AppStorage(HelpText.key) private var showHelp = true

    var body: some Commands {
        CommandGroup(replacing: .undoRedo) {
            Button("復原") { model.session?.undo() }
                .keyboardShortcut("z", modifiers: .command)
            Button("重做") { model.session?.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .newItem) {
            Button(model.session == nil ? "開啟照片…" : "加入照片…") {
                let urls = FilePicker.openPhotos()
                if !urls.isEmpty { model.addToSession(urls: urls) }
            }
            .keyboardShortcut("o", modifiers: .command)
            Button("匯入 Look…") {
                if let url = FilePicker.open(types: [.lookFile]) { model.importLooks([url]) }
            }
            Button("存成 Look…") { model.sheet = .saveLook }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(!model.canSaveLook)
            Button("存檔") { model.startExport() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(model.session == nil)
            Button("存檔到指定資料夾…") { model.session?.exportToChosenFolder() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(model.session == nil)
            Button("回首頁") { model.closeSession() }
                .keyboardShortcut("w", modifiers: .command)
                .disabled(model.session == nil)
        }
        CommandGroup(after: .toolbar) {
            Divider()
            Toggle("顯示說明", isOn: $showHelp)
                .keyboardShortcut("/", modifiers: .command)
            Divider()
            Button("放大") { model.session?.canvasState.zoomCentered(1.25) }
                .keyboardShortcut("=", modifiers: .command)
            Button("縮小") { model.session?.canvasState.zoomCentered(0.8) }
                .keyboardShortcut("-", modifiers: .command)
            Button("適合視窗") { model.session?.canvasState.reset() }
                .keyboardShortcut("0", modifiers: .command)
        }
    }
}
