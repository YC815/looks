import Foundation
import LooksEngine

/// 單張照片相對整批 Look 的例外。
/// `whole` 有值：這張換了整個 Look，完全脫離整批 Look，之後整批的改動都不再套到它。
/// 否則每個工具區塊各自可以覆寫；沒覆寫的區塊跟著整批走。
struct LookOverride: Codable, Equatable {
    var whole: Look?
    var wholeSourceID: UUID?
    var basic: BasicAdjustments?
    var curves: Curves?
    var mixer: ColorMixer?
    var grading: ColorGrading?
    var texture: Texture?
    var masks: [MaskAdjustment]?

    var isEmpty: Bool {
        whole == nil && basic == nil && curves == nil && mixer == nil
            && grading == nil && texture == nil && masks == nil
    }

    /// 這張實際生效的 Look。
    func resolve(_ batch: Look) -> Look {
        if let whole { return whole }
        var out = batch
        if let basic { out.basic = basic }
        if let curves { out.curves = curves }
        if let mixer { out.mixer = mixer }
        if let grading { out.grading = grading }
        if let texture { out.texture = texture }
        if let masks { out.masks = masks }
        return out
    }

    /// 由「這張要長成的樣子」反推例外：只記跟整批不同的區塊。
    static func make(effective: Look, batch: Look, keeping old: LookOverride?) -> LookOverride {
        if old?.whole != nil { return LookOverride(whole: effective, wholeSourceID: old?.wholeSourceID) }
        var o = LookOverride()
        if effective.basic != batch.basic { o.basic = effective.basic }
        if effective.curves != batch.curves { o.curves = effective.curves }
        if effective.mixer != batch.mixer { o.mixer = effective.mixer }
        if effective.grading != batch.grading { o.grading = effective.grading }
        if effective.texture != batch.texture { o.texture = effective.texture }
        if effective.masks != batch.masks { o.masks = effective.masks }
        return o
    }
}
