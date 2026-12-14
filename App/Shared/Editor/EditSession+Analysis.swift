import CoreImage
import Foundation
import LooksEngine

extension EditSession {
    /// 逐張讀圖、分析（同時 3 張），邊算邊更新畫面；全部完成後跑批次分組。
    func startAnalysis() {
        guard analysisTask == nil else { return }
        let work = photos.filter { $0.status == .pending }.map { ($0.id, $0.url) }
        setAnalysisProgress(done: 0, total: work.count)
        analysisTask = Task { [weak self] in
            let analyzer = PhotoAnalyzer()
            await withTaskGroup(of: (UUID, PhotoLoader.Loaded?).self) { group in
                var next = 0
                func launch(_ group: inout TaskGroup<(UUID, PhotoLoader.Loaded?)>) {
                    guard next < work.count else { return }
                    let (id, url) = work[next]
                    next += 1
                    group.addTask { (id, try? PhotoLoader.load(url, analyzer: analyzer)) }
                }
                for _ in 0..<3 { launch(&group) }
                var done = 0
                for await (id, loaded) in group {
                    done += 1
                    self?.applyLoaded(id, loaded)
                    self?.setAnalysisProgress(done: done, total: work.count)
                    launch(&group)
                }
            }
            self?.runBatchAnalysis()
        }
    }

    func applyLoaded(_ id: UUID, _ loaded: PhotoLoader.Loaded?) {
        guard let entry = entry(id) else { return }
        guard let loaded else { entry.status = .failed; touch(); return }
        entry.proxy = loaded.proxy
        entry.small = loaded.small
        entry.pixelSize = loaded.size
        entry.analysis = loaded.analysis
        entry.auto = loaded.analysis.correction
        entry.status = .ready
        if state.corrections[id] == nil {
            replaceState { $0.corrections[id] = loaded.analysis.correction }
        } else {
            touch()
        }
        if currentID == nil { currentID = id }
    }

    /// 全部照片分析完之後：分組、各組強度、代表照、共同目標範圍。
    func runBatchAnalysis() {
        let inputs = readyPhotos.compactMap { e in e.analysis.map { BatchInput(id: e.id, analysis: $0) } }
        guard inputs.count >= 2 else { return }
        let result = BatchAnalyzer().analyze(inputs)
        for entry in readyPhotos {
            guard let harmonized = result.corrections[entry.id] else { continue }
            // 只替沒被手改過的照片換成統一後的校正。
            if state.corrections[entry.id] == entry.auto {
                replaceState { $0.corrections[entry.id] = harmonized }
            }
            entry.auto = harmonized
        }
        if state.groups.isEmpty { replaceState { $0.groups = result.groups } }
        startAtFirstReviewPhoto()
        setRepresentatives(result.representativeIDs)
        setBatchTargets(result.targets)
    }

    /// 剛載入、使用者還沒自己選過照片：從排最前（要看的）那張開始。只做第一次；之後（例如再加照片）不搶選取。
    /// 「使用者自己選過」看 `userNavigated`（任何非這裡造成的 currentID 變動），不看停留或復原紀錄。
    func startAtFirstReviewPhoto() {
        guard !didAutoStart else { return }
        didAutoStart = true
        guard !restored, !userNavigated, let first = orderedPhotos.first, first.id != currentID else { return }
        autoNavigating = true
        select(first.id)
        autoNavigating = false
    }

    /// 還沒讀完的照片數。
    var isAnalyzing: Bool { analysisDone < analysisTotal }
}
