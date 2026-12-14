import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Observation
import LooksEngine
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// 預覽工作圖的尺寸：依螢幕像素決定，不固定。
enum PreviewSizing {
    nonisolated(unsafe) private(set) static var edge = 1600
    /// 縮圖工作圖（左欄、縮圖牆、Look 列）的長邊。
    static let thumbSourceEdge = 360

    /// 長邊 = 最大螢幕像素長邊的 0.6，夾在 1280…2048（照片區不會比螢幕大，再大只是多耗記憶體與運算）。
    @MainActor static func configure() {
        #if os(macOS)
        if let space = NSScreen.main?.colorSpace?.cgColorSpace { RenderEngine.displayColorSpace = space }
        let pixels = NSScreen.screens.map { max($0.frame.width, $0.frame.height) * $0.backingScaleFactor }.max() ?? 2667
        #else
        let bounds = UIScreen.main.nativeBounds
        let pixels = max(bounds.width, bounds.height)
        #endif
        edge = min(max(Int(pixels * 0.6), 1280), 2048)
    }
}

/// 工作圖的有上限快取：預覽圖（目前這張附近）與縮圖來源圖。照片數再多，記憶體也只跟上限有關。
/// 被擠掉的圖要用時再從原檔解碼（ImageIO 縮圖，約幾十毫秒）。
final class ImageCache: @unchecked Sendable {
    static let shared = ImageCache()

    static let proxyCapacity = 8
    static let smallCapacity = 160

    private let lock = NSLock()
    private var proxies: [UUID: CIImage] = [:]
    private var proxyOrder: [UUID] = []
    private var smalls: [UUID: CIImage] = [:]
    private var smallOrder: [UUID] = []

    private static func touch(_ id: UUID, _ order: inout [UUID]) {
        if let i = order.lastIndex(of: id) { order.remove(at: i) }
        order.append(id)
    }

    /// 只看快取，不解碼。
    func cachedProxy(_ id: UUID) -> CIImage? {
        lock.withLock {
            guard let image = proxies[id] else { return nil }
            Self.touch(id, &proxyOrder)
            return image
        }
    }

    func store(proxy: CIImage, small: CIImage, id: UUID) {
        lock.withLock {
            proxies[id] = proxy
            Self.touch(id, &proxyOrder)
            while proxyOrder.count > Self.proxyCapacity { proxies[proxyOrder.removeFirst()] = nil }
            smalls[id] = small
            Self.touch(id, &smallOrder)
            while smallOrder.count > Self.smallCapacity { smalls[smallOrder.removeFirst()] = nil }
        }
    }

    /// 取預覽圖；不在快取裡就從原檔解碼（同步，請在背景執行緒呼叫）。
    func proxy(id: UUID, url: URL) -> CIImage? {
        if let hit = cachedProxy(id) { return hit }
        guard let cg = PhotoLoader.thumbnail(url, edge: PreviewSizing.edge) else { return nil }
        let image = CIImage(cgImage: cg)
        lock.withLock {
            proxies[id] = image
            Self.touch(id, &proxyOrder)
            while proxyOrder.count > Self.proxyCapacity { proxies[proxyOrder.removeFirst()] = nil }
        }
        return image
    }

    /// 取縮圖來源圖；不在快取裡就從原檔解碼。
    func small(id: UUID, url: URL) -> CIImage? {
        let hit: CIImage? = lock.withLock {
            guard let image = smalls[id] else { return nil }
            Self.touch(id, &smallOrder)
            return image
        }
        if let hit { return hit }
        guard let cg = PhotoLoader.thumbnail(url, edge: PreviewSizing.thumbSourceEdge) else { return nil }
        let image = CIImage(cgImage: cg)
        lock.withLock {
            smalls[id] = image
            Self.touch(id, &smallOrder)
            while smallOrder.count > Self.smallCapacity { smalls[smallOrder.removeFirst()] = nil }
        }
        return image
    }

    func remove(_ id: UUID) {
        lock.withLock {
            proxies[id] = nil; smalls[id] = nil
            proxyOrder.removeAll { $0 == id }; smallOrder.removeAll { $0 == id }
        }
    }

    var counts: (proxies: Int, smalls: Int) { lock.withLock { (proxies.count, smalls.count) } }
}

/// 縮圖的存放。每張一個獨立的觀察單位：一張縮圖更新只重畫讀它的那個格子，不會讓整面牆的格子都重算。
/// 讀一張還沒有的縮圖就是「需要它」：通知 `onDemand`（由工作階段排渲染）。總量有上限，最久沒讀的先丟。
@MainActor
final class ThumbStore {
    @Observable
    final class Box {
        var image: CGImage?
    }

    private var boxes: [UUID: Box] = [:]
    private var lastRead: [UUID: Int] = [:]
    private var clock = 0
    let capacity: Int
    /// 有人讀了還沒有圖的縮圖。
    @ObservationIgnored var onDemand: ((UUID) -> Void)?

    init(capacity: Int = 160) { self.capacity = capacity }

    private func box(_ id: UUID) -> Box {
        if let b = boxes[id] { return b }
        let b = Box()
        boxes[id] = b
        return b
    }

    subscript(id: UUID) -> CGImage? {
        get {
            clock += 1
            lastRead[id] = clock
            let b = box(id)
            if b.image == nil { onDemand?(id) }
            return b.image
        }
        set {
            box(id).image = newValue
            if newValue != nil { evictIfNeeded() }
        }
    }

    /// 已有圖的縮圖，最近讀過的在前。縮圖要重畫時依這個順序（畫面上的先）。
    var loadedByRecency: [UUID] {
        boxes.filter { $0.value.image != nil }.keys.sorted { (lastRead[$0] ?? 0) > (lastRead[$1] ?? 0) }
    }

    var count: Int { boxes.values.filter { $0.image != nil }.count }

    func removeAll() { boxes.removeAll(); lastRead.removeAll() }

    private func evictIfNeeded() {
        guard boxes.count > capacity + 16 else { return }
        let drop = boxes.keys.sorted { (lastRead[$0] ?? 0) < (lastRead[$1] ?? 0) }.prefix(boxes.count - capacity)
        for id in drop { boxes[id]?.image = nil; boxes[id] = nil; lastRead[id] = nil }
    }
}
