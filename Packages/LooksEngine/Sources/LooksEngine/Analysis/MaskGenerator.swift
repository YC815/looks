import CoreImage
import Foundation
import Vision

/// 縮圖解析度的原始遮罩。陣列第 0 列在上，值域 0...1。
struct RawMasks {
    var subject: [Float]?
    var sky: [Float]?
    /// 正規化座標，原點左下（Vision 慣例）。
    var faces: [CGRect] = []
}

/// 產生遮罩的來源。測試時換成固定遮罩。
protocol MaskProviding: Sendable {
    func masks(for thumbnail: Thumbnail, stats: PixelStats) -> RawMasks
}

/// Vision 前景實例遮罩、人物分割、人臉偵測。任何一步失敗就回傳 nil，不丟例外。
struct VisionMaskProvider: MaskProviding {
    func masks(for thumbnail: Thumbnail, stats: PixelStats) -> RawMasks {
        var raw = RawMasks()
        guard let cg = thumbnail.cgImage() else { return raw }
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        raw.faces = Self.faces(handler)
        let foreground = Self.foreground(handler, w: thumbnail.width, h: thumbnail.height)
        let person = raw.faces.isEmpty ? nil : Self.person(cg, w: thumbnail.width, h: thumbnail.height)
        raw.subject = Self.better(foreground, person, faces: raw.faces, w: thumbnail.width, h: thumbnail.height)
            .map { MaskRefinement.tighten($0, w: thumbnail.width, h: thumbnail.height) }
        return raw
    }

    static func faces(_ handler: VNImageRequestHandler) -> [CGRect] {
        let request = VNDetectFaceRectanglesRequest()
        guard (try? handler.perform([request])) != nil else { return [] }
        return (request.results ?? []).map(\.boundingBox)
    }

    static func foreground(_ handler: VNImageRequestHandler, w: Int, h: Int) -> [Float]? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        guard (try? handler.perform([request])) != nil,
              let obs = request.results?.first, !obs.allInstances.isEmpty,
              let buffer = try? obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler)
        else { return nil }
        return floats(buffer, w: w, h: h)
    }

    static func person(_ cg: CGImage, w: Int, h: Int) -> [Float]? {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        guard (try? handler.perform([request])) != nil, let buffer = request.results?.first?.pixelBuffer
        else { return nil }
        return floats(buffer, w: w, h: h)
    }

    /// 有人臉時，挑「人臉中心落在遮罩內」的那一個；兩個都符合取人物分割。
    static func better(_ fg: [Float]?, _ person: [Float]?, faces: [CGRect], w: Int, h: Int) -> [Float]? {
        func hits(_ m: [Float]?) -> Int {
            guard let m else { return 0 }
            return faces.filter { f in
                let x = min(w - 1, max(0, Int(f.midX * Double(w))))
                let y = min(h - 1, max(0, Int((1 - f.midY) * Double(h))))
                return m[y * w + x] > 0.5
            }.count
        }
        guard let person else { return fg }
        guard let fg else { return person }
        return hits(person) >= hits(fg) ? person : fg
    }

    /// CVPixelBuffer（單通道 8-bit 或 32-bit 浮點）→ 縮圖大小的浮點陣列（最近鄰）。
    static func floats(_ buffer: CVPixelBuffer, w: Int, h: Int) -> [Float]? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bw = CVPixelBufferGetWidth(buffer), bh = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let isFloat = CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent32Float
        var out = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            let sy = min(bh - 1, y * bh / h)
            let row = base.advanced(by: sy * stride)
            for x in 0..<w {
                let sx = min(bw - 1, x * bw / w)
                out[y * w + x] = isFloat
                    ? row.assumingMemoryBound(to: Float.self)[sx]
                    : Float(row.assumingMemoryBound(to: UInt8.self)[sx]) / 255
            }
        }
        return out
    }
}

/// Vision 的前景遮罩外緣比主體大幾個像素，而且邊緣是軟的。逆光救前景時，多出來的部分會把
/// 主體旁邊的背景一起提亮（光暈）。這裡二值化後往內縮，讓渲染端引導濾波的 0.5 等高線落在主體邊緣上。
enum MaskRefinement {
    /// 縮進的像素數，隨縮圖長邊縮放（512 長邊 → 2 像素）。
    static func erosionRadius(w: Int, h: Int) -> Int { max(1, max(w, h) / 256) }

    static func tighten(_ mask: [Float], w: Int, h: Int) -> [Float] {
        let r = erosionRadius(w: w, h: h)
        let binary = mask.map { $0 >= 0.5 ? Float(1) : 0 }
        let eroded = erode(binary, w, h, r)
        return SkyApproximation.boxBlur(eroded, w, h, radius: 1)
    }

