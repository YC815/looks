import Foundation
import LooksEngine

/// Look 裡每個數值參數的穩定名字與路徑。單張差異以名字記錄，存檔往返不依賴型別佈局。
enum LookParams {
    typealias Path = WritableKeyPath<Look, Double>

    nonisolated(unsafe) static let numbers: [String: Path] = {
        var out: [String: Path] = [:]
        let basic: [(String, WritableKeyPath<BasicAdjustments, Double>)] = [
            ("exposure", \.exposure), ("contrast", \.contrast), ("highlights", \.highlights), ("shadows", \.shadows),
            ("whites", \.whites), ("blacks", \.blacks), ("temperature", \.temperature), ("tint", \.tint),
            ("vibrance", \.vibrance), ("saturation", \.saturation),
        ]
        for (n, p) in basic { out["basic.\(n)"] = (\Look.basic as WritableKeyPath<Look, BasicAdjustments>).appending(path: p) }
        let bands: [(String, WritableKeyPath<ColorMixer, BandAdjustment>)] = [
            ("red", \.red), ("orange", \.orange), ("yellow", \.yellow), ("green", \.green),
            ("aqua", \.aqua), ("blue", \.blue), ("purple", \.purple), ("magenta", \.magenta),
        ]
        let bandFields: [(String, WritableKeyPath<BandAdjustment, Double>)] = [
            ("hue", \.hue), ("saturation", \.saturation), ("luminance", \.luminance),
        ]
        for (b, bp) in bands {
            for (f, fp) in bandFields { out["mixer.\(b).\(f)"] = (\Look.mixer as WritableKeyPath<Look, ColorMixer>).appending(path: bp).appending(path: fp) }
        }
        let wheels: [(String, WritableKeyPath<ColorGrading, GradingWheel>)] = [
            ("shadows", \.shadows), ("midtones", \.midtones), ("highlights", \.highlights),
        ]
        let wheelFields: [(String, WritableKeyPath<GradingWheel, Double>)] = [
            ("hue", \.hue), ("amount", \.amount), ("luminance", \.luminance),
        ]
        for (w, wp) in wheels {
            for (f, fp) in wheelFields { out["grading.\(w).\(f)"] = (\Look.grading as WritableKeyPath<Look, ColorGrading>).appending(path: wp).appending(path: fp) }
        }
        out["grading.balance"] = \Look.grading.balance
        let texture: [(String, WritableKeyPath<Texture, Double>)] = [
            ("grain", \.grain), ("vignette", \.vignette), ("clarity", \.clarity), ("dehaze", \.dehaze),
        ]
        for (n, p) in texture { out["texture.\(n)"] = (\Look.texture as WritableKeyPath<Look, Texture>).appending(path: p) }
        return out
    }()

    nonisolated(unsafe) static let curves: [String: WritableKeyPath<Look, [CurvePoint]>] = [
        "luma": \.curves.luma, "red": \.curves.red, "green": \.curves.green, "blue": \.curves.blue,
    ]
}

/// 單張照片相對整批 Look 的例外，逐參數記錄。
/// `whole` 有值：這張換了整個 Look，完全脫離整批 Look，之後整批的改動都不再套到它。
/// 否則只記這張動過的參數（數值、單一通道的曲線）；沒記的參數跟著整批走。
/// 遮罩是一組可增減的清單，整組算一個單位。
struct LookOverride: Codable, Equatable {
    var whole: Look?
    var wholeSourceID: UUID?
    var numbers: [String: Double] = [:]
    var curves: [String: [CurvePoint]] = [:]
    var masks: [MaskAdjustment]?

    init(whole: Look? = nil, wholeSourceID: UUID? = nil) {
        self.whole = whole
        self.wholeSourceID = wholeSourceID
    }

    var isEmpty: Bool { whole == nil && numbers.isEmpty && curves.isEmpty && masks == nil }

    /// 這張實際生效的 Look。
    func resolve(_ batch: Look) -> Look {
        if let whole { return whole }
        var out = batch
        for (name, value) in numbers { if let p = LookParams.numbers[name] { out[keyPath: p] = value } }
        for (name, points) in curves { if let p = LookParams.curves[name] { out[keyPath: p] = points } }
        if let masks { out.masks = masks }
        return out
    }

    /// 由「這張要長成的樣子」反推例外：只記跟整批不同的參數。
    static func make(effective: Look, batch: Look, keeping old: LookOverride?) -> LookOverride {
        if old?.whole != nil { return LookOverride(whole: effective, wholeSourceID: old?.wholeSourceID) }
        var o = LookOverride()
        for (name, p) in LookParams.numbers where effective[keyPath: p] != batch[keyPath: p] {
            o.numbers[name] = effective[keyPath: p]
        }
        for (name, p) in LookParams.curves where effective[keyPath: p] != batch[keyPath: p] {
            o.curves[name] = effective[keyPath: p]
        }
        if effective.masks != batch.masks { o.masks = effective.masks }
        return o
    }

    // MARK: 存檔

    private enum CodingKeys: String, CodingKey {
        case whole, wholeSourceID, numbers, curves, masks
        // 舊版以工具區塊為單位的欄位。
        case basic, mixer, grading, texture
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        whole = try c.decodeIfPresent(Look.self, forKey: .whole)
        wholeSourceID = try c.decodeIfPresent(UUID.self, forKey: .wholeSourceID)
        numbers = try c.decodeIfPresent([String: Double].self, forKey: .numbers) ?? [:]
        masks = try c.decodeIfPresent([MaskAdjustment].self, forKey: .masks)
        // 舊版的曲線區塊與逐通道字典形狀相同，直接讀。
        curves = try c.decodeIfPresent([String: [CurvePoint]].self, forKey: .curves) ?? [:]
        // 舊版區塊：整塊展開成逐參數，行為與當時相同。
        var legacy = Look.neutral
        if let v = try c.decodeIfPresent(BasicAdjustments.self, forKey: .basic) { legacy.basic = v }
        if let v = try c.decodeIfPresent(ColorMixer.self, forKey: .mixer) { legacy.mixer = v }
        if let v = try c.decodeIfPresent(ColorGrading.self, forKey: .grading) { legacy.grading = v }
        if let v = try c.decodeIfPresent(Texture.self, forKey: .texture) { legacy.texture = v }
        let blocks = [CodingKeys.basic, .mixer, .grading, .texture].filter { c.contains($0) }.map(\.stringValue)
        for (name, p) in LookParams.numbers where blocks.contains(where: { name.hasPrefix($0 + ".") }) {
            numbers[name] = legacy[keyPath: p]
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(whole, forKey: .whole)
        try c.encodeIfPresent(wholeSourceID, forKey: .wholeSourceID)
        if !numbers.isEmpty { try c.encode(numbers, forKey: .numbers) }
        if !curves.isEmpty { try c.encode(curves, forKey: .curves) }
        try c.encodeIfPresent(masks, forKey: .masks)
    }
}
