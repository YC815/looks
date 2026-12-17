import Foundation
import LooksEngine

/// 「快速出圖」用的 Look：上次匯出時用的（含沒存成 Look 的調整），沒有就用第一個內建。
enum QuickStart {
    static let lookKey = "quick.lastLook"
    static let sourceKey = "quick.lastLookSource"

    static func remember(look: Look, sourceID: UUID?, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(look) else { return }
        defaults.set(data, forKey: lookKey)
        defaults.set(sourceID?.uuidString, forKey: sourceKey)
    }

    static func last(library: LookLibrary, defaults: UserDefaults = .standard) -> (Look, UUID?) {
        if let data = defaults.data(forKey: lookKey), let look = try? JSONDecoder().decode(Look.self, from: data) {
            return (look.foldingLight(), defaults.string(forKey: sourceKey).flatMap(UUID.init))
        }
        let first = library.builtins.first
        return (first?.look ?? .neutral, first?.id)
    }
}
