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
    private var latestExact: [String: Any] = [:]
    private var hitCount = 0
    private var missCount = 0

    public init(capacity: Int = 24) { self.capacity = max(4, capacity) }

    /// 查色表資料專用、全域共用。內容只由運算參數決定（與哪張照片無關），所以所有照片、縮圖、疊層共用同一份。
    static let cubes = RenderCache(capacity: 40)

    public func clear() { lock.withLock { store = [:]; order = []; latestExact = [:] } }

    public var stats: (hits: Int, misses: Int) { lock.withLock { (hitCount, missCount) } }

    func fetch<T>(_ key: String, _ make: () -> T) -> T {
        let found: T? = lock.withLock {
            // 先確認真的有這一筆：`nil as? Optional<X>` 會「成功」，把沒有誤認成快取的 nil。
            guard let stored = store[key], let value = stored as? T else { return nil }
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

extension RenderCache {
    func exactField<T>(_ name: String) -> T? { lock.withLock { latestExact[name].flatMap { $0 as? T } } }
    func setExactField(_ name: String, _ value: Any) { lock.withLock { latestExact[name] = value } }
}

/// 一次渲染裡每個階段共用的設定。`key` 是目前階段之前的上游簽章。
struct StageContext {
    var lutSize: Int
    var fieldEdge: Int
    var cache: RenderCache?
    /// 草稿渲染：質感階段（清晰度、去霧）的上游欄位沿用最近一次完整品質渲染的結果，不重算。
    var reuseExactFields = false
    var key = ""

    func cached<T>(_ name: String, _ make: () -> T) -> T {
        guard let cache else { return make() }
        return cache.fetch("\(name)|\(fieldEdge)|\(key)", make)
    }

    /// 只取決於上游影像的低頻欄位。完整品質渲染會記下最新一份；草稿渲染（`reuseExactFields`）直接沿用它，
    /// 欄位是平滑的，上游參數小幅變動時誤差也是平滑的色調偏移，放開後補上完整品質。沒有可沿用的才現算。
    func upstreamField<T>(_ name: String, _ make: () -> T) -> T {
        if reuseExactFields, let cache, let exact: T = cache.exactField(name) { return exact }
        let value = cached(name, make)
        if !reuseExactFields { cache?.setExactField(name, value) }
        return value
    }

    func sample(_ image: CIImage) -> LowRes { cached("low") { LowRes.sample(image, maxEdge: fieldEdge) } }
}
