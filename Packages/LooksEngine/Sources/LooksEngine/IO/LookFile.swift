import Foundation

public enum LookFileError: Error, Equatable {
    /// 檔案由比這個版本更新的 app 寫出。
    case newerSchema(found: Int, supported: Int)
    case notAnObject
}

/// Look <-> JSON，副檔名 `.look`。
/// 檔案含 `schemaVersion`；沒有這個欄位的舊檔視為版本 1。
/// 解碼時缺的欄位一律補中性值，所以舊版 app 寫的檔、之後新增欄位前的檔都讀得進來。
/// 舊檔的光線參數（曝光、亮部、陰影、白、黑）讀進來時換算成亮度曲線。
public enum LookFile {
    public static let fileExtension = "look"
    public static let schemaVersion = 1

    public static func encode(_ look: Look) throws -> Data {
        var object = try jsonObject(of: look)
        object["schemaVersion"] = schemaVersion
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    public static func decode(_ data: Data) throws -> Look {
        guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LookFileError.notAnObject
        }
        let found = (object.removeValue(forKey: "schemaVersion") as? Int) ?? 1
        guard found <= schemaVersion else { throw LookFileError.newerSchema(found: found, supported: schemaVersion) }
        let merged = merge(object, over: try jsonObject(of: Look.neutral))
        // 光線屬於每張照片（第一段）；舊檔裡的光線參數換算成亮度曲線，外觀不變（見 `Look.foldingLight`）。
        return try JSONDecoder().decode(Look.self, from: JSONSerialization.data(withJSONObject: merged)).foldingLight()
    }

    public static func read(_ url: URL) throws -> Look { try decode(Data(contentsOf: url)) }

    public static func write(_ look: Look, to url: URL) throws { try encode(look).write(to: url) }

    private static func jsonObject(of look: Look) throws -> [String: Any] {
        let data = try JSONEncoder().encode(look)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LookFileError.notAnObject
        }
        return object
    }

    /// 以 `base` 為底，逐層用 `overlay` 的值覆蓋；陣列與純量整個取代。
    private static func merge(_ overlay: [String: Any], over base: [String: Any]) -> [String: Any] {
        var result = base
        for (key, value) in overlay {
            if let sub = value as? [String: Any], let baseSub = base[key] as? [String: Any] {
                result[key] = merge(sub, over: baseSub)
            } else {
                result[key] = value
            }
        }
        return result
    }
}
