import Foundation
import LooksEngine

/// 啟動參數 `-perf-drive slider,wheel,look` 讓 App 自己跑一輪拖動與切 Look（不用實體輸入），
/// 逐項把「預覽更新次數／秒、CPU、主執行緒最長停頓」寫進 `PerfLog`。需搭配 `-open <照片資料夾>`。
@MainActor
enum PerfDriver {
    static var requested: [String] {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-perf-drive"), a.indices.contains(i + 1) else { return [] }
        return a[i + 1].split(separator: ",").map(String.init)
    }

    static func start(_ session: EditSession, scenarios: [String]) {
        Task { @MainActor in
            await waitUntilReady(session)
            PerfLog.write(String(format: "drive: 載入完成，%d 張，記憶體 %.0f MB，proxy 快取 %d、small 快取 %d",
                                 session.photos.count, PerfLog.residentMB(),
                                 ImageCache.shared.counts.proxies, ImageCache.shared.counts.smalls))
            PerfProbe.isEnabled = true
            PerfLog.write("drive: 目前這張 \(session.current?.name ?? "-")，預覽邊長 \(PreviewSizing.edge)")
            session.step = .look
            if let first = session.library.all.first { session.applyLook(first) }
            try? await Task.sleep(for: .seconds(2))
            for name in scenarios {
                switch name {
                case "slider": await drag(session, "拖滑桿（對比）") { look, t in look.basic.contrast = 0.6 * t }
                case "clarity": await drag(session, "拖滑桿（清晰度）") { look, t in look.texture.clarity = 0.6 * t }
                case "wheel": await drag(session, "拖色環（暗部）", tool: .wheels, area: true) { look, t in
                    look.grading.shadows.hue = 360 * t; look.grading.shadows.amount = 0.6
                }
                case "wall": await wall(session)
                case "look": await switchLooks(session)
                default: break
                }
                try? await Task.sleep(for: .seconds(1.5))
            }
            PerfLog.write(String(format: "drive: 結束，記憶體 %.0f MB", PerfLog.residentMB()))
            if ProcessInfo.processInfo.arguments.contains("-perf-exit") { exit(0) }
        }
    }

    private static func waitUntilReady(_ s: EditSession) async {
        var firstImage: Double?
        while s.isAnalyzing || s.preview.image == nil {
            if firstImage == nil, s.preview.image != nil { firstImage = Date().timeIntervalSince(PerfLog.launch) }
            try? await Task.sleep(for: .milliseconds(50))
        }
        PerfLog.write(String(format: "drive: 第一張可看 %.2f 秒、%d 張分析完成 %.2f 秒（自 App 初始化起算）", firstImage ?? -1, s.photos.count,
                             Date().timeIntervalSince(PerfLog.launch)))
        // 等 CPU 靜下來（分析、縮圖都做完）。
        var last = PerfLog.cpuSeconds()
        while true {
            try? await Task.sleep(for: .milliseconds(500))
            let now = PerfLog.cpuSeconds()
            if now - last < 0.15 { return }
            last = now
        }
    }

    /// 以約 60 Hz 送 120 次編輯（兩秒的一次拖曳）。
    private static func drag(_ s: EditSession, _ title: String, tool: EditTool = .basic, area: Bool = false,
                             _ change: @escaping (inout Look, Double) -> Void) async {
        s.tool = tool
        try? await Task.sleep(for: .milliseconds(600))
        let frames0 = s.renderedFrames
        let cpu0 = PerfLog.cpuSeconds()
        _ = PerfProbe.drain()
        let start = ContinuousClock.now
        s.editingChanged(true)
        var worstLate = 0.0
        let count = 120
        for i in 0..<count {
            let due = start + .milliseconds(Double(i) * 1000 / 60)
            try? await Task.sleep(until: due)
            worstLate = max(worstLate, seconds(ContinuousClock.now - due) * 1000)
            let t = Double(i) / Double(count - 1)
            s.editLook("perf.\(title)") { change(&$0, t) }
            if area { s.pulseArea() }
        }
        let elapsed = seconds(ContinuousClock.now - start)
        let frames = s.renderedFrames - frames0
        let cpu = (PerfLog.cpuSeconds() - cpu0) / elapsed * 100
        let endAt = ContinuousClock.now
        let before = s.renderedFrames
        s.editingChanged(false)
        s.endEditing()
        while s.renderMailbox.isBusy || s.renderedFrames == before { try? await Task.sleep(for: .milliseconds(5)) }
        let settle = seconds(ContinuousClock.now - endAt) * 1000
        PerfLog.write(String(format: "drive [%@]：%.2f 秒送 %d 次編輯，主照片更新 %d 次 = %.1f 次/秒，CPU %.0f%%，主執行緒最長延遲 %.0f ms，放開後補完整品質 %.0f ms",
                             title, elapsed, count, frames, Double(frames) / elapsed, cpu, worstLate, settle))
        let parts = PerfProbe.drain().sorted { $0.value.millis > $1.value.millis }.prefix(8)
            .map { String(format: "%@ %.1f ms×%.1f", $0.key, $0.value.millis / Double(max(frames, 1)), Double($0.value.count) / Double(max(frames, 1))) }
        PerfLog.write("  引擎每幀分項：" + parts.joined(separator: "，"))
        s.undo()
    }

