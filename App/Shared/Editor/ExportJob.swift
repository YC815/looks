import CoreImage
import CoreGraphics
import Foundation
import LooksEngine
import Observation

enum ExportNaming {
    /// 原資料夾旁的 `Looks` 子資料夾、檔名加 `-looks`、副檔名 heic。同一批內撞名時加 `-2`、`-3`。
    static func outputURL(for source: URL, directory: URL? = nil, taken: inout Set<URL>) -> URL {
        let dir = directory ?? source.deletingLastPathComponent().appendingPathComponent("Looks", isDirectory: true)
        let stem = source.deletingPathExtension().lastPathComponent + "-looks"
        var url = dir.appendingPathComponent(stem).appendingPathExtension("heic")
        var n = 2
        while taken.contains(url) {
            url = dir.appendingPathComponent("\(stem)-\(n)").appendingPathExtension("heic")
            n += 1
        }
        taken.insert(url)
        return url
    }
}

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var isSet: Bool { lock.withLock { flag } }
    func set() { lock.withLock { flag = true } }
}

/// 逐張全尺寸渲染成 HEIC。可取消、可重試失敗的。
@MainActor
@Observable
final class ExportJob {
    enum Status: Equatable { case pending, running, done, failed(String) }

    struct Item: @unchecked Sendable {
        var id: UUID
        var source: URL
        var output: URL
        var params: RenderParams
        var masks: MaskSet
    }

    let items: [Item]
    /// 建立這份工作時的編輯狀態。之後狀態變了，這份成品就不是現在的畫面。
    let snapshot: EditState?
    private(set) var statuses: [UUID: Status]
    private(set) var isRunning = false
    private(set) var wasCancelled = false
    /// `authorize` 回傳 false（手機：沒有相簿權限）。
    private(set) var permissionDenied = false
    /// 開始前的檢查。回傳 false 就不寫任何檔。
    @ObservationIgnored var authorize: (@Sendable () async -> Bool)?
    /// 每張寫完（含失敗）、狀態更新之後呼叫。測試用，可在這裡取消。
    @ObservationIgnored var afterItem: (@MainActor (Item) -> Void)?
    /// 寫出一張之後的收尾（手機：存進相簿）。拋錯就算這張失敗。
    @ObservationIgnored var deliver: (@Sendable (Item) async throws -> Void)?
    @ObservationIgnored private var cancel = CancelFlag()
    @ObservationIgnored private var task: Task<Void, Never>?

    init(items: [Item], snapshot: EditState? = nil) {
        self.items = items
        self.snapshot = snapshot
        statuses = Dictionary(uniqueKeysWithValues: items.map { ($0.id, .pending) })
    }

    var doneCount: Int { statuses.values.filter { $0 == .done }.count }
    var failedIDs: [UUID] { items.map(\.id).filter { if case .failed = statuses[$0] { true } else { false } } }
    var isFinished: Bool { !isRunning && statuses.values.allSatisfy { $0 == .done } }
    var progress: Double { items.isEmpty ? 1 : Double(doneCount) / Double(items.count) }

    func start() { run(items.filter { statuses[$0.id] != .done }) }

    func retryFailed() {
        let failed = Set(failedIDs)
        run(items.filter { failed.contains($0.id) })
    }

    func stop() {
        cancel.set()
        wasCancelled = true
    }

    private func run(_ list: [Item]) {
        guard !isRunning, !list.isEmpty else { return }
        isRunning = true
        wasCancelled = false
        permissionDenied = false
        cancel = CancelFlag()
        let flag = cancel
        let authorize = authorize, deliver = deliver
        for item in list { statuses[item.id] = .pending }
        task = Task.detached(priority: .userInitiated) { [weak self] in
            if let authorize, !(await authorize()) {
                await self?.deny()
                return
            }
            // 這一次新寫出的檔（原本就不存在的）。取消時刪掉，不動先前就在的。
            var fresh: [(id: UUID, url: URL)] = []
            for item in list {
                if flag.isSet { break }
                await self?.set(item.id, .running)
                let existed = FileManager.default.fileExists(atPath: item.output.path)
                var result = Self.export(item)
                if result == .done, let deliver {
                    do { try await deliver(item) } catch { result = .failed("\(error)") }
                }
                if !existed, FileManager.default.fileExists(atPath: item.output.path) { fresh.append((item.id, item.output)) }
                await self?.set(item.id, result)
                await self?.afterItem?(item)
            }
            // 已交給 `deliver`（手機存進相簿）的不收回；只有純寫檔的 Mac 版取消時清掉這次寫的檔。
            let discarded = flag.isSet && deliver == nil ? fresh : []
            for f in discarded { try? FileManager.default.removeItem(at: f.url) }
            await self?.finish(reset: discarded.map(\.id))
        }
    }

    func dismissPermissionAlert() { permissionDenied = false }

    private func deny() { permissionDenied = true; isRunning = false }

    private func set(_ id: UUID, _ s: Status) { statuses[id] = s }
    private func finish(reset: [UUID] = []) {
        for id in reset { statuses[id] = .pending }
        isRunning = false
    }

    nonisolated static func export(_ item: Item) -> Status {
        autoreleasepool {
            do {
                let image = try ImageLoader.load(item.source)
                let engine = RenderEngine.shared
                let out = engine.image(image, item.params, masks: item.masks, quality: .full)
                try FileManager.default.createDirectory(at: item.output.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try ImageExporter.writeHEIC(out, to: item.output, context: engine.context)
                return .done
            } catch {
                return .failed("\(error)")
            }
        }
    }
}

extension EditSession {
    func makeExportJob(directory: URL? = nil) -> ExportJob {
        var taken = Set<URL>()
        let items = readyPhotos.map { e in
            ExportJob.Item(id: e.id, source: e.url, output: ExportNaming.outputURL(for: e.url, directory: directory, taken: &taken),
                           params: params(for: e.id, step: .look), masks: e.analysis?.masks ?? .none)
        }
        return ExportJob(items: items, snapshot: state)
    }

    /// 目前的存檔工作；編輯狀態或照片組成已經變了（寫出的跟現在畫面不同）時為 nil。
    var currentExport: ExportJob? {
        guard let job = export, let snap = job.snapshot, snap == state,
              job.items.map(\.id) == readyPhotos.map(\.id) else { return nil }
        return job
    }

    /// 有存過，但畫面上的內容之後又改過。
    var exportIsStale: Bool { export != nil && currentExport == nil }

    func beginExport(directory: URL? = nil, configure: (ExportJob) -> Void = { _ in }) {
        if let directory { exportDirectory = directory }
        let job = makeExportJob(directory: directory ?? exportDirectory)
        configure(job)
        export = job
        job.start()
    }
}

extension PhotoCanvasState {
    func zoomCentered(_ factor: CGFloat) {
        zoom(by: factor, anchor: CGPoint(x: viewSize.width / 2, y: viewSize.height / 2))
    }
}