    /// 方形最小值濾波，分成水平與垂直兩趟。
    static func erode(_ src: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        func pass(_ input: [Float], horizontal: Bool) -> [Float] {
            var out = input
            let (lines, count) = horizontal ? (h, w) : (w, h)
            for line in 0..<lines {
                for k in 0..<count {
                    var m: Float = 1
                    for d in max(0, k - r)...min(count - 1, k + r) {
                        m = min(m, input[horizontal ? line * w + d : d * w + line])
                    }
                    out[horizontal ? line * w + k : k * w + line] = m
                }
            }
            return out
        }
        return pass(pass(src, horizontal: true), horizontal: false)
    }
}

enum SkyApproximation {
    /// 顏色＋位置近似：畫面上方、藍到白、低紋理。
    static func mask(_ t: Thumbnail, _ s: PixelStats) -> [Float] {
        let w = t.width, h = t.height
        let enc = s.luma.map { Float(Color.encode(Double($0))) }
        var grad = [Float](repeating: 0, count: w * h)
        for y in 1..<max(2, h - 1) where h > 2 {
            for x in 1..<max(2, w - 1) where w > 2 {
                let i = y * w + x
                grad[i] = abs(enc[i + 1] - enc[i - 1]) + abs(enc[i + w] - enc[i - w])
            }
        }
        let texture = boxBlur(grad, w, h, radius: 3)
        var out = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            let position = 1 - smoothstep(0.35, 0.8, Float(y) / Float(h))
            for x in 0..<w {
                let i = y * w + x
                let blue = smoothstep(0.02, 0.06, -s.b[i]) * (s.L[i] > 0.55 ? 1 : 0)
                let white = (1 - smoothstep(0.03, 0.06, s.chroma[i])) * smoothstep(0.82, 0.9, s.L[i])
                let calm = 1 - smoothstep(0.03, 0.08, texture[i])
                out[i] = position * max(blue, white) * calm
            }
        }
        return boxBlur(out, w, h, radius: 2)
    }

    static func boxBlur(_ src: [Float], _ w: Int, _ h: Int, radius r: Int) -> [Float] {
        func pass(_ input: [Float], horizontal: Bool) -> [Float] {
            var out = input
            let (len, lines) = horizontal ? (w, h) : (h, w)
            for line in 0..<lines {
                var sum: Float = 0
                var window = 0
                for k in 0..<len {
                    let idx = horizontal ? line * w + k : k * w + line
                    sum += input[idx]; window += 1
                    if k - 2 * r - 1 >= 0 {
                        let old = horizontal ? line * w + k - 2 * r - 1 : (k - 2 * r - 1) * w + line
                        sum -= input[old]; window -= 1
                    }
                    let mid = k - r
                    if mid >= 0 {
                        out[horizontal ? line * w + mid : mid * w + line] = sum / Float(window)
                    }
                }
            }
            return out
        }
        return pass(pass(src, horizontal: true), horizontal: false)
    }
}

enum MaskImage {
    /// 縮圖大小的陣列 → 與原圖同尺寸的灰階 CIImage。
    static func ciImage(_ values: [Float], width w: Int, height h: Int, extent: CGRect) -> CIImage {
        // CIImage(bitmapData:) 的第 0 列在上，與縮圖陣列同向。
        // 8-bit 灰階：一張照片的兩張遮罩從 1.6 MB 降到 0.4 MB（遮罩值誤差 ≤ 1/510，對輸出的影響遠小於 1/255）。
        let bytes = values.map { UInt8((min(max($0, 0), 1) * 255).rounded()) }
        let data = Data(bytes)
        let image = CIImage(bitmapData: data, bytesPerRow: w, size: CGSize(width: w, height: h),
                            format: .R8, colorSpace: nil)
        return image
            .transformed(by: CGAffineTransform(scaleX: extent.width / Double(w), y: extent.height / Double(h)))
            .transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
            .cropped(to: extent)
    }
}

/// 照片內嵌的語意天空遮罩（iPhone 相機 app 拍的 HEIC 多半有）。
public enum EmbeddedSkyMatte {
    /// 讀檔案內的天空遮罩，已套用方向。沒有就回傳 nil。
    public static func load(from url: URL) -> CIImage? {
        let options: [CIImageOption: Any] = [
            .auxiliarySemanticSegmentationSkyMatte: true, .applyOrientationProperty: true,
        ]
        return CIImage(contentsOf: url, options: options)
    }

    static func values(_ matte: CIImage, width w: Int, height h: Int) -> [Float]? {
        let e = matte.extent
        guard e.width >= 1, e.height >= 1, e.width.isFinite else { return nil }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        let scaled = matte
            .transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: Double(w) / e.width, y: Double(h) / e.height))
            .cropped(to: rect)
        var rgba = [Float](repeating: 0, count: w * h * 4)
        Thumbnail.context.render(scaled, toBitmap: &rgba, rowBytes: w * 16, bounds: rect,
                                 format: .RGBAf, colorSpace: nil)
        return (0..<(w * h)).map { min(1, max(0, rgba[$0 * 4])) }
    }
}
