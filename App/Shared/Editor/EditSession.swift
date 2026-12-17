import CoreGraphics
import Foundation
import LooksEngine
import Observation
import SwiftUI

enum Knob { case strength, warmth, brightness }

enum HoldMode {
    case none, noLook, original

    /// 按住 `\`：步驟二看沒套 Look，其他步驟看原圖；加按 ⇧ 一律看原圖。
    static func forBackslash(step: EditStep, shift: Bool) -> HoldMode {
        step == .look && !shift ? .noLook : .original
    }
}

/// 「全部／這張」：目前這次操作改誰。
enum EditScopeMode: Equatable { case all, this }

/// 一次編輯工作階段：照片、編輯狀態、復原、分析與預覽。平台畫面只讀它、呼叫它。
@MainActor
@Observable
final class EditSession {
    let id: UUID
    private(set) var photos: [PhotoEntry]
    private(set) var state = EditState()
    var step: EditStep = .correction { didSet { if step != oldValue { stepChanged() } } }
    var currentID: UUID? { didSet { if currentID != oldValue { currentChanged(from: oldValue) } } }
    var selection: Set<UUID> = [] {
        didSet {
            guard selection != oldValue else { return }
            // 框出一個子集合就是在指定目標。
            if multiSelected { scope = .this }
            refreshLookModified()
        }
    }
    var reviewed: Set<UUID> = []
    private(set) var representativeIDs: [UUID] = []
    /// 目前這次操作的目標：整批或只有目前這張。換張不會改變它。
    var scope: EditScopeMode = .all { didSet { if scope != oldValue { refreshLookModified(); scheduleRender() } } }
    /// 舊介面相容：等於 `scope == .this`。
    var onlyThisPhoto: Bool {
        get { scope == .this }
        set { scope = newValue ? .this : .all }
    }
    @ObservationIgnored private var reviewTask: Task<Void, Never>?
    /// 「找風格」開著時的狀態；nil 是關著。
    var explorer: StyleExplorerModel?
    /// 「慢慢調」開啟：目前這張一分析好就打開「找風格」。
    @ObservationIgnored var exploreWhenReady = false
    var showWall = false {
        didSet {
            guard showWall != oldValue else { return }
            refreshLookModified()
            // 單張編輯時縮圖只畫小尺寸；回到縮圖牆要用牆的尺寸重畫，不然格子是糊的。
            if showWall { scheduleWall() }
        }
    }
    var holdMode: HoldMode = .none { didSet { if holdMode != oldValue { scheduleRender() } } }
    private(set) var lookModified = false
    /// 目前這張（或目標）實際生效的 Look 是從 Look 庫哪一個起手的。
    var activeSourceID: UUID? {
        if let id = scopeFocusID { return state.lookSourceID(for: id) }
        return state.lookSourceID
    }
    private(set) var batchTargets: BatchTargets?
    private(set) var analysisDone = 0
    private(set) var analysisTotal = 0
    private(set) var revision = 0
    private(set) var history = UndoHistory<EditState>()

    // 工具面板的共用狀態
    var tool: EditTool? { didSet { if tool != oldValue { toolChanged() } } }
    var mixerBand: ColorBand = .red
    var wheelZone = 1
    var maskKind: MaskKind = .subject
    var probeX: Double?
    /// 游標下的色帶（混色工具開著時）。
    var hoverBand: ColorBand?
    var basicPage = 0

    let library: LookLibrary
    let preview = PreviewState()
    let canvasState = PhotoCanvasState()
    var export: ExportJob?
    /// 使用者指定過的存檔資料夾（Mac「存檔到指定資料夾」）。nil 時存到各自原資料夾旁的 `Looks`。
    var exportDirectory: URL?
    var store: SessionStore?

