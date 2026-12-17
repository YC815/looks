import Foundation
import LooksEngine

enum EditStep: String, Codable, CaseIterable, Identifiable {
    case correction, look, export
    var id: String { rawValue }
    var title: String {
        switch self {
        case .correction: "校正"
        case .look: "Look"
        case .export: "存檔"
        }
    }
    var index: Int { Self.allCases.firstIndex(of: self)! }
}

/// 旋鈕（強度、冷暖、明暗）與面板改動的作用對象。
enum EditScope: Equatable {
    case all
    case group(Int)
    case photos(Set<UUID>)
}

/// 會進復原堆疊、會存檔的全部編輯狀態。照片本身（像素、分析結果）不在裡面。
struct EditState: Codable, Equatable {
    var corrections: [UUID: Correction] = [:]
    var deltas: [UUID: PhotoDelta] = [:]
    /// 單張的 Look 例外（整個 Look 或個別工具區塊）。
    var overrides: [UUID: LookOverride] = [:]
    var look: Look = .neutral
    /// `look` 是從 Look 庫的哪一個起手的；nil 表示沒選 Look。
    var lookSourceID: UUID?
    var application = LookApplication()
    var groups: [PhotoGroup] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        corrections = try c.decodeIfPresent([UUID: Correction].self, forKey: .corrections) ?? [:]
        deltas = try c.decodeIfPresent([UUID: PhotoDelta].self, forKey: .deltas) ?? [:]
        overrides = try c.decodeIfPresent([UUID: LookOverride].self, forKey: .overrides) ?? [:]
        look = try c.decodeIfPresent(Look.self, forKey: .look) ?? .neutral
        lookSourceID = try c.decodeIfPresent(UUID.self, forKey: .lookSourceID)
        application = try c.decodeIfPresent(LookApplication.self, forKey: .application) ?? LookApplication()
        groups = try c.decodeIfPresent([PhotoGroup].self, forKey: .groups) ?? []
        migrateLightOutOfLooks()
    }

    /// 舊版把光線（曝光、對比、亮部、陰影、白、黑）與遮罩存在 Look 裡。現在它們屬於每張照片的第一段：
    /// 整批 Look 的光線換算成亮度曲線（外觀不變），遮罩搬到每張；單張例外裡的光線與遮罩搬到那一張。
    mutating func migrateLightOutOfLooks() {
        let batchMasks = look.masks
        look = look.foldingLight()
        look.masks = []
        if !batchMasks.isEmpty {
            for id in corrections.keys { corrections[id]?.masks += batchMasks }
        }
        let light: [(String, WritableKeyPath<Correction, Double>)] = [
            ("basic.exposure", \.exposure.value), ("basic.contrast", \.tone.value.contrast),
            ("basic.highlights", \.tone.value.highlights), ("basic.shadows", \.tone.value.shadows),
            ("basic.whites", \.tone.value.whites), ("basic.blacks", \.tone.value.blacks),
        ]
        for (id, old) in overrides {
            var o = old
            var c = corrections[id] ?? .neutral
            for (name, kp) in light {
                guard let v = o.numbers.removeValue(forKey: name) else { continue }
                c[keyPath: kp] += v
            }
            if let masks = o.masks { c.masks = masks; o.masks = nil }
            if var whole = o.whole {
                if !whole.masks.isEmpty { c.masks = whole.masks; whole.masks = [] }
                o.whole = whole.foldingLight()
            }
            if c != (corrections[id] ?? .neutral) { corrections[id] = c }
            overrides[id] = o.isEmpty ? nil : o
        }
    }
}

extension EditState {
    /// 這張實際生效的 Look（整批 Look 加上單張例外）。
    func look(for id: UUID) -> Look { overrides[id]?.resolve(look) ?? look }

    /// 這張的 Look 是從 Look 庫的哪一個起手的。
    func lookSourceID(for id: UUID) -> UUID? {
        overrides[id]?.whole != nil ? overrides[id]?.wholeSourceID : lookSourceID
    }

    func groupIndex(of id: UUID) -> Int? { groups.firstIndex { $0.photoIDs.contains(id) } }

    func groupScale(of id: UUID) -> Double {
        groupIndex(of: id).map { groups[$0].strengthScale } ?? 1
    }

    /// 整批旋鈕 × 該組強度。單張差異另由 `PhotoDelta` 在管線內相加。
    func application(for id: UUID) -> LookApplication {
        let s = groupScale(of: id)
        return LookApplication(strength: application.strength * s,
                               warmth: application.warmth * s,
                               brightness: application.brightness * s)
    }

    /// 使用者實際看到的旋鈕值：整批 × 組 ＋ 單張差異。
    func effectiveApplication(for id: UUID) -> LookApplication {
        let base = application(for: id)
        let d = deltas[id]?.application ?? LookApplication(strength: 0, warmth: 0, brightness: 0)
        return LookApplication(strength: min(max(base.strength + d.strength, 0), 1),
                               warmth: min(max(base.warmth + d.warmth, -1), 1),
                               brightness: min(max(base.brightness + d.brightness, -1), 1))
    }

