import CoreImage
import Foundation

/// 把逐像素函式烘成查色表，並套用到 CIImage。查色表的格點在 Display P3 編碼空間。
enum ColorCubeBaker {
    private final class Buffer: @unchecked Sendable {
        var data: [Float]
        init(_ count: Int) { data = [Float](repeating: 0, count: count) }
    }

    /// RGBA（alpha = 1）浮點資料，紅色變動最快。`linearOutput` 為 true 時輸出視為線性值（權重圖用）。
    static func bake(size n: Int, _ f: PixelFunc) -> [Float] {
        PerfProbe.measure("bake\(n)") { bakeUnmeasured(size: n, f) }
    }

    private static func bakeUnmeasured(size n: Int, _ f: PixelFunc) -> [Float] {
        let buffer = Buffer(n * n * n * 4)
        let step = 1 / Float(n - 1)
        // 格點座標的解碼只和軸有關，先算一次。
        let axis = (0..<n).map { PipelineColor.decode(Float($0) * step) }
        buffer.data.withUnsafeMutableBufferPointer { raw in
            nonisolated(unsafe) let out = raw
            DispatchQueue.concurrentPerform(iterations: n) { b in
                for g in 0..<n {
                    for r in 0..<n {
                        let v = f(PipelineColor.RGB(axis[r], axis[g], axis[b]))
                        let i = ((b * n + g) * n + r) * 4
                        out[i] = v.x; out[i + 1] = v.y; out[i + 2] = v.z; out[i + 3] = 1
                    }
                }
            }
        }
        let tails = Tails(size: n, linearRGBA: buffer.data)
        buffer.data.withUnsafeMutableBufferPointer { raw in
            nonisolated(unsafe) let out = raw
            DispatchQueue.concurrentPerform(iterations: n) { b in
                for i in stride(from: b * n * n * 4, to: (b + 1) * n * n * 4, by: 4) {
                    let v = PipelineColor.encode(tails(PipelineColor.RGB(out[i], out[i + 1], out[i + 2])))
                    out[i] = PipelineColor.clamp01(v.x)
                    out[i + 1] = PipelineColor.clamp01(v.y)
                    out[i + 2] = PipelineColor.clamp01(v.z)
                }
            }
        }
        return buffer.data
    }

    /// 一組逐像素運算的兩端收尾：白被推過 1、深色被壓到 0 以下時，整組改成柔和收尾，
    /// 不硬切成死白、死黑（見 `Rolloff`、`Toe`）。
    struct Tails {
        let rolloff: Rolloff?
        let toe: Toe?

        /// `linearRGBA`：格點的線性輸出，紅色變動最快。
        /// 亮部只看灰階軸（r = g = b）：略帶色的近白、飽和色被推過 1 不牽動整張的亮部，超出的部分照舊夾住。
        /// 暗部看近中性格點（三軸索引相差不超過 n/8）：樹叢的暗綠、柏油這類略帶色的深色被壓到 0 以下才是常見的死黑；
        /// 暗部收尾只動線性 0.02 以下的通道，不影響其他顏色。
        init(size n: Int, linearRGBA data: [Float]) {
            func value(_ r: Int, _ g: Int, _ b: Int) -> PipelineColor.RGB? {
                let i = ((b * n + g) * n + r) * 4
                let v = PipelineColor.RGB(data[i], data[i + 1], data[i + 2])
                return v.x.isFinite && v.y.isFinite && v.z.isFinite ? v : nil
            }
            var peak: Float = 0, floor: Float = 0
            let spread = max(1, n / 8)
            for b in 0..<n {
                if let v = value(b, b, b) { peak = max(peak, v.max()) }
                for g in max(0, b - spread)...min(n - 1, b + spread) {
                    for r in max(0, b - spread)...min(n - 1, b + spread) where abs(r - g) <= spread {
                        if let v = value(r, g, b) { floor = min(floor, v.min()) }
                    }
                }
            }
            rolloff = Rolloff(peak: peak)
            toe = Toe(floor: floor)
        }

        init(_ f: PixelFunc, size n: Int) {
            let step = 1 / Float(n - 1)
            let axis = (0..<n).map { PipelineColor.decode(Float($0) * step) }
            var data = [Float](repeating: 0, count: n * n * n * 4)
            for b in 0..<n { for g in 0..<n { for r in 0..<n {
                let v = f(PipelineColor.RGB(axis[r], axis[g], axis[b]))
                let i = ((b * n + g) * n + r) * 4
                data[i] = v.x; data[i + 1] = v.y; data[i + 2] = v.z
            } } }
            self.init(size: n, linearRGBA: data)
        }

        func callAsFunction(_ c: PipelineColor.RGB) -> PipelineColor.RGB {
            var v = c
            if let rolloff { v = rolloff(v) }
            if let toe { v = toe(v) }
            return v
        }
    }

    /// `ctx.cache` 有值時（開啟快取），同一個 `name`（運算參數簽章）+ 尺寸的查色表在全域共用快取裡只烘一次。
    static func apply(_ image: CIImage, size: Int, name: String? = nil, ctx: StageContext? = nil, _ f: PixelFunc) -> CIImage {
        func make() -> Data { bake(size: size, f).withUnsafeBufferPointer { Data(buffer: $0) } }
        let data: Data
        if let name, ctx?.cache != nil {
            data = RenderCache.cubes.fetch("cube\(size)|\(name)") { make() }
        } else {
            data = make()
        }
        return image.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": size,
            "inputCubeData": data,
            "inputColorSpace": CGColorSpace(name: CGColorSpace.displayP3)!,
        ])
    }
}

/// 把 Look 的非空間性階段烘成 3D 查色表（預覽加速用）。
public enum LookLUTBaker {
    /// 格點與數值都在 Display P3 編碼空間，可直接當 `baseLUT` 或 `.cube` 使用。
    /// 只含逐像素階段：白平衡、曝光、黑白點、baseLUT、基本（不含亮部／陰影）、曲線、混色器、色環、冷暖、明暗。
    /// 逆光救前景、亮部／陰影、遮罩局部調整、質感是空間性的，不在其中。
    public static func bake(correction: Correction = .neutral, look: Look,
                            application: LookApplication = LookApplication(),
                            delta: PhotoDelta? = nil, size: Int = 33) -> CubeLUT {
        let plan = RenderPlan(correction: correction, look: look, application: application, delta: delta)
        let f = plan.fusedPixelOp
        let rgba = ColorCubeBaker.bake(size: size, f)
        var data = [Float]()
        data.reserveCapacity(size * size * size * 3)
        for i in stride(from: 0, to: rgba.count, by: 4) { data += [rgba[i], rgba[i + 1], rgba[i + 2]] }
        return CubeLUT(title: look.name, size: size, data: data)
    }
}
