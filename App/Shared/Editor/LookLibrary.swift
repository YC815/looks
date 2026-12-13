import CoreGraphics
import Foundation
import LooksEngine
import Observation

struct LookItem: Identifiable, Equatable {
    var look: Look
    var isBuiltin: Bool
    var id: UUID { look.id }
    var name: String { look.name }
}

/// Look 庫。自己的 Look 存成 Application Support 下的 `<id>.look` 加 `<id>.png` 縮圖；內建的唯讀。
@MainActor
@Observable
final class LookLibrary {
    let directory: URL
    private(set) var custom: [LookItem] = []
    let builtins: [LookItem] = BuiltinLooks.all.map { LookItem(look: $0, isBuiltin: true) }
    private(set) var thumbnails: [UUID: CGImage] = [:]
    private(set) var thumbnailRevision = 0

    var all: [LookItem] { builtins + custom }

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Looks", isDirectory: true).appendingPathComponent("Looks", isDirectory: true)
    }

    init(directory: URL = LookLibrary.defaultDirectory) {
        self.directory = directory
        load()
    }

    func item(_ id: UUID?) -> LookItem? {
        guard let id else { return nil }
        return all.first { $0.id == id }
    }

    func thumbnail(_ id: UUID) -> CGImage? { thumbnails[id] }

    // MARK: 讀寫

    func load() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let dated: [(Date, Look)] = urls
            .filter { $0.pathExtension == LookFile.fileExtension }
            .compactMap { url in
                guard let look = try? LookFile.read(url) else { return nil }
                // 內建的資料在引擎裡，不該有使用者檔案；舊版或誤存的副本清掉，免得重複出現。
                if BuiltinLooks.look(id: look.id) != nil {
                    try? FileManager.default.removeItem(at: url)
                    try? FileManager.default.removeItem(at: thumbURL(look.id))
                    return nil
                }
                let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                return (date ?? .distantPast, look)
            }
        custom = dated.sorted { $0.0 < $1.0 }.map { LookItem(look: $0.1, isBuiltin: false) }
        for item in custom { loadThumbnail(item.id) }
    }

    private func fileURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).look") }
    private func thumbURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).png") }

    /// 新增或更新自己的 Look。內建的 id 會被拒絕。
    @discardableResult
    func save(_ look: Look) throws -> LookItem {
        guard BuiltinLooks.look(id: look.id) == nil else { throw LibraryError.readOnly }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try LookFile.write(look, to: fileURL(look.id))
        let item = LookItem(look: look, isBuiltin: false)
        if let i = custom.firstIndex(where: { $0.id == look.id }) {
            custom[i] = item
        } else {
            custom.append(item)
        }
        thumbnails[look.id] = nil
        thumbnailRevision += 1
        return item
    }

    /// 不跟現有 Look 重名：重名就加序號（「清透 2」）。
    func uniqueName(_ base: String) -> String {
        let taken = Set(all.map(\.name))
        guard taken.contains(base) else { return base }
        var n = 2
        while taken.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    /// 存成 Look 的預設名稱：從某個 Look 改來的就用它的名字加序號，否則用日期（「Look 12/14」）。
    func suggestedName(from source: LookItem?, now: Date = Date()) -> String {
        if let source { return uniqueName(source.name) }
        let f = DateFormatter()
        f.dateFormat = "M/d"
        return uniqueName("Look \(f.string(from: now))")
    }

    func rename(_ id: UUID, to name: String) throws {
        guard var item = custom.first(where: { $0.id == id }) else { throw LibraryError.readOnly }
        item.look.name = name
        try save(item.look)
    }

    /// 複製成新的自己的 Look，名稱後加「 副本」。內建的也可複製。
    @discardableResult
    func duplicate(_ id: UUID) throws -> LookItem {
        guard var look = item(id)?.look else { throw LibraryError.missing }
        look.id = UUID()
        look.name = uniqueName(look.name + " 副本")
        let new = try save(look)
        if let thumb = thumbnails[id] { setThumbnail(thumb, for: new.id) }
        return new
    }

    func delete(_ id: UUID) throws {
        guard custom.contains(where: { $0.id == id }) else { throw LibraryError.readOnly }
        try? FileManager.default.removeItem(at: fileURL(id))
        try? FileManager.default.removeItem(at: thumbURL(id))
        custom.removeAll { $0.id == id }
        thumbnails[id] = nil
    }

    func exportFile(_ id: UUID, to url: URL) throws {
        guard let look = item(id)?.look else { throw LibraryError.missing }
        try LookFile.write(look, to: url)
    }

    /// 匯入 `.look`。id 已存在（含內建）時另給新 id，避免覆蓋。
    @discardableResult
    func importFile(_ url: URL) throws -> LookItem {
        var look = try LookFile.read(url)
        if item(look.id) != nil { look.id = UUID() }
        return try save(look)
    }

    // MARK: 縮圖

    func setThumbnail(_ image: CGImage, for id: UUID) {
        thumbnails[id] = image
        thumbnailRevision += 1
        guard custom.contains(where: { $0.id == id }) else { return }
        if let data = ThumbnailCodec.png(image) { try? data.write(to: thumbURL(id)) }
    }

    private func loadThumbnail(_ id: UUID) {
        if let image = ThumbnailCodec.read(thumbURL(id)) { thumbnails[id] = image }
    }

    /// 用一張範例縮圖重畫所有缺的（或全部的）Look 縮圖。
    func refreshThumbnails(sample: SampleImage, force: Bool = false) {
        let pending = all.filter { force || thumbnails[$0.id] == nil }
        guard !pending.isEmpty else { return }
        Task.detached(priority: .utility) {
            for item in pending {
                guard let image = RenderEngine.shared.thumbnail(of: sample, look: item.look, edge: 420) else { continue }
                await self.setThumbnail(image, for: item.id)
            }
        }
    }

    enum LibraryError: Error { case readOnly, missing }
}
