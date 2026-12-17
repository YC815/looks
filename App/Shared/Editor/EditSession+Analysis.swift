import CoreImage
import Foundation
import LooksEngine

extension EditSession {
    /// 同時分析的張數：核心數減 3（留給畫面與渲染），至少 3、最多 6。
    static var analysisParallelism: Int { min(max(ProcessInfo.processInfo.activeProcessorCount - 3, 3), 6) }

    /// 逐張讀圖、分析，邊算邊更新畫面；全部完成後跑批次分組。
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
                for _ in 0..<Self.analysisParallelism { launch(&group) }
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
        guard let loaded else { entry.status = .failed; touch(affecting: id); return }
        ImageCache.shared.store(proxy: loaded.proxy, small: loaded.small, id: id)
        entry.pixelSize = loaded.size
        entry.analysis = loaded.analysis
        entry.auto = loaded.analysis.correction
        entry.status = .ready
        if state.corrections[id] == nil {
            replaceState(affecting: id) { $0.corrections[id] = loaded.analysis.correction }
        } else {
            touch(affecting: id)
        }
        if currentID == nil { currentID = id }
        if exploreWhenReady, id == currentID, step == .look {
            exploreWhenReady = false
            openExplorer()
        }
    }

    /// 全部照片分析完之後：分組、各組強度、代表照、共同目標範圍。
    func runBatchAnalysis() {
        let inputs = readyPhotos.compactMap { e in e.analysis.map { BatchInput(id: e.id, analysis: $0) } }
        guard inputs.count >= 2 else { return }
        let result = BatchAnalyzer().analyze(inputs)
        // 只替沒被手改過的照片換成統一後的校正；一次寫入，不是每張各觸發一次重畫與存檔。
        let untouched = readyPhotos.filter { state.corrections[$0.id] == $0.auto }
        replaceState { s in
            for entry in untouched {
                if let harmonized = result.corrections[entry.id] { s.corrections[entry.id] = harmonized }
            }
        }
        for entry in readyPhotos {
            if let harmonized = result.corrections[entry.id] { entry.auto = harmonized }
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
