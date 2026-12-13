import AppKit
import UniformTypeIdentifiers

/// 開啟面板與儲存面板。
@MainActor
enum FilePicker {
    /// 除錯用：`-pick 路徑1,路徑2;路徑3` 依序餵給每一次開啟／儲存面板，不彈出面板（自動化測試用）。
    private static var scripted: [[URL]] = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-pick"), args.indices.contains(i + 1) else { return [] }
        return args[i + 1].split(separator: ";").map { $0.split(separator: ",").map { URL(fileURLWithPath: String($0)) } }
    }()

    private static func nextScripted() -> [URL]? {
        scripted.isEmpty ? nil : scripted.removeFirst()
    }

    static func openPhotos(allowsFolders: Bool = true, multiple: Bool = true, message: String? = nil) -> [URL] {
        if let urls = nextScripted() { return urls }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = allowsFolders
        panel.allowsMultipleSelection = multiple
        panel.allowedContentTypes = [.heic, .jpeg, .png, .heif]
        if let message { panel.message = message }
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func open(types: [UTType]) -> URL? {
        if let urls = nextScripted() { return urls.first }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = types
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func save(name: String, type: UTType) -> URL? {
        if let urls = nextScripted() { return urls.first }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [type]
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseFolder() -> URL? {
        if let urls = nextScripted() { return urls.first }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    static var modifiers: NSEvent.ModifierFlags { NSEvent.modifierFlags }
}

extension UTType {
    static let lookFile = UTType(filenameExtension: "look") ?? .json
    static let cubeFile = UTType(filenameExtension: "cube") ?? .plainText
}
