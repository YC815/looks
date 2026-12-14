import Foundation

struct SessionSnapshot: Codable, Equatable, Identifiable {
    var id: UUID
    struct Photo: Codable, Equatable {
        var id: UUID
        var path: String
    }
    var photos: [Photo]
    var state: EditState
    var step: EditStep
    var currentID: UUID?
    var reviewed: [UUID]
    var representativeIDs: [UUID]
    var showWall: Bool
    var savedAt: Date
}

/// 「未完成」的工作階段：每個工作階段一個檔（`sessions/<id>.json`），自動存、啟動時恢復。
/// 最多留 `limit` 個，超過時最舊的才被擠掉（由 `AppModel` 先跟使用者確認）。
struct SessionStore: Sendable {
    static let limit = 5

    let directory: URL

    static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Looks", isDirectory: true)
    }

    static var defaultDirectory: URL { supportDirectory.appendingPathComponent("sessions", isDirectory: true) }

    init(directory: URL = SessionStore.defaultDirectory) {
        self.directory = directory
        if directory == Self.defaultDirectory { migrateLegacy(Self.supportDirectory.appendingPathComponent("session.json")) }
    }

    private func file(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).json") }

    func write(_ snapshot: SessionSnapshot) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: file(snapshot.id), options: .atomic)
    }

    /// 讀不到、壞掉、或照片全都不見的略過。最新的在前。
    func readAll() -> [SessionSnapshot] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let snaps = files.filter { $0.pathExtension == "json" }.compactMap { url -> SessionSnapshot? in
            guard let data = try? Data(contentsOf: url),
                  var snapshot = try? JSONDecoder().decode(SessionSnapshot.self, from: data) else { return nil }
            snapshot.photos = snapshot.photos.filter { FileManager.default.fileExists(atPath: $0.path) }
            return snapshot.photos.isEmpty ? nil : snapshot
        }
        return snaps.sorted { $0.savedAt > $1.savedAt }
    }

    func clear(_ id: UUID) { try? FileManager.default.removeItem(at: file(id)) }

    /// 舊版只有一個 `session.json`（沒有 id）：補上 id 搬進資料夾。
    private func migrateLegacy(_ legacy: URL) {
        guard let data = try? Data(contentsOf: legacy),
              var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        json["id"] = UUID().uuidString
        if let fixed = try? JSONSerialization.data(withJSONObject: json),
           let snap = try? JSONDecoder().decode(SessionSnapshot.self, from: fixed) { try? write(snap) }
        try? FileManager.default.removeItem(at: legacy)
    }
}

extension EditSession {
    func snapshot() -> SessionSnapshot {
        SessionSnapshot(id: id, photos: photos.map { .init(id: $0.id, path: $0.url.path) }, state: state, step: step,
                        currentID: currentID, reviewed: Array(reviewed), representativeIDs: representativeIDs,
                        showWall: showWall, savedAt: now())
    }

    /// 改動後 1.5 秒存一次。
    func scheduleSave() {
        guard let store, !exported else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled, let snap = self?.snapshot() else { return }
            await Task.detached { try? store.write(snap) }.value
        }
    }

    func saveNow() {
        saveTask?.cancel()
        if let store, !exported { try? store.write(snapshot()) }
    }

    static func restore(_ snap: SessionSnapshot, library: LookLibrary, store: SessionStore?) -> EditSession {
        let entries = snap.photos.map { PhotoEntry(id: $0.id, url: URL(fileURLWithPath: $0.path)) }
        let s = EditSession(urls: [], library: library, id: snap.id, entries: entries)
        s.store = store
        s.restored = true
        s.replaceState { $0 = snap.state.droppingUnknownSources { library.item($0) != nil } }
        s.step = snap.step
        s.currentID = snap.currentID ?? entries.first?.id
        s.selection = s.currentID.map { [$0] } ?? []
        s.reviewed = Set(snap.reviewed)
        s.setRepresentatives(snap.representativeIDs)
        s.showWall = snap.showWall
        return s
    }
}