    @ObservationIgnored var analysisTask: Task<Void, Never>?
    @ObservationIgnored var renderTask: Task<Void, Never>?
    @ObservationIgnored var auxTask: Task<Void, Never>?
    @ObservationIgnored var saveTask: Task<Void, Never>?
    @ObservationIgnored var pulseTask: Task<Void, Never>?
    @ObservationIgnored var clipTask: Task<Void, Never>?
    @ObservationIgnored var areaTask: Task<Void, Never>?
    /// 拖動開始時的過曝／死黑比例；放開後比對，多出來才提示。
    @ObservationIgnored var clipBefore: Double?
    @ObservationIgnored var clipCheckPending = false
    @ObservationIgnored var restored = false
    /// 使用者（或 `-current`）自己換過照片。自動跳到「要看」只在這之前做。
    @ObservationIgnored var userNavigated = false
    @ObservationIgnored var autoNavigating = false
    @ObservationIgnored var didAutoStart = false
    /// 已存完：不再寫入「未完成」，直到使用者又改了東西。
    @ObservationIgnored var exported = false
    @ObservationIgnored var now: () -> Date = { Date() }
    @ObservationIgnored let renderMailbox = RenderMailbox()
    @ObservationIgnored var wallQueue: [WallJob] = []
    @ObservationIgnored var wallRunning = false
    /// 量測用（只在 `-perf-log` 下累計）：縮圖牆／縮圖已畫完的張數與單張渲染毫秒總和。
    @ObservationIgnored var wallStats = (count: 0, millis: 0.0)
    /// 一次拖曳進行中（控制項通報開始到結束）。拖動中預覽用草稿品質。
    @ObservationIgnored var interacting = false
    @ObservationIgnored var lastRequestWasDraft = false
    @ObservationIgnored var settleTask: Task<Void, Never>?
    @ObservationIgnored var renderCaches: [(id: UUID, cache: RenderCache, overlay: RenderCache)] = []
    @ObservationIgnored var proxyLoading: Set<UUID> = []
    @ObservationIgnored var demandedThumbs: Set<UUID> = []
    @ObservationIgnored var demandTask: Task<Void, Never>?
    @ObservationIgnored var wallThrottleTask: Task<Void, Never>?
    @ObservationIgnored var lastWallRun = ContinuousClock.now
    @ObservationIgnored let meter = FrameMeter()
    /// 完成的預覽更新次數（量測用）。
    @ObservationIgnored var renderedFrames = 0

    init(urls: [URL], library: LookLibrary, id: UUID = UUID(), entries: [PhotoEntry]? = nil) {
        self.id = id
        self.library = library
        photos = entries ?? urls.map { PhotoEntry(url: $0) }
        currentID = photos.first?.id
        selection = currentID.map { [$0] } ?? []
        analysisTotal = photos.count
        userNavigated = false   // 上面指定 currentID 會觸發 didSet
        preview.thumbs.onDemand = { [weak self] id in self?.thumbDemanded(id) }
    }

    // MARK: 查詢

    var isBatch: Bool { photos.count > 1 }
    var current: PhotoEntry? { entry(currentID) }

    func entry(_ id: UUID?) -> PhotoEntry? {
        guard let id else { return nil }
        return photos.first { $0.id == id }
    }

    func correction(_ id: UUID) -> Correction { state.corrections[id] ?? .neutral }

    func isEdited(_ id: UUID) -> Bool { state.hasDelta(id) }

    /// 目前編輯的對象；nil 表示整批。
    var targetIDs: Set<UUID>? {
        guard scope == .this, isBatch, let c = currentID else { return nil }
        return multiSelected ? selection : [c]
    }

    /// 縮圖牆裡框了不只一張。
    var multiSelected: Bool { showWall && selection.count > 1 }

    /// 面板顯示哪一張的數值：目標裡的目前張，沒有就任一張。整批時是 nil（顯示整批共用值）。
    var scopeFocusID: UUID? {
        guard let ids = targetIDs else { return nil }
        if let c = currentID, ids.contains(c) { return c }
        return ids.sorted { $0.uuidString < $1.uuidString }.first
    }

    /// 「清除」要清誰：目前的目標；整批範圍時是目前這張。
    var editTargets: Set<UUID> { targetIDs ?? Set([currentID].compactMap { $0 }) }

    /// 目標裡有沒有跟整批不同的。
    var hasEditedTarget: Bool { editTargets.contains { state.hasDelta($0) } }

    var analysisProgress: Double {
        analysisTotal == 0 ? 1 : Double(analysisDone) / Double(analysisTotal)
    }

    var readyPhotos: [PhotoEntry] { photos.filter { $0.status == .ready } }

    // MARK: 排序與分段

    struct Section: Identifiable {
        var id: String
        var title: String
        var symbol: String
        var groupIndex: Int?
        var photos: [PhotoEntry]
        /// 同名分組用來分辨彼此的字樣（拍攝時間範圍）；沒有時間資料或名字不重複時為 nil。
        var detail: String? = nil
    }

