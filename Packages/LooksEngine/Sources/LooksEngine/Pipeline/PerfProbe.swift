import Foundation

/// 可開關的階段計時。預設關閉；關閉時每個計時點只多一次布林判斷。
public enum PerfProbe {
    public struct Entry: Sendable { public var count = 0; public var millis = 0.0 }

    private final class Store: @unchecked Sendable {
        let lock = NSLock()
        var entries: [String: Entry] = [:]
        var enabled = false
    }
    private static let store = Store()

    public static var isEnabled: Bool {
        get { store.lock.withLock { store.enabled } }
        set { store.lock.withLock { store.enabled = newValue } }
    }

    @inline(__always)
    public static func measure<T>(_ name: @autoclosure () -> String, _ body: () throws -> T) rethrows -> T {
        guard store.lock.withLock({ store.enabled }) else { return try body() }
        let start = DispatchTime.now().uptimeNanoseconds
        defer {
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            let key = name()
            store.lock.withLock {
                var e = store.entries[key] ?? Entry()
                e.count += 1; e.millis += ms
                store.entries[key] = e
            }
        }
        return try body()
    }

    /// 取出並清空累計。
    public static func drain() -> [String: Entry] {
        store.lock.withLock { let e = store.entries; store.entries = [:]; return e }
    }
}
