import Foundation

struct SessionSnapshot: Codable, Equatable {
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

/// 「未完成」的工作階段：自動存、啟動時恢復。
struct SessionStore: Sendable {
    let url: URL

    static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Looks", isDirectory: true).appendingPathComponent("session.json")
    }

    init(url: URL = SessionStore.defaultURL) { self.url = url }

    func write(_ snapshot: SessionSnapshot) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
    }

    /// 讀不到、壞掉、或照片全都不見了就回傳 nil。
    func read() -> SessionSnapshot? {
        guard let data = try? Data(contentsOf: url),
              var snapshot = try? JSONDecoder().decode(SessionSnapshot.self, from: data) else { return nil }
        snapshot.photos = snapshot.photos.filter { FileManager.default.fileExists(atPath: $0.path) }
        return snapshot.photos.isEmpty ? nil : snapshot
    }

    func clear() { try? FileManager.default.removeItem(at: url) }
}

extension EditSession {
    func snapshot() -> SessionSnapshot {
        SessionSnapshot(photos: photos.map { .init(id: $0.id, path: $0.url.path) }, state: state, step: step,
                        currentID: currentID, reviewed: Array(reviewed), representativeIDs: representativeIDs,
                        showWall: showWall, savedAt: now())
    }

    /// 改動後 1.5 秒存一次。
    func scheduleSave() {
        guard let store else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled, let snap = self?.snapshot() else { return }
            await Task.detached { try? store.write(snap) }.value
        }
    }

    func saveNow() {
        saveTask?.cancel()
        if let store { try? store.write(snapshot()) }
    }

    static func restore(_ snap: SessionSnapshot, library: LookLibrary, store: SessionStore?) -> EditSession {
        let entries = snap.photos.map { PhotoEntry(id: $0.id, url: URL(fileURLWithPath: $0.path)) }
        let s = EditSession(urls: [], library: library, entries: entries)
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
