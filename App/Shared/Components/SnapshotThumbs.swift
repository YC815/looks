import SwiftUI
import LooksEngine

/// 「未完成」卡片上的代表縮圖：幾張並排，一眼認得是哪一批。兩個平台共用。
struct SnapshotThumbs: View {
    let snapshot: SessionSnapshot
    var count = 3
    var height: CGFloat = 44
    var radius: CGFloat = 8
    @State private var images: [CGImage] = []

    /// 優先用代表照；沒有就平均取樣。
    static func pickPaths(_ snap: SessionSnapshot, count: Int) -> [String] {
        let byID = Dictionary(snap.photos.map { ($0.id, $0.path) }, uniquingKeysWith: { a, _ in a })
        var paths = snap.representativeIDs.compactMap { byID[$0] }
        if paths.count < count {
            let all = snap.photos.map(\.path)
            let step = max(1, all.count / count)
            for i in stride(from: 0, to: all.count, by: step) where !paths.contains(all[i]) { paths.append(all[i]) }
        }
        return Array(paths.prefix(count))
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                Image(decorative: image, scale: 1).resizable().scaledToFill()
                    .frame(maxWidth: .infinity).frame(height: height).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: radius))
            }
            if images.isEmpty {
                // 原照片已不在（例如放在暫存資料夾被清掉）。
                RoundedRectangle(cornerRadius: radius).fill(.quaternary).frame(height: height)
                    .overlay(Image(systemName: "photo.badge.exclamationmark")
                        .font(.system(size: min(28, height * 0.4))).foregroundStyle(.tertiary))
            }
        }
        .accessibilityHidden(true)
        .task(id: snapshot.id) {
            let paths = Self.pickPaths(snapshot, count: count)
            images = await Task.detached { paths.compactMap { SnapshotThumbCache.image(path: $0) } }.value
        }
    }
}

enum SnapshotThumbCache {
    nonisolated(unsafe) private static let cache = NSCache<NSString, CGImage>()

    static func image(path: String) -> CGImage? {
        if let hit = cache.object(forKey: path as NSString) { return hit }
        guard let image = PhotoLoader.thumbnail(URL(fileURLWithPath: path), edge: 240) else { return nil }
        cache.setObject(image, forKey: path as NSString)
        return image
    }
}

/// 卡片第二行：套了哪個 Look・停在哪一步・多久以前。
@MainActor
enum SnapshotSummary {
    static func detail(_ snap: SessionSnapshot, library: LookLibrary) -> String {
        var parts: [String] = []
        let look = snap.state.look
        if let item = library.item(snap.state.lookSourceID) { parts.append(item.name) }
        else if !look.isIdentity { parts.append(look.name.isEmpty ? "自訂" : look.name) }
        parts.append(snap.step.title)
        parts.append(snap.savedAt.formatted(.relative(presentation: .named).locale(Locale(identifier: "zh-Hant"))))
        return parts.joined(separator: "・")
    }
}
