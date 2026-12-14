import Foundation
import CoreImage
import Foundation
import LooksEngine

extension EditSession {
    // MARK: 參數

    func params(for id: UUID, step s: EditStep? = nil) -> RenderParams {
        let inCorrection = (s ?? step) == .correction
        return RenderParams(correction: correction(id),
                            look: inCorrection ? .neutral : state.look(for: id),
                            application: state.application(for: id),
                            delta: inCorrection ? nil : state.deltas[id])
    }

    /// 目前工具需要的疊層。
    var overlayKind: OverlayKind {
        guard step == .look else { return .none }
        if preview.areaVisible {
            switch tool {
            case .mixer: return .band(mixerBand.rawValue)
            case .wheels: return .zone(wheelZone, activeLook.grading.balance)
            case .masks:
                return activeLook.masks.first { $0.kind == maskKind }.map { .mask($0) } ?? .none
            default: break
            }
        }
        return preview.clippingVisible ? .clipping : .none
    }

    // MARK: 主圖

    /// 這張照片專用的階段快取。只留最近用過的兩張（快取裡有低頻欄位，一份可達數十 MB）。
    func renderCache(for id: UUID) -> (main: RenderCache, overlay: RenderCache) {
        if let i = renderCaches.firstIndex(where: { $0.id == id }) {
            let hit = renderCaches.remove(at: i)
            renderCaches.append(hit)
            return (hit.cache, hit.overlay)
        }
        let made = (id: id, cache: RenderCache(capacity: 20), overlay: RenderCache(capacity: 8))
        renderCaches.append(made)
        if renderCaches.count > 2 { renderCaches.removeFirst() }
        return (made.cache, made.overlay)
    }

    /// `exact` 為 true 時一定出完整品質（放開手後補回）。
    func scheduleRender(exact: Bool = false) {
        scheduleWall()
        scheduleAux()
        guard let e = current else { return }
        guard let proxy = e.proxy else { loadProxy(of: e); return }
        let draft = interacting && !exact
        lastRequestWasDraft = draft
        let alreadyHaveOriginal = preview.originalPhotoID == e.id && preview.original != nil
        let caches = renderCache(for: e.id)
        let req = RenderRequest(
            photoID: e.id, proxy: proxy, masks: e.analysis?.masks ?? .none, params: params(for: e.id),
            wantOriginal: (step != .export || holdMode == .original) && !alreadyHaveOriginal,   // 步驟二先備好，⇧\ 一按就有
            wantNoLook: holdMode == .noLook,
            overlay: overlayKind, draft: draft, cache: caches.main, overlayCache: caches.overlay)
        if draft { scheduleSettle() }
        guard renderMailbox.submit(req) else { return }
        let mailbox = renderMailbox
        renderTask = Task.detached(priority: .userInitiated) { [weak self] in
            // 每幀一個自動釋放池：長迴圈不排空的話，每幀的 CIImage、查色表資料會一直堆到整個迴圈結束。
            while let req = mailbox.take() {
                let result = autoreleasepool { PreviewRenderer.run(req) }
                // 不等主執行緒：結果放進信箱，排一次取件就繼續算下一幀。
                if mailbox.publish(result) { Task { @MainActor in self?.drainRenderResult() } }
            }
        }
    }

    private func drainRenderResult() {
        if let r = renderMailbox.drain() { finishRender(r) }
    }

