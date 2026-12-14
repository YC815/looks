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
                        let v = PipelineColor.encode(f(PipelineColor.RGB(axis[r], axis[g], axis[b])))
                        let i = ((b * n + g) * n + r) * 4
                        out[i] = PipelineColor.clamp01(v.x)
                        out[i + 1] = PipelineColor.clamp01(v.y)
                        out[i + 2] = PipelineColor.clamp01(v.z)
                        out[i + 3] = 1
                    }
                }
            }
        }
        return buffer.data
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
