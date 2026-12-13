import Foundation
import Observation

/// 逐張全尺寸渲染成 HEIC，再存進相簿「Looks」。可取消、可重試失敗的。
@MainActor
@Observable
final class PhoneExport {
    enum Status: Equatable { case pending, running, done, failed(String) }

    let items: [ExportJob.Item]
    private(set) var statuses: [UUID: Status]
    private(set) var isRunning = false
    private(set) var permissionDenied = false
    @ObservationIgnored private var cancel = CancelFlag()

    init(items: [ExportJob.Item]) {
        self.items = items
        statuses = Dictionary(uniqueKeysWithValues: items.map { ($0.id, .pending) })
    }

    convenience init(session: EditSession) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LooksExport", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        self.init(items: session.makeExportJob(directory: dir).items)
    }

    var doneCount: Int { statuses.values.filter { $0 == .done }.count }
    var failedIDs: [UUID] { items.map(\.id).filter { if case .failed = statuses[$0] { true } else { false } } }
    var isFinished: Bool { !isRunning && !items.isEmpty && statuses.values.allSatisfy { $0 == .done } }
    var progress: Double { items.isEmpty ? 1 : Double(doneCount) / Double(items.count) }
    var outputs: [URL] { items.filter { statuses[$0.id] == .done }.map(\.output) }
    var hasStarted: Bool { statuses.values.contains { $0 != .pending } }

    func start() { run(items.filter { statuses[$0.id] != .done }) }

    func retryFailed() {
        let failed = Set(failedIDs)
        run(items.filter { failed.contains($0.id) })
    }

    func stop() { cancel.set() }

    func dismissPermissionAlert() { permissionDenied = false }

    private func run(_ list: [ExportJob.Item]) {
        guard !isRunning, !list.isEmpty else { return }
        isRunning = true
        permissionDenied = false
        cancel = CancelFlag()
        let flag = cancel
        for item in list { statuses[item.id] = .pending }
        Task { [weak self] in
            guard await PhotoLibrarySaver.authorize() else {
                self?.permissionDenied = true
                self?.isRunning = false
                return
            }
            for item in list {
                if flag.isSet { break }
                self?.statuses[item.id] = .running
                let result = await Self.process(item)
                self?.statuses[item.id] = result
            }
            self?.isRunning = false
        }
    }

    nonisolated private static func process(_ item: ExportJob.Item) async -> Status {
        let rendered = await Task.detached(priority: .userInitiated) { ExportJob.export(item) }.value
        switch rendered {
        case .done:
            do {
                try await PhotoLibrarySaver.save(item.output)
                return .done
            } catch { return .failed("\(error)") }
        case .failed(let message): return .failed(message)
        default: return .failed("unknown")
        }
    }
}
