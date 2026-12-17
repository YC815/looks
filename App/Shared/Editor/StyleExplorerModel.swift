import CoreGraphics
import CoreImage
import Foundation
import LooksEngine
import Observation

/// 「找風格」：先從八個方向挑一個，再用環形對照（中間是目前的，周圍往兩個軸各偏一步）越挑越細。
/// 只動 Look（顏色風格），不動這張的光線。結束時用「套用」寫回，跟拉滑桿一樣進復原堆疊。
@MainActor
@Observable
final class StyleExplorerModel {
    enum Stage: Equatable { case directions, ring }

    /// 一格：要渲染的向量，與給輔助技術讀的名字。
    struct Cell: Identifiable, Equatable {
        var id: Int
        var vector: StyleVector
        var name: String
        var isCenter: Bool { id == 4 }
    }

    let photoID: UUID
    /// 開始找之前的 Look；所有候選都疊在它上面。
    let base: Look
    private(set) var stage = Stage.directions
    private(set) var vector = StyleVector.zero
    /// 挑過的方向名，沒挑過是 nil。
    private(set) var directionName: String?
    var pair = 0 { didSet { if pair != oldValue { refresh() } } }
    private(set) var scale = 1.0
    private var past: [(StyleVector, Double, Stage, String?)] = []
    private(set) var images: [StyleVector: CGImage] = [:]

    @ObservationIgnored private var renderTask: Task<Void, Never>?
    @ObservationIgnored private let input: CIImage
    @ObservationIgnored private let masks: MaskSet
    @ObservationIgnored private var params: RenderParams

    init(photoID: UUID, base: Look, input: CIImage, masks: MaskSet, params: RenderParams) {
        self.photoID = photoID
        self.base = base
        self.input = RenderEngine.scaled(input, longEdge: 420)
        self.masks = masks
        self.params = params
        refresh()
    }

    var axes: (x: StyleAxis, y: StyleAxis) { StyleExplorer.axisPairs[pair] }
    var canGoBack: Bool { !past.isEmpty }
    var look: Look { StyleExplorer.apply(vector, to: base) }

    /// 3×3：第一輪是八個方向圍著目前的；之後是環形對照。
    var cells: [Cell] {
        switch stage {
        case .directions:
            var d = StyleExplorer.directions.map { (v: $0.vector, name: $0.name) }
            d.insert((.zero, "目前"), at: 4)
            return d.enumerated().map { Cell(id: $0.offset, vector: $0.element.v, name: $0.element.name) }
        case .ring:
            let r = StyleExplorer.ring(around: vector, x: axes.x, y: axes.y, scale: scale)
            return r.joined().enumerated().map { i, v in Cell(id: i, vector: v, name: describe(v)) }
        }
    }

    /// 「往哪邊」：例如「暖、亮」。中心是「目前」。
    func describe(_ v: StyleVector) -> String {
        let c = StyleExplorer.changes(from: vector, to: v)
        guard !c.isEmpty else { return "目前" }
        return c.map { $0.1 > 0 ? $0.0.ends.plus : $0.0.ends.minus }.joined(separator: "、")
    }

    /// 目前的結果動到哪些工具（去重、照順序），挑完打開那些工具就看得到。
    var touchedTools: [String] {
        var out: [String] = []
        for (axis, _) in StyleExplorer.changes(from: .zero, to: vector) where !out.contains(axis.tool) {
            out.append(axis.tool)
        }
        if vector.grain > 0 && !out.contains("質感") { out.append("質感") }
        return out
    }

    func pick(_ cell: Cell) {
        switch stage {
        case .directions:
            past.append((vector, scale, stage, directionName))
            vector = cell.vector
            directionName = cell.isCenter ? nil : cell.name
            stage = .ring
            scale = 0.7
            pair = 0
        case .ring:
            guard !cell.isCenter else { return }
            past.append((vector, scale, stage, directionName))
            vector = cell.vector
            scale = StyleExplorer.nextScale(scale)
        }
        refresh()
    }

    func back() {
        guard let last = past.popLast() else { return }
        (vector, scale, stage, directionName) = last
        refresh()
    }

    func restartDirections() {
        past.append((vector, scale, stage, directionName))
        stage = .directions
        refresh()
    }

    func setPalette(_ p: SplitPalette) {
        guard vector.palette != p else { return }
        vector.palette = p
        if vector.split == 0 { vector.split = 0.3 }
        refresh()
    }

    /// 背景渲染這一輪的九格；已經有的不重畫。
    private func refresh() {
        let todo = cells.map(\.vector).filter { images[$0] == nil }
        guard !todo.isEmpty else { return }
        renderTask?.cancel()
        let input = input, masks = masks, params = params, base = base
        renderTask = Task { [weak self] in
            for v in todo {
                guard !Task.isCancelled else { return }
                var p = params
                p.look = StyleExplorer.apply(v, to: base)
                let job = WallJob(key: .look(PreviewState.noLookKey), input: input, source: nil, masks: masks, params: p, edge: 420)
                let image = await Task.detached(priority: .userInitiated) { PreviewRenderer.thumbnail(job) }.value
                guard let image, let self else { continue }
                self.images[v] = image
            }
        }
    }
}

extension EditSession {
    /// 打開「找風格」：從目前這張、目前的 Look 出發。
    func openExplorer() {
        guard let e = current, let input = e.small else { return }
        let p = params(for: e.id, step: .look)
        explorer = StyleExplorerModel(photoID: e.id, base: activeLook, input: input,
                                      masks: e.analysis?.masks ?? .none, params: p)
    }

    /// 套用找到的風格（照目前的「全部｜這張」範圍），關掉。
    func commitExplorer() {
        guard let x = explorer else { return }
        let look = x.look
        if look != x.base { editLook("style.explore") { $0 = look } }
        endEditing()
        explorer = nil
    }
}
