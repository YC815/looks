import SwiftUI
import LooksEngine

/// 第一段（每張各自）的光線與遮罩。不管「全部｜這張」選哪個，都只改目前這張（縮圖牆框選多張時改選取的那幾張）；
/// 換 Look、把 Look 套到別張都不會帶走它們。
struct PhotoMasks { var masks: [MaskAdjustment] }

extension EditSession {
    /// 光線與遮罩改誰：框選多張時是選取的那幾張，否則是目前這張。
    var photoTargets: Set<UUID> {
        multiSelected ? selection : Set([currentID].compactMap { $0 })
    }

    /// 目前這張的光線與遮罩所在（第一段）。
    var photoCorrection: Correction { currentID.map(correction) ?? .neutral }

    var photoMasks: [MaskAdjustment] { photoCorrection.masks }

    func editMasks(_ key: String?, _ body: @escaping (inout PhotoMasks) -> Void) {
        let ids = photoTargets
        edit(key) { s in
            for id in ids {
                var holder = PhotoMasks(masks: s.corrections[id, default: .neutral].masks)
                body(&holder)
                s.corrections[id, default: .neutral].masks = holder.masks
            }
        }
    }

    /// 這張的光線滑桿。拖動時順便打開對應的校正步驟（在校正畫面關掉過也一樣），否則拖了沒反應。
    func bindPhoto(_ kp: WritableKeyPath<Correction, Double>, scale: Double, key: String) -> Binding<Double> {
        Binding(
            get: { self.photoCorrection[keyPath: kp] * scale },
            set: { v in
                let ids = self.photoTargets
                self.edit("photo.\(key)") { s in
                    for id in ids {
                        var c = s.corrections[id, default: .neutral]
                        c[keyPath: kp] = v / scale
                        if kp == \Correction.exposure.value { c.exposure.isEnabled = true } else { c.tone.isEnabled = true }
                        s.corrections[id] = c
                    }
                }
            })
    }

    /// 目前這張 app 自動給的第一段（還沒分析完是中性）。
    var photoAuto: Correction {
        currentID.flatMap { id in photos.first { $0.id == id }?.analysis?.correction } ?? .neutral
    }

    /// 這張的光線有沒有動過（相對 app 自動給的值）。
    var photoLightModified: Bool {
        let c = photoCorrection, auto = photoAuto
        return c.exposure.value != auto.exposure.value || c.tone.value != auto.tone.value
    }
}