    /// 沒把握的排最前，其餘依分組。
    var sections: [Section] {
        let review = photos.filter { $0.needsReview }
        let reviewIDs = Set(review.map(\.id))
        var out: [Section] = []
        if !review.isEmpty {
            out.append(Section(id: "review", title: "要看", symbol: "eye", groupIndex: nil, photos: review))
        }
        var placed = reviewIDs
        let labelCounts = Dictionary(grouping: state.groups.map(\.label), by: { $0 }).mapValues(\.count)
        var seen: [String: Int] = [:]
        for (i, g) in state.groups.enumerated() {
            // 同名的分組加序號，分得出誰是誰。
            seen[g.label, default: 0] += 1
            let title = (labelCounts[g.label] ?? 1) > 1 ? "\(g.label) \(seen[g.label]!)" : g.label
            let members = g.photoIDs.compactMap { id in photos.first { $0.id == id } }.filter { !reviewIDs.contains($0.id) }
            placed.formUnion(members.map(\.id))
            if !members.isEmpty {
                let detail = (labelCounts[g.label] ?? 1) > 1 ? Self.timeRange(members.compactMap { $0.analysis?.features.time }) : nil
                out.append(Section(id: "group\(i)", title: title, symbol: g.symbol, groupIndex: i, photos: members, detail: detail))
            }
        }
        let rest = photos.filter { !placed.contains($0.id) }
        if !rest.isEmpty {
            let title = out.isEmpty ? "全部" : "其他"
            out.append(Section(id: "rest", title: title, symbol: "photo", groupIndex: nil, photos: rest))
        }
        return out
    }

    /// 一組照片的拍攝時間範圍：「14:05」或「14:05–15:20」，跨日加月/日。沒有時間回傳 nil。
    static func timeRange(_ times: [TimeInterval], timeZone: TimeZone = .current) -> String? {
        guard let lo = times.min(), let hi = times.max() else { return nil }
        let clock = DateFormatter()
        clock.timeZone = timeZone; clock.dateFormat = "HH:mm"
        let dated = DateFormatter()
        dated.timeZone = timeZone; dated.dateFormat = "M/d HH:mm"
        let a = Date(timeIntervalSince1970: lo), b = Date(timeIntervalSince1970: hi)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        if !cal.isDate(a, inSameDayAs: b) { return dated.string(from: a) + "–" + dated.string(from: b) }
        let start = clock.string(from: a), end = clock.string(from: b)
        return start == end ? start : start + "–" + end
    }

    var orderedPhotos: [PhotoEntry] { sections.flatMap(\.photos) }

    func move(by offset: Int) {
        let list = orderedPhotos
        guard !list.isEmpty else { return }
        let i = list.firstIndex { $0.id == currentID } ?? 0
        select(list[(i + offset + list.count) % list.count].id)
    }

    func select(_ id: UUID) {
        selection = [id]
        currentID = id
    }

    // MARK: 編輯與復原

    /// 所有狀態改動都從這裡走。同一個 key 的連續改動合併成一步。
    func edit(_ key: String? = nil, _ body: (inout EditState) -> Void) {
        var next = state
        body(&next)
        guard next != state else { return }
        exported = false
        history.record(before: state, key: key, now: now())
        state = next
        touch(interactive: true)
    }

    func endEditing() { history.endCoalescing() }

    /// 控制項的拖曳開始（true）與結束（false）。一次拖曳是一個復原步驟。
    func editingChanged(_ on: Bool) {
        if on { history.beginGesture() } else { history.endCoalescing() }
        interacting = on
        guard !on else { dragBegan(); return }
        settleTask?.cancel()
        // 拖動中畫的是草稿品質：放開後補完整品質與全部縮圖，過曝檢查等完整品質那張。
        if lastRequestWasDraft {
            clipCheckPending = true
            scheduleRender()
        } else {
            checkClippingAfterDrag()
            scheduleWall()
        }
    }

    func undo() {
        guard let prev = history.undo(current: state) else { return }
        state = prev
        touch()
    }

    func redo() {
        guard let next = history.redo(current: state) else { return }
        state = next
        touch()
    }

    /// 不進復原堆疊的狀態寫入（分析結果、恢復工作階段）。
    /// `affecting`：這次寫入只影響某一張。不是目前這張就不必重畫主照片。
    func replaceState(affecting id: UUID? = nil, _ body: (inout EditState) -> Void) {
        body(&state)
        touch(affecting: id)
    }