    /// 縮圖牆開著拖對比滑桿：量拖動中縮圖牆每輪更新（排程到畫完）的時間、單張縮圖渲染時間、主執行緒延遲，
    /// 以及放開後全部縮圖補畫完的時間。每幀 33 ms 的目標看「主執行緒最長延遲」與「單張縮圖」。
    private static func wall(_ s: EditSession) async {
        s.showWall = true
        try? await Task.sleep(for: .seconds(2))
        // 視窗放得下的格子才會被畫面讀到；量測要涵蓋「50 張全在牆上」的最壞情況，所以替每張都登記需求（與畫面讀到時同一條路）。
        for e in s.photos { s.thumbDemanded(e.id) }
        try? await Task.sleep(for: .milliseconds(300))
        while s.wallRunning || !s.wallQueue.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
        let loaded = s.preview.thumbs.loadedByRecency.count
        PerfLog.write("drive [縮圖牆]：牆上已有縮圖 \(loaded) 張，照片 \(s.photos.count) 張")
        s.wallStats = (0, 0)
        let t0 = ContinuousClock.now
        await drag(s, "拖滑桿（縮圖牆，對比）") { look, t in look.basic.contrast = 0.6 * t }
        let during = s.wallStats
        let settleStart = ContinuousClock.now
        s.wallStats = (0, 0)
        try? await Task.sleep(for: .milliseconds(50))
        while s.wallRunning || !s.wallQueue.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        let after = s.wallStats
        PerfLog.write(String(format: "drive [縮圖牆]：拖動中（含補完整品質與等待，共 %.2f 秒）畫完 %d 張縮圖、單張平均 %.1f ms；放開後再畫 %d 張、單張平均 %.1f ms、全部補完 %.0f ms",
                             seconds(settleStart - t0), during.count, during.millis / Double(max(during.count, 1)),
                             after.count, after.millis / Double(max(after.count, 1)), seconds(ContinuousClock.now - settleStart) * 1000))
    }

    private static func switchLooks(_ s: EditSession) async {
        let looks = Array(s.library.all.prefix(6))
        for item in looks {
            try? await Task.sleep(for: .seconds(2.5))
            let frames0 = s.renderedFrames
            let cpu0 = PerfLog.cpuSeconds()
            let start = ContinuousClock.now
            s.applyLook(item)
            var firstMain: Double?
            var lastMain = 0.0
            var lastCount = frames0
            var sawBusy = false
            var thumbsDone: Double?
            // 觀察 2 秒：主照片每次更新的時間點、縮圖全部完成的時間點。
            while seconds(ContinuousClock.now - start) < 2 {
                try? await Task.sleep(for: .milliseconds(5))
                let busy = s.wallRunning || !s.wallQueue.isEmpty
                if busy { sawBusy = true }
                if sawBusy && !busy && thumbsDone == nil { thumbsDone = seconds(ContinuousClock.now - start) * 1000 }
                if s.renderedFrames != lastCount {
                    lastCount = s.renderedFrames
                    lastMain = seconds(ContinuousClock.now - start) * 1000
                    if firstMain == nil { firstMain = lastMain }
                }
            }
            let cpu = PerfLog.cpuSeconds() - cpu0
            PerfLog.write(String(format: "drive [切 Look %@]：主照片更新 %d 次（第一次 %.0f ms、最後一次 %.0f ms），2 秒內 CPU 時間 %.2f 秒，縮圖全部畫完 %@",
                                 item.name, lastCount - frames0, firstMain ?? -1, lastMain, cpu,
                                 thumbsDone.map { String(format: "%.0f ms", $0) } ?? "（2 秒內沒畫完）"))
        }
    }

    private static func seconds(_ d: Duration) -> Double {
        Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
    }
}
