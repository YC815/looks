import CoreGraphics
import Foundation

/// 展示用假資料。
enum FakeData {
    /// 合成「日落公路」場景：天空漸層、地平線、深色地面。
    static func scene(width: Int = 900, height: Int = 600, warm: Double = 0) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let w = CGFloat(width), h = CGFloat(height)
        let sky = [CGColor(red: 0.16 + warm * 0.1, green: 0.30, blue: 0.55 - warm * 0.15, alpha: 1),
                   CGColor(red: 0.95, green: 0.62 + warm * 0.05, blue: 0.38, alpha: 1)] as CFArray
        let g = CGGradient(colorsSpace: cs, colors: sky, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: h * 0.42), options: [])
        ctx.setFillColor(CGColor(red: 1, green: 0.85, blue: 0.55, alpha: 0.9))
        ctx.fillEllipse(in: CGRect(x: w * 0.62, y: h * 0.42, width: w * 0.12, height: w * 0.12))
        ctx.setFillColor(CGColor(red: 0.07, green: 0.09, blue: 0.08, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h * 0.42))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.2, blue: 0.21, alpha: 1))
        ctx.move(to: CGPoint(x: w * 0.42, y: h * 0.42)); ctx.addLine(to: CGPoint(x: w * 0.58, y: h * 0.42))
        ctx.addLine(to: CGPoint(x: w * 0.95, y: 0)); ctx.addLine(to: CGPoint(x: w * 0.05, y: 0)); ctx.fillPath()
        ctx.setFillColor(CGColor(red: 0.9, green: 0.15, blue: 0.12, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: w * 0.2, y: h * 0.12, width: w * 0.11, height: w * 0.11))
        return ctx.makeImage()!
    }

    static func histogram(peak: Double, spread: Double, seed: Double = 0) -> [Double] {
        (0..<256).map { i in
            let x = Double(i) / 255
            let main = exp(-pow((x - peak) / spread, 2))
            let second = 0.5 * exp(-pow((x - (1 - peak * 0.6)) / (spread * 1.4), 2))
            return main + second + 0.015 * abs(sin(Double(i) * 0.05 + seed))
        }
    }

    static var histograms: [CurveChannel: [Double]] {
        [.luma: histogram(peak: 0.3, spread: 0.18),
         .red: histogram(peak: 0.5, spread: 0.2, seed: 1),
         .green: histogram(peak: 0.38, spread: 0.17, seed: 2),
         .blue: histogram(peak: 0.25, spread: 0.2, seed: 3)]
    }

    static var samples: [WheelSample] {
        (0..<90).map { i in
            let t = Double(i)
            let hue = 40 + 55 * sin(t * 0.37) + (i % 5 == 0 ? 200 : 0)
            return WheelSample(hue: hue.truncatingRemainder(dividingBy: 360), amount: 0.12 + 0.3 * abs(sin(t * 1.3)))
        }
    }
}