    func touch(interactive: Bool = false, affecting id: UUID? = nil) {
        revision += 1
        refreshLookModified()
        if id == nil || id == currentID { scheduleRender() } else { scheduleWall() }
        scheduleSave()
    }

    func refreshLookModified() {
        let look = activeLook
        let modified: Bool
        if let item = library.item(activeSourceID) { modified = !look.sameContent(as: item.look) } else { modified = !look.isIdentity }
        if modified != lookModified { lookModified = modified }
    }

    // MARK: 校正

    func bindCorrection(_ kp: WritableKeyPath<Correction, Double>, scale: Double, id: UUID,
                        key: String) -> Binding<Double> {
        Binding(
            get: { self.correction(id)[keyPath: kp] * scale },
            set: { v in self.edit("c.\(id).\(key)") { $0.corrections[id, default: .neutral][keyPath: kp] = v / scale } })
    }

    func isEnabled(_ item: CorrectionItem, _ id: UUID) -> Bool {
        let c = correction(id)
        switch item {
        case .whiteBalance: return c.whiteBalance.isEnabled
        case .exposure: return c.exposure.isEnabled
        case .rescue: return c.foregroundRescue.isEnabled
        }
    }

    func setEnabled(_ item: CorrectionItem, _ on: Bool, id: UUID) {
        edit { s in
            switch item {
            case .whiteBalance: s.corrections[id, default: .neutral].whiteBalance.isEnabled = on
            case .exposure:
                s.corrections[id, default: .neutral].exposure.isEnabled = on
                s.corrections[id, default: .neutral].blackPoint.isEnabled = on
                s.corrections[id, default: .neutral].whitePoint.isEnabled = on
                s.corrections[id, default: .neutral].tone.isEnabled = on
            case .rescue: s.corrections[id, default: .neutral].foregroundRescue.isEnabled = on
            }
        }
    }

    func resetCorrection(_ id: UUID) {
        guard let e = entry(id) else { return }
        edit { $0.corrections[id] = e.auto }
    }

    func markReviewed(_ id: UUID) { reviewed.insert(id) }

    // MARK: Look

    /// 整批範圍：換整批的 Look。單張範圍：只換這張，並且這張從此脫離整批 Look，直到清除。
    func applyLook(_ item: LookItem?) {
        let ids = targetIDs
        edit { s in
            guard let ids else {
                s.look = item?.look ?? .neutral
                s.lookSourceID = item?.id
                return
            }
            for id in ids {
                s.overrides[id] = LookOverride(whole: item?.look ?? .neutral, wholeSourceID: item?.id)
            }
        }
        endEditing()
    }

    /// 目標的 Look 剛存進 Look 庫：把它設成目標的 Look 與來源。
    func adoptSaved(_ look: Look) {
        let ids = targetIDs
        edit { s in
            guard let ids else { s.look = look; s.lookSourceID = look.id; return }
            for id in ids { s.overrides[id] = LookOverride(whole: look, wholeSourceID: look.id) }
        }
        endEditing()
    }

    /// 面板正在編輯的 Look：整批時是共用 Look；單張時是該張實際生效的 Look。
    var activeLook: Look {
        if let id = scopeFocusID { return state.look(for: id) }
        return state.look
    }

    func bindLook<T>(_ kp: WritableKeyPath<Look, T>, key: String) -> Binding<T> {
        Binding(get: { self.activeLook[keyPath: kp] },
                set: { v in self.editLook(key) { $0[keyPath: kp] = v } })
    }

    func bindLook(_ kp: WritableKeyPath<Look, Double>, scale: Double, key: String) -> Binding<Double> {
        Binding(get: { self.activeLook[keyPath: kp] * scale },
                set: { v in self.editLook(key) { $0[keyPath: kp] = v / scale } })
    }

    func editLook(_ key: String?, _ body: @escaping (inout Look) -> Void) {
        let ids = targetIDs
        edit(key) { s in
            guard let ids else { body(&s.look); return }
            for id in ids {
                var look = s.look(for: id)
                body(&look)
                let o = LookOverride.make(effective: look, batch: s.look, keeping: s.overrides[id])
                s.overrides[id] = o.isEmpty ? nil : o
            }
        }
    }

    // MARK: 旋鈕

    var knobsEnabled: Bool { activeSourceID != nil || !activeLook.isIdentity }

