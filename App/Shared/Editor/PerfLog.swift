import Foundation

/// 效能紀錄。啟動參數 `-perf-log 1` 開啟（預設關）：每秒印一行預覽更新次數與每幀耗時；`-perf-out <檔>` 另寫到檔案。
enum PerfLog {
    static let enabled: Bool = {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-perf-log"), a.indices.contains(i + 1) else { return false }
        return a[i + 1] == "1"
    }()

    static let verbose = enabled && ProcessInfo.processInfo.arguments.contains("-perf-verbose")

    static let outputURL: URL? = {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-perf-out"), a.indices.contains(i + 1) else { return nil }
        return URL(fileURLWithPath: a[i + 1])
    }()

    /// 第一次讀到的時間（在 AppModel 初始化時碰一次）當作啟動時間。
    static let launch = Date()

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handle: FileHandle?

    static func write(_ line: String) {
        lock.withLock {
            let data = Data((line + "\n").utf8)
            FileHandle.standardError.write(data)
            guard let url = outputURL else { return }
            if handle == nil {
                FileManager.default.createFile(atPath: url.path, contents: nil)
                handle = try? FileHandle(forWritingTo: url)
            }
            handle?.write(data)
        }
    }

    /// 目前行程累計的 CPU 時間（秒，所有執行緒）。
    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        return s(usage.ru_utime) + s(usage.ru_stime)
    }

    static func residentMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
    }
}

/// 每秒彙整預覽更新：次數、每幀建圖／轉圖耗時、CPU。在主執行緒使用。
@MainActor
final class FrameMeter {
    private var frames = 0
    private var buildMs = 0.0, cgMs = 0.0, totalMs = 0.0
    private var windowStart = Date()
    private var cpuStart = PerfLog.cpuSeconds()
    private(set) var history: [(frames: Int, cpu: Double)] = []

    func record(build: Double, cg: Double, total: Double) {
        guard PerfLog.enabled else { return }
        frames += 1; buildMs += build; cgMs += cg; totalMs += total
        let now = Date()
        let dt = now.timeIntervalSince(windowStart)
        guard dt >= 1 else { return }
        let cpu = (PerfLog.cpuSeconds() - cpuStart) / dt * 100
        let n = Double(frames)
        PerfLog.write(String(format: "perf: %d 幀/秒，每幀 建圖 %.1f + 轉圖 %.1f = %.1f ms，CPU %.0f%%，記憶體 %.0f MB",
                             frames, buildMs / n, cgMs / n, totalMs / n, cpu, PerfLog.residentMB()))
        history.append((frames, cpu))
        frames = 0; buildMs = 0; cgMs = 0; totalMs = 0
        windowStart = now
        cpuStart = PerfLog.cpuSeconds()
    }
}
