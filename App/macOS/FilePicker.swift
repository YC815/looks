import AppKit
import UniformTypeIdentifiers

/// 開啟面板與儲存面板。
@MainActor
enum FilePicker {
    static func openPhotos(allowsFolders: Bool = true, multiple: Bool = true, message: String? = nil) -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = allowsFolders
        panel.allowsMultipleSelection = multiple
        panel.allowedContentTypes = [.heic, .jpeg, .png, .heif]
        if let message { panel.message = message }
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func open(types: [UTType]) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = types
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func save(name: String, type: UTType) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [type]
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseFolder() -> URL? {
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
