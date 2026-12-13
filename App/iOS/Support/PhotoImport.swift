import SwiftUI
import PhotosUI
import CoreTransferable
import UniformTypeIdentifiers

/// 從相簿選到的原檔，已複製進 app 資料夾（工作階段恢復時還讀得到）。
struct PickedPhoto: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let dest = PhotoImporter.newURL(ext: received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: dest)
            return PickedPhoto(url: dest)
        }
    }
}

enum PhotoImporter {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Looks", isDirectory: true).appendingPathComponent("Imports", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func newURL(ext: String) -> URL {
        let e = ext.isEmpty ? "heic" : ext.lowercased()
        return directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(e)
    }

    /// 依選取順序讀出原檔；讀不出來的略過。
    static func load(_ items: [PhotosPickerItem]) async -> [URL] {
        var out: [URL] = []
        for item in items {
            if let p = try? await item.loadTransferable(type: PickedPhoto.self) { out.append(p.url) }
        }
        return out
    }

    /// 刪掉沒有被「未完成」工作階段引用的匯入檔。
    static func cleanup(keeping paths: Set<String>) {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in urls where !paths.contains(url.path) && url.lastPathComponent != "sample-fake.png" {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
