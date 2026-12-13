import Foundation
import LooksEngine
import Observation

@MainActor
@Observable
final class AppModel {
    var looks: [Look] = ["清晨騎行", "夜騎", "逆光暖調", "冷灰街拍", "海岸藍", "復古底片"].map { Look(name: $0) }
    var selectedLookID: Look.ID?
    var photoNames: [String] = (1...12).map { "照片 \($0)" }
    var selectedPhoto: String?
}
