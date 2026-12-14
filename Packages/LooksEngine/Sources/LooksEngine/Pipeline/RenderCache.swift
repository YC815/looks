import CoreImage
import Foundation

/// 一張輸入影像專用的階段快取：查色表資料、低頻欄位（引導濾波結果、統計）。
/// 以「上游簽章」（輸入之前所有階段的參數）當鍵，所以只改下游參數時上游的結果直接取用。
/// 一個快取只能搭配同一張輸入影像與同一份遮罩；換照片就換一個快取。
/// 容量以筆數計，最久沒用到的先丟；拖動中每幀產生的新鍵會自己老化出去。
public final class RenderCache: @unchecked Sendable {
    private let lock = NSLock()
    private var store: [String: Any] = [:]
    private var order: [String] = []
    private let capacity: Int
    private var hitCount = 0
    private var missCount = 0

    public init(capacity: Int = 24) { self.capacity = max(4, capacity) }

    public var stats: (hits: Int, misses: Int) { lock.withLock { (hitCount, missCount) } }

    func fetch<T>(_ key: String, _ make: () -> T) -> T {
        let found: T? = lock.withLock {
            guard let value = store[key] as? T else { return nil }
            hitCount += 1
            if let i = order.lastIndex(of: key) { order.remove(at: i) }
            order.append(key)
            return value
        }
        if let found { return found }
        let made = make()
        lock.withLock {
            missCount += 1
            if store[key] == nil { order.append(key) }
            store[key] = made
            while order.count > capacity { store[order.removeFirst()] = nil }
        }
        return made
    }
}

/// 一次渲染裡每個階段共用的設定。`key` 是目前階段之前的上游簽章。
struct StageContext {
    var lutSize: Int
    var fieldEdge: Int
    var cache: RenderCache?
    var key = ""

    func cached<T>(_ name: String, _ make: () -> T) -> T {
        guard let cache else { return make() }
        return cache.fetch("\(name)|\(fieldEdge)|\(key)", make)
    }

    func sample(_ image: CIImage) -> LowRes { cached("low") { LowRes.sample(image, maxEdge: fieldEdge) } }
}