    /// 拖動中最後一幀是草稿品質：停手 0.3 秒（控制項沒通報結束時的保險）就補完整品質。
    private func scheduleSettle() {
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, self.lastRequestWasDraft else { return }
            self.scheduleRender(exact: true)
        }
    }

    /// 預覽圖不在快取裡（照片多時只保留目前附近的幾張）：背景解碼，好了再渲染。
    private func loadProxy(of e: PhotoEntry) {
        let id = e.id, url = e.url
        guard e.status == .ready, proxyLoading.insert(id).inserted else { return }
        Task.detached(priority: .userInitiated) { [weak self] in
            _ = ImageCache.shared.proxy(id: id, url: url)
            await self?.proxyLoaded(id)
        }
    }

    private func proxyLoaded(_ id: UUID) {
        proxyLoading.remove(id)
        if currentID == id { scheduleRender() }
    }

    /// 目前這張前後各三張的預覽圖先解碼，連按方向鍵時不必等。
    func prefetchNeighbors() {
        let list = orderedPhotos
        guard let i = list.firstIndex(where: { $0.id == currentID }) else { return }
        let window: ArraySlice<PhotoEntry> = list[max(0, i - 3)...min(list.count - 1, i + 3)]
        var work: [(UUID, URL)] = []
        for e in window where e.status == .ready && e.proxy == nil { work.append((e.id, e.url)) }
        guard !work.isEmpty else { return }
        Task.detached(priority: .utility) {
            for (id, url) in work { _ = ImageCache.shared.proxy(id: id, url: url) }
        }
    }

    func finishRender(_ r: RenderResult) {
        guard r.photoID == currentID else { return }
        preview.photoID = r.photoID
        if let image = r.image { preview.image = image }
        if let original = r.original { preview.original = original; preview.originalPhotoID = r.photoID }
        let noLook = holdMode == .noLook ? r.noLook : nil
        if preview.noLook !== noLook { preview.noLook = noLook }
        let overlay = overlayKind == .none ? nil : r.overlay
        if preview.overlay !== overlay { preview.overlay = overlay }
        if clipCheckPending, !r.draft, r.image != nil {
            clipCheckPending = false
            checkClippingAfterDrag()
        }
        meter.record(build: r.buildMillis, cg: r.cgMillis, total: r.millis)
        if PerfLog.verbose {
            PerfLog.write(String(format: "frame: %.0f ms draft=%@ overlay=%@ original=%@", r.millis,
                                 "\(r.draft)", "\(r.overlay != nil)", "\(r.original != nil)"))
        }
        renderedFrames += 1
    }

    // MARK: 縮圖（左欄、縮圖牆、Look 列）

    /// 單張編輯：停手 250 毫秒才重畫縮圖；縮圖牆：拖動中每 150 毫秒最多一次，不等到放開。
    func scheduleWall() {
        let wallDrag = showWall && interacting
        let now = ContinuousClock.now
        var delay: Duration = showWall ? .zero : .milliseconds(250)
        if wallDrag {
            let due = lastWallRun + .milliseconds(150)
            delay = due > now ? due - now : .zero
            guard wallThrottleTask == nil else { return }
            wallThrottleTask = Task { [weak self] in
                if delay > .zero { try? await Task.sleep(for: delay) }
                guard let self else { return }
                self.wallThrottleTask = nil
                self.lastWallRun = ContinuousClock.now
                self.enqueueThumbs()
            }
            return
        }
        auxTask?.cancel()
        auxTask = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            self?.enqueueThumbs()
        }
    }

    /// 已有縮圖的照片（最近被畫面讀過的先）重畫；拖動中只畫最近讀過的 24 張，其餘等放開。
    private func enqueueThumbs() {
        var ids = preview.thumbs.loadedByRecency
        if let c = currentID { ids.removeAll { $0 == c }; ids.insert(c, at: 0) }
        if interacting { ids = Array(ids.prefix(24)) }
        let edge: CGFloat = showWall || step == .export ? 360 : 200
        var jobs = ids.compactMap { id in entry(id).flatMap { thumbJob($0, edge: edge) } }
        jobs += lookStripJobs()
        pushWall(jobs, front: false, replacing: true)
    }

    private func thumbJob(_ e: PhotoEntry, edge: CGFloat) -> WallJob? {
        guard e.status == .ready else { return nil }
        return WallJob(key: .photo(e.id), input: nil, source: (e.id, e.url), masks: e.analysis?.masks ?? .none,
                       params: params(for: e.id), edge: edge)
    }

    /// 畫面讀了還沒有圖的縮圖：排到最前面。
    func thumbDemanded(_ id: UUID) {
        demandedThumbs.insert(id)
        guard demandTask == nil else { return }
        demandTask = Task { [weak self] in
            await Task.yield()
            guard let self else { return }
            self.demandTask = nil
            let edge: CGFloat = self.showWall || self.step == .export ? 360 : 200
            let ids = self.demandedThumbs
            self.demandedThumbs = []
            let jobs = ids.compactMap { id in self.entry(id).flatMap { self.thumbJob($0, edge: edge) } }
            // 還沒分析好的留著，分析好時畫面會再讀一次。
            self.pushWall(jobs, front: true, replacing: false)
        }
    }

    private func pushWall(_ jobs: [WallJob], front: Bool, replacing: Bool) {
        if replacing {
            // 整批重畫：舊的待辦全部作廢（參數已經變了）。
            wallQueue = jobs
        } else {
            let keys = Set(jobs.map(\.key))
            wallQueue.removeAll { keys.contains($0.key) }
            wallQueue = front ? jobs + wallQueue : wallQueue + jobs
        }
        guard !wallRunning else { return }
        wallRunning = true
        Task.detached(priority: .utility) { [weak self] in
            while let job = await self?.takeWallJob() {
                let t0 = PerfLog.enabled ? ContinuousClock.now : nil
                let image = autoreleasepool { PreviewRenderer.thumbnail(job) }
                let ms = t0.map { Double((ContinuousClock.now - $0).components.attoseconds) / 1e15 } ?? 0
                await self?.finishWall(job.key, image, millis: ms)
            }
        }
    }

    func takeWallJob() -> WallJob? {
        if !wallQueue.isEmpty { return wallQueue.removeFirst() }
        wallRunning = false
        return nil
    }

    func finishWall(_ key: WallJob.Key, _ image: CGImage?, millis: Double = 0) {
        guard let image else { return }
        if PerfLog.enabled { wallStats.count += 1; wallStats.millis += millis }
        switch key {
        case .photo(let id): preview.thumbs[id] = image
        case .look(let id): preview.lookThumbs[id] = image
        }
    }

    /// 目前這張套上每個 Look 的縮圖。照片或校正沒變就不重算。
    private func lookStripJobs() -> [WallJob] {
        guard step == .look, let e = current, let input = e.small else { return [] }
        let key = "\(e.id)|\(correction(e.id))|\(library.all.map(\.id))|\(library.thumbnailRevision)"
        guard key != preview.lookThumbKey else { return [] }
        preview.lookThumbKey = key
        let masks = e.analysis?.masks ?? .none
        let base = RenderParams(correction: correction(e.id), look: .neutral)
        var jobs = [WallJob(key: .look(PreviewState.noLookKey), input: input, source: nil, masks: masks, params: base, edge: 120)]
        for item in library.all {
            var p = base
            p.look = item.look
            jobs.append(WallJob(key: .look(item.id), input: input, source: nil, masks: masks, params: p, edge: 120))
        }
        return jobs
    }

    func invalidateLookThumbs() {
        preview.lookThumbKey = ""
        scheduleWall()
    }

    // MARK: 曲線與色環的輔助資料

    func scheduleAux() {
        guard step == .look, let e = current, let proxy = e.proxy else { return }
        let tool = tool
        guard tool == .curves || tool == .wheels else { return }
        let p = params(for: e.id)
        let masks = e.analysis?.masks ?? .none
        let id = e.id
        pulseTask?.cancel()
        pulseTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            if tool == .curves {
                let h = await Task.detached { PreviewRenderer.histogram(proxy: proxy, masks: masks, params: p) }.value
                if self?.currentID == id { self?.preview.histogram = h }
            } else {
                let s = await Task.detached { PreviewRenderer.wheelSamples(proxy: proxy, masks: masks, params: p) }.value
                if self?.currentID == id { self?.preview.wheelSamples = s }
            }
        }
    }

    // MARK: 警示與範圍疊層
    //
    // 拖動中照片上什麼都不疊：使用者要邊拉邊看結果。
    // 過曝／死黑：放開後，這次拖動多出明顯的純白或純黑才閃一下。
    // 色帶、亮度區間、遮罩範圍：選的時候（點，不是拖）才亮起。

    /// 拖動開始：記下過曝比例，收掉還亮著的疊層。
    func dragBegan() {
        clipCheckPending = false
        clipBefore = step == .look ? preview.image.map(ClippingMeter.fraction) : nil
        clipTask?.cancel()
        areaTask?.cancel()
        guard preview.clippingVisible || preview.areaVisible else { return }
        preview.clippingVisible = false
        preview.areaVisible = false
        preview.overlay = nil
    }

    /// 放開後比對拖動前後的過曝比例。
    func checkClippingAfterDrag() {
        defer { clipBefore = nil }
        guard step == .look, let before = clipBefore, let image = preview.image,
              ClippingMeter.grewEnough(before: before, after: ClippingMeter.fraction(image)) else { return }
        pulseClipping()
    }

    /// 短暫顯示過曝（紅）與死黑（藍）。
    func pulseClipping(hold: Duration = .milliseconds(1200)) {
        guard step == .look else { return }
        preview.clippingVisible = true
        scheduleRender()
        clipTask?.cancel()
        clipTask = Task { [weak self] in
            try? await Task.sleep(for: hold)
            guard !Task.isCancelled else { return }
            guard let self else { return }
            self.preview.clippingVisible = false
            // 照片本身沒變，只是拿掉疊層：不必重畫。
            if self.overlayKind == .none { self.preview.overlay = nil } else { self.scheduleRender() }
        }
    }

    /// 混色、色環、遮罩：受影響的區域亮起，時間到恢復。拖動中不亮。
    func pulseArea(hold: Duration = .milliseconds(800)) {
        guard !interacting else { return }
        preview.areaVisible = true
        scheduleRender()
        areaTask?.cancel()
        areaTask = Task { [weak self] in
            try? await Task.sleep(for: hold)
            guard !Task.isCancelled else { return }
            self?.preview.areaVisible = false
            self?.scheduleRender()
        }
    }
}
