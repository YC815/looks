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
///
/// 純寫檔（Mac）時先寫到目的地旁的暫存資料夾，整批都成功才逐一換進正式檔名：
/// 取消或失敗時，目的地裡原有的檔案原封不動，也不會有新舊混雜。
/// 有 `deliver`（手機：存進相簿）時沒有「覆寫」這回事，維持逐張寫出、逐張交付。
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
    /// 暫存檔已全部換進正式檔名。
    private(set) var isCommitted = false
    /// `authorize` 回傳 false（手機：沒有相簿權限）。
    private(set) var permissionDenied = false
    /// 開始前的檢查。回傳 false 就不寫任何檔。
    @ObservationIgnored var authorize: (@Sendable () async -> Bool)?
    /// 每張寫完（含失敗）、狀態更新之後呼叫。測試用，可在這裡取消。
    @ObservationIgnored var afterItem: (@MainActor (Item) -> Void)?
    /// 換檔前呼叫（所有暫存檔都已寫好）。測試用。
    @ObservationIgnored var beforeCommit: (@MainActor () -> Void)?
    /// 寫出一張之後的收尾（手機：存進相簿）。拋錯就算這張失敗。
    @ObservationIgnored var deliver: (@Sendable (Item) async throws -> Void)?
    @ObservationIgnored private var cancel = CancelFlag()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let jobID = UUID()
    /// 已寫好、還沒換進正式檔名的暫存檔。
    @ObservationIgnored private var staged: [UUID: URL] = [:]

    init(items: [Item], snapshot: EditState? = nil) {
        self.items = items
        self.snapshot = snapshot
        statuses = Dictionary(uniqueKeysWithValues: items.map { ($0.id, .pending) })
    }

    var doneCount: Int { statuses.values.filter { $0 == .done }.count }
    var failedIDs: [UUID] { items.map(\.id).filter { if case .failed = statuses[$0] { true } else { false } } }
    var isFinished: Bool {
        !isRunning && statuses.values.allSatisfy { $0 == .done } && (deliver != nil || isCommitted)
    }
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

    /// 丟掉還沒換檔的暫存檔（工作被新的取代、或放棄重試時）。
    func discard() {
        removeStaged()
    }

    private func stagingURL(for item: Item) -> URL {
        item.output.deletingLastPathComponent()
            .appendingPathComponent(".looks-staging-\(jobID.uuidString.prefix(8))", isDirectory: true)
            .appendingPathComponent(item.output.lastPathComponent)
    }

    private func removeStaged() {
        let fm = FileManager.default
        for url in staged.values { try? fm.removeItem(at: url) }
        for item in items { try? fm.removeItem(at: stagingURL(for: item).deletingLastPathComponent()) }
        staged = [:]
    }

    private func run(_ list: [Item]) {
        guard !isRunning, !list.isEmpty else { return }
        isRunning = true
        wasCancelled = false
        permissionDenied = false
        cancel = CancelFlag()
        let flag = cancel
        let authorize = authorize, deliver = deliver
        let staging = deliver == nil
        let targets = Dictionary(uniqueKeysWithValues: list.map { ($0.id, staging ? stagingURL(for: $0) : $0.output) })
        for item in list { statuses[item.id] = .pending }
        task = Task.detached(priority: .userInitiated) { [weak self] in
            if let authorize, !(await authorize()) {
                await self?.deny()
                return
            }
            for item in list {
                if flag.isSet { break }
                await self?.set(item.id, .running)
                var written = item
                written.output = targets[item.id] ?? item.output
                var result = Self.export(written)
                if result == .done, let deliver {
                    do { try await deliver(item) } catch { result = .failed("\(error)") }
                }
                if staging, result == .done { await self?.stage(item.id, written.output) }
                await self?.set(item.id, result)
                await self?.afterItem?(item)
            }
            await self?.finish(cancelled: flag.isSet, staging: staging)
        }
    }

    func dismissPermissionAlert() { permissionDenied = false }

    private func deny() { permissionDenied = true; isRunning = false }

    private func set(_ id: UUID, _ s: Status) { statuses[id] = s }
    private func stage(_ id: UUID, _ url: URL) { staged[id] = url }

    private func finish(cancelled: Bool, staging: Bool) {
        defer { isRunning = false }
        guard staging else { return }
        if cancelled {
            // 取消：暫存檔全丟，狀態全部回到待存；目的地裡原有的檔案沒被碰過。
            removeStaged()
            for item in items { statuses[item.id] = .pending }
            return
        }
        guard items.allSatisfy({ statuses[$0.id] == .done }) else { return }   // 有失敗的：留著暫存檔等重試
        beforeCommit?()
        commit()
    }

    /// 整批都寫好了：逐一把暫存檔換進正式檔名（已存在的原子性替換）。
    private func commit() {
        let fm = FileManager.default
        for item in items {
            guard let temp = staged[item.id] else { continue }
            do {
                if fm.fileExists(atPath: item.output.path) {
                    _ = try fm.replaceItemAt(item.output, withItemAt: temp)
                } else {
                    try fm.moveItem(at: temp, to: item.output)
                }
                staged[item.id] = nil
            } catch {
                statuses[item.id] = .failed("\(error)")
            }
        }
        isCommitted = failedIDs.isEmpty
        if isCommitted { removeStaged() }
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
        export?.discard()
        export = job
        job.start()
    }
}

extension PhotoCanvasState {
    func zoomCentered(_ factor: CGFloat) {
        zoom(by: factor, anchor: CGPoint(x: viewSize.width / 2, y: viewSize.height / 2))
    }
}
