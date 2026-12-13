import Foundation

/// App 內建的 6 個 Look。資料在 `Resources/BuiltinLooks/*.look`，依檔名排序（乾淨第一）。
/// 每個 Look 的 `id` 寫死在檔案裡，不可更改（使用者的庫與批次工作階段用它指認內建 Look）。
public enum BuiltinLooks {
    public static let all: [Look] = load()

    public static func look(id: UUID) -> Look? { all.first { $0.id == id } }

    private static func load() -> [Look] {
        guard let dir = Bundle.module.url(forResource: "BuiltinLooks", withExtension: nil),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { preconditionFailure("找不到內建 Look 資源") }
        return files
            .filter { $0.pathExtension == LookFile.fileExtension }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { url in
                do { return try LookFile.read(url) } catch { preconditionFailure("內建 Look 損壞：\(url.lastPathComponent)") }
            }
    }
}
