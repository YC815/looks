import Foundation
let perfLog = ProcessInfo.processInfo.arguments.contains("-perf")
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

    func scheduleRender() {
        scheduleWall()
        scheduleAux()
        guard let e = current, let proxy = e.proxy else { return }
        let req = RenderRequest(
            photoID: e.id, proxy: proxy, masks: e.analysis?.masks ?? .none, params: params(for: e.id),
            wantOriginal: step == .correction || holdMode == .original,
            wantNoLook: holdMode == .noLook,
            overlay: overlayKind)
        renderPending = req
        guard !renderRunning else { return }
        renderRunning = true
        renderTask = Task.detached(priority: .userInitiated) { [weak self] in
            while let req = await self?.takeRender() {
                let result = PreviewRenderer.run(req)
                await self?.finishRender(result)
            }
        }
    }

    func takeRender() -> RenderRequest? {
        if let r = renderPending { renderPending = nil; return r }
        renderRunning = false
        return nil
    }

    func finishRender(_ r: RenderResult) {
        guard r.photoID == currentID else { return }
        preview.photoID = r.photoID
        if let image = r.image { preview.image = image }
        if let original = r.original { preview.original = original; preview.originalPhotoID = r.photoID }
        preview.noLook = holdMode == .noLook ? r.noLook : nil
        preview.overlay = r.overlay
        preview.millis = r.millis
        if perfLog { FileHandle.standardError.write(Data(String(format: "render %.0f ms\n", r.millis).utf8)) }
    }

    // MARK: 縮圖（左欄、縮圖牆、Look 列）

    func scheduleWall() {
        let single = !showWall
        let delay: Duration = single ? .milliseconds(250) : .zero
        auxTask?.cancel()
        auxTask = Task { [weak self] in
            if single { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            self?.enqueueThumbs()
        }
    }

    private func enqueueThumbs() {
        var jobs: [WallJob] = []
        let order = [currentID].compactMap { entry($0) } + photos.filter { $0.id != currentID }
        for e in order where e.status == .ready {
            guard let input = e.small else { continue }
            jobs.append(WallJob(key: .photo(e.id), input: input, masks: e.analysis?.masks ?? .none,
                                params: params(for: e.id), edge: showWall || step == .export ? 360 : 200))
        }
        jobs += lookStripJobs()
        wallQueue = jobs
        guard !wallRunning else { return }
        wallRunning = true
        Task.detached(priority: .utility) { [weak self] in
            while let job = await self?.takeWallJob() {
                let image = PreviewRenderer.thumbnail(job)
                await self?.finishWall(job.key, image)
            }
        }
    }

    func takeWallJob() -> WallJob? {
        if !wallQueue.isEmpty { return wallQueue.removeFirst() }
        wallRunning = false
        return nil
    }

    func finishWall(_ key: WallJob.Key, _ image: CGImage?) {
        guard let image else { return }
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
        var jobs = [WallJob(key: .look(PreviewState.noLookKey), input: input, masks: masks, params: base, edge: 120)]
        for item in library.all {
            var p = base
            p.look = item.look
            jobs.append(WallJob(key: .look(item.id), input: input, masks: masks, params: p, edge: 120))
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

    /// 改動時短暫顯示過曝與死黑。
    func pulseClipping() {
        guard step == .look else { return }
        preview.clippingVisible = true
        clipTask?.cancel()
        clipTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self?.preview.clippingVisible = false
            self?.scheduleRender()
        }
    }

    /// 混色、色環、遮罩：受影響的區域亮起，放開後 0.8 秒恢復。
    func pulseArea(hold: Duration = .milliseconds(800)) {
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