    /// Look 庫裡已經沒有的來源（舊版內建、已刪除的 Look）改成「沒有來源」；Look 內容本身留著。
    func droppingUnknownSources(_ exists: (UUID) -> Bool) -> EditState {
        var out = self
        if let id = lookSourceID, !exists(id) { out.lookSourceID = nil }
        for (photo, o) in overrides {
            if let id = o.wholeSourceID, !exists(id) { out.overrides[photo]?.wholeSourceID = nil }
        }
        return out
    }

    /// 這張跟整批有沒有任何差異（旋鈕或 Look）。
    func hasDelta(_ id: UUID) -> Bool { !(deltas[id]?.isEmpty ?? true) || !(overrides[id]?.isEmpty ?? true) }
}

extension Look {
    /// 全部參數中性、沒有底層查色表、沒有遮罩。
    var isIdentity: Bool {
        basic == BasicAdjustments() && curves == Curves() && mixer == ColorMixer()
            && grading == ColorGrading() && texture == Texture() && masks.isEmpty && baseLUT == nil
    }

    /// 內容相同（忽略 id 與名稱）。
    func sameContent(as other: Look) -> Bool {
        var a = self, b = other
        a.id = b.id; a.name = b.name
        return a == b
    }
}

extension Correction {
    /// 這張照片實際有動到的校正項目。
    var touchedItems: [CorrectionItem] {
        var out: [CorrectionItem] = []
        let wb = whiteBalance.value
        if wb.temperature != 0 || wb.tint != 0 { out.append(.whiteBalance) }
        if exposure.value != 0 || blackPoint.value != 0 || whitePoint.value != 0 || !tone.value.isNeutral { out.append(.exposure) }
        if foregroundRescue.value > 0 { out.append(.rescue) }
        return out
    }
}

enum CorrectionItem: String, CaseIterable, Identifiable {
    case whiteBalance, exposure, rescue
    var id: String { rawValue }
    var title: String {
        switch self {
        case .whiteBalance: "白平衡"
        case .exposure: "曝光"
        case .rescue: "救前景"
        }
    }
    var symbol: String {
        switch self {
        case .whiteBalance: "thermometer.medium"
        case .exposure: "sun.max"
        case .rescue: "person.crop.rectangle"
        }
    }
}

extension CorrectionFlag {
    /// 原因標籤，8 字以內。
    var label: String {
        switch self {
        case .backlit: "逆光，已救"
        case .silhouette: "剪影，沒動"
        case .night: "夜景，沒拉亮"
        case .mixedLight: "光源混雜"
        case .largeAdjustment: "改很多"
        case .clipped: "過曝"
        case .noMetadata: "沒資料"
        case .blurry: "模糊"
        }
    }
    var symbol: String {
        switch self {
        case .backlit: "sun.max"
        case .silhouette: "person.fill"
        case .night: "moon"
        case .mixedLight: "lightbulb.2"
        case .largeAdjustment: "plusminus"
        case .clipped: "exclamationmark.triangle"
        case .noMetadata: "questionmark.circle"
        case .blurry: "camera.metering.unknown"
        }
    }
    var isCaution: Bool { self == .clipped || self == .largeAdjustment || self == .blurry }
}

extension PhotoGroup {
    var symbol: String {
        switch label {
        case "夜": "moon"
        case "黃昏": "sunset"
        case "陰影": "cloud"
        case "室內": "lightbulb"
        default: "sun.max"
        }
    }
}

/// 復原堆疊。拖動期間同一個 key 的連續改動合併成一步。
struct UndoHistory<State> {
    private(set) var undoStack: [State] = []
    private(set) var redoStack: [State] = []
    private var lastKey: String?
    private var lastTime = Date.distantPast
    /// 手指（或滑鼠）正按著控制項：同一個 key 不論停多久都併成一步。
    private(set) var gestureOpen = false
    var limit = 100
    var coalesceWindow: TimeInterval = 0.8

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// 在改動之前呼叫。回傳 true 表示新增了一步。
    @discardableResult
    mutating func record(before: State, key: String?, now: Date = Date()) -> Bool {
        defer { lastKey = key; lastTime = now }
        if let key, key == lastKey, gestureOpen || now.timeIntervalSince(lastTime) < coalesceWindow {
            lastTime = now
            return false
        }
        undoStack.append(before)
        if undoStack.count > limit { undoStack.removeFirst(undoStack.count - limit) }
        redoStack.removeAll()
        return true
    }

    /// 拖曳開始：到 `endCoalescing` 之前，同 key 的改動都算同一步（慢速、停頓的拖曳也不會被切開）。
    mutating func beginGesture() { gestureOpen = true }

    mutating func endCoalescing() { lastKey = nil; gestureOpen = false }

    mutating func undo(current: State) -> State? {
        guard let prev = undoStack.popLast() else { return nil }
        redoStack.append(current)
        lastKey = nil
        gestureOpen = false
        return prev
    }

    mutating func redo(current: State) -> State? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        lastKey = nil
        gestureOpen = false
        return next
    }

    mutating func reset() { undoStack = []; redoStack = []; lastKey = nil; gestureOpen = false }
}