    func knob(_ k: Knob) -> Double {
        let a: LookApplication
        if let id = scopeFocusID { a = state.effectiveApplication(for: id) } else { a = state.application }
        switch k {
        case .strength: return a.strength * 100
        case .warmth: return a.warmth * 100
        case .brightness: return a.brightness * 100
        }
    }

    func setKnob(_ k: Knob, _ ui: Double) {
        let v = ui / 100
        let ids = targetIDs
        edit("knob.\(k)") { s in
            guard let ids else {
                switch k {
                case .strength: s.application.strength = min(max(v, 0), 1)
                case .warmth: s.application.warmth = min(max(v, -1), 1)
                case .brightness: s.application.brightness = min(max(v, -1), 1)
                }
                return
            }
            for id in ids {
                let base = s.application(for: id)
                var d = s.deltas[id] ?? PhotoDelta()
                switch k {
                case .strength: d.application.strength = min(max(v, 0), 1) - base.strength
                case .warmth: d.application.warmth = min(max(v, -1), 1) - base.warmth
                case .brightness: d.application.brightness = min(max(v, -1), 1) - base.brightness
                }
                s.deltas[id] = d.isEmpty ? nil : d
            }
        }
    }

    func knobBinding(_ k: Knob) -> Binding<Double> {
        Binding(get: { self.knob(k) }, set: { self.setKnob(k, $0) })
    }

    func setGroupStrength(_ index: Int, _ value: Double) {
        edit("group.\(index)") { s in
            guard s.groups.indices.contains(index) else { return }
            s.groups[index].strengthScale = min(max(value, 0), 1)
        }
    }

    func groupStrengthBinding(_ index: Int) -> Binding<Double> {
        Binding(get: { (self.state.groups.indices.contains(index) ? self.state.groups[index].strengthScale : 1) * 100 },
                set: { self.setGroupStrength(index, $0 / 100) })
    }

    func clearDelta(_ ids: Set<UUID>) {
        edit { s in for id in ids { s.deltas[id] = nil; s.overrides[id] = nil } }
        endEditing()
    }

    /// 加照片進這一批。已有的不重複加；分組重算，其餘（校正、Look、單張例外）保留。
    func addPhotos(_ urls: [URL]) {
        var known = Set(photos.map(\.url))
        let fresh = urls.filter { known.insert($0).inserted }.map { PhotoEntry(url: $0) }
        guard !fresh.isEmpty else { return }
        photos.append(contentsOf: fresh)
        replaceState { $0.groups = [] }
        analysisTask = nil
        startAnalysis()
    }

    func removePhotos(_ ids: Set<UUID>) {
        guard photos.count - ids.count >= 1 else { return }
        photos.removeAll { ids.contains($0.id) }
        for id in ids { ImageCache.shared.remove(id) }
        replaceState { s in
            for id in ids { s.corrections[id] = nil; s.deltas[id] = nil; s.overrides[id] = nil }
            for i in s.groups.indices { s.groups[i].photoIDs.removeAll { ids.contains($0) } }
            s.groups.removeAll { $0.photoIDs.isEmpty }
        }
        representativeIDs.removeAll { ids.contains($0) }
        selection.subtract(ids)
        if let c = currentID, ids.contains(c) { select(photos[0].id) }
        history.reset()
    }

    // MARK: 切換

    private func stepChanged() {
        if step != .look { tool = nil }
        if step == .export { showWall = false }
        scheduleRender()
        scheduleSave()
    }

    private func currentChanged(from old: UUID?) {
        if !autoNavigating { userNavigated = true }
        markReviewedAfterDwell()
        refreshLookModified()
        probeX = nil
        canvasState.scale = 1
        canvasState.offset = .zero
        prefetchNeighbors()
        scheduleRender()
        scheduleSave()
    }

    /// 步驟一停在同一張超過 1.2 秒才算「看過」；快速翻過去不算。
    private func markReviewedAfterDwell() {
        reviewTask?.cancel()
        guard step == .correction, let id = currentID else { return }
        reviewTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled, let self, self.step == .correction, self.currentID == id else { return }
            self.reviewed.insert(id)
        }
    }

    private func toolChanged() {
        scheduleAux()
        scheduleRender()
    }

    func setRepresentatives(_ ids: [UUID]) { representativeIDs = ids }
    func setBatchTargets(_ t: BatchTargets?) { batchTargets = t }
    func setAnalysisProgress(done: Int, total: Int) { analysisDone = done; analysisTotal = total }
}
