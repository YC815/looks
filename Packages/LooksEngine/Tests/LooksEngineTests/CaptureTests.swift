import CoreImage
import simd
import Foundation
import Testing
@testable import LooksEngine

// MARK: - .cube

@Suite("Capture: .cube")
struct CubeImportTests {
    @Test func resamplesAnySizeTo33() throws {
        let src = CubeLUT.identity(size: 17)
        var lut = src
        for i in stride(from: 0, to: lut.data.count, by: 3) { lut.data[i] = lut.data[i] * 0.5 }  // 紅減半
        let text = lut.cubeString()
        let parsed = try CubeLUT.parse(text)
        #expect(parsed.size == 17)
        let out = parsed.resampled(to: 33)
        #expect(out.size == 33)
        let v = out.sample(0.8, 0.3, 0.6)
        #expect(abs(v.x - 0.4) < 1e-4 && abs(v.y - 0.3) < 1e-4 && abs(v.z - 0.6) < 1e-4)
    }

    @Test func domainIsNormalized() throws {
        let text = "LUT_3D_SIZE 2\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 2 2 2\n" +
            "0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1\n"
        let out = try CubeLUT.parse(text).resampled(to: 5)
        let v = out.sample(0.5, 0.25, 1)  // 輸入值 0.5、0.25、1 在 domain 0...2 的位置是 0.25、0.125、0.5
        #expect(abs(v.x - 0.25) < 1e-5 && abs(v.y - 0.125) < 1e-5 && abs(v.z - 0.5) < 1e-5)
    }

    @Test func badInputThrowsExplicitErrors() {
        #expect(throws: CubeLUT.ParseError.unsupported1D) { try CubeLUT.parse("LUT_1D_SIZE 4\n0 0 0\n") }
        #expect(throws: CubeLUT.ParseError.missingSize) { try CubeLUT.parse("0 0 0\n") }
        #expect(throws: CubeLUT.ParseError.rowCountMismatch(expected: 8, actual: 1)) {
            try CubeLUT.parse("LUT_3D_SIZE 2\n0 0 0\n")
        }
        #expect(throws: CubeLUT.ParseError.invalidLine(2)) { try CubeLUT.parse("LUT_3D_SIZE 2\n0 abc 0\n") }
        #expect(throws: CubeLUT.ParseError.invalidDomain) {
            try CubeLUT.parse("LUT_3D_SIZE 2\nDOMAIN_MAX 0 0 0\n" + String(repeating: "0 0 0\n", count: 8))
        }
        #expect(throws: CubeLUT.ParseError.sizeOutOfRange(1000)) { try CubeLUT.parse("LUT_3D_SIZE 1000\n") }
    }

    @Test func writeParseRoundTrip() throws {
        var lut = CubeLUT.identity(size: 5, title: "測試")
        lut.data[10] = 0.123456
        let back = try CubeLUT.parse(lut.cubeString())
        #expect(back.size == 5 && back.title == "測試")
        #expect(zip(back.data, lut.data).allSatisfy { abs($0 - $1) < 1e-6 })
    }
}

// MARK: - C1 / C3 Hald

@Suite("Capture: Hald")
struct HaldTests {
    /// 已知的非平凡查色表（33 格）。
    static func knownLUT() -> CubeLUT {
        var lut = CubeLUT.identity(size: 33)
        for i in stride(from: 0, to: lut.data.count, by: 3) {
            let out = testTransform(SIMD3(lut.data[i], lut.data[i + 1], lut.data[i + 2]))
            lut.data[i] = out.x; lut.data[i + 1] = out.y; lut.data[i + 2] = out.z
        }
        return lut
    }

    static func maxError(_ a: CubeLUT, _ b: CubeLUT) -> Float {
        zip(a.data, b.data).map { abs($0 - $1) }.max() ?? 0
    }

    /// 存成 PNG 再讀回，模擬「拿去別處處理後匯回」。
    static func roundTripPNG(_ image: CIImage) throws -> CIImage {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hald-\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try PixelGrid.context.writePNGRepresentation(of: image, to: url, format: .RGBA8,
                                                     colorSpace: srgb, options: [:])
        let data = try Data(contentsOf: url)
        return try #require(CIImage(data: data))
    }

    @Test func identityPNGWritesAndReadsBack() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("identity-\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try HaldCLUT.writeIdentityPNG(to: url)
        let image = try #require(CIImage(contentsOf: url))
        #expect(Int(image.extent.width) == 512 && Int(image.extent.height) == 512)
        let result = try HaldCLUT.extract(from: image)
        #expect(result.issues.isEmpty)
        #expect(Self.maxError(result.lut, .identity(size: 33)) <= 1.0 / 255)
    }

    @Test func c1RoundTripWithinTwoLevels() throws {
        let known = Self.knownLUT()
        let processed = applyWithCoreImage(known, to: HaldCLUT.makeIdentity())
        let result = try HaldCLUT.extract(from: try Self.roundTripPNG(processed))
        let err = Self.maxError(result.lut, known)
        print("C1 Hald 來回最大誤差 = \(err * 255)/255")
        #expect(result.issues.isEmpty)
        #expect(err <= 2.0 / 255)
    }

    @Test func c3ScaledIsDetected() throws {
        let processed = applyWithCoreImage(Self.knownLUT(), to: HaldCLUT.makeIdentity())
        let png = try Self.roundTripPNG(processed)
        let g = try PixelGrid.render(png, width: 400, height: 400)
        let small = makeImage(width: 400, height: 400) { x, y in g.pixel(y * 400 + x) }
        let result = try HaldCLUT.extract(from: small)
        #expect(result.issues.contains(.scaled(from: 400, expected: 512)))
    }

    @Test func c3CroppedIsDetected() throws {
        let png = try Self.roundTripPNG(HaldCLUT.makeIdentity())
        // 非等比裁切：直接拒絕
        let wide = png.cropped(to: CGRect(x: 0, y: 0, width: 512, height: 400))
        #expect(throws: HaldCLUT.ExtractError.notSquare(width: 512, height: 400)) { try HaldCLUT.extract(from: wide) }
        // 等比裁切：尺寸不對且角落不是黑白
        let square = png.cropped(to: CGRect(x: 40, y: 40, width: 440, height: 440))
        let result = try HaldCLUT.extract(from: square)
        #expect(result.issues.contains(.cropped))
        #expect(result.issues.contains(.scaled(from: 440, expected: 512)))
    }

    /// 回歸（獨立測試 N3）：沒裁切、只調了顏色（紅 ×1.25、藍 ×0.6）的色卡被誤報「被裁切過」。
    /// 舊的判斷看左上角是不是黑、右下角是不是白；任何改了黑白點顏色的 Look 都會誤報。
    @Test func gradedButUncroppedChartIsNotReportedAsCropped() throws {
        let g = try readPixels(HaldCLUT.makeIdentity())
        func graded(_ gain: SIMD3<Float>, lift: Float = 0) -> CIImage {
            makeImage(width: 512, height: 512) { x, y in
                let p = g.pixel(y * 512 + x)
                return simd_clamp(p * gain + SIMD3(repeating: lift), .zero, SIMD3(repeating: 1))
            }
        }
        for (name, image) in [
            ("紅×1.25 藍×0.6", graded(SIMD3(1.25, 1, 0.6))),
            ("黑點抬高 0.15", graded(SIMD3(0.85, 0.85, 0.85), lift: 0.15)),
            ("白點偏藍", graded(SIMD3(0.7, 0.8, 1))),
        ] {
            let result = try HaldCLUT.extract(from: try Self.roundTripPNG(image))
            #expect(!result.issues.contains(.cropped), "\(name) 被誤報裁切")
        }
    }

    /// 位移（把前幾個像素切掉再補到最後）一樣要抓得到；單純的灰階也不能誤報。
    @Test func shiftedChartIsStillDetected() throws {
        let g = try readPixels(HaldCLUT.makeIdentity())
        let shifted = makeImage(width: 512, height: 512) { x, y in
            g.pixel(min(y * 512 + x + 17, 512 * 512 - 1))
        }
        #expect(try HaldCLUT.extract(from: shifted).issues.contains(.cropped))
        let mono = makeImage(width: 512, height: 512) { x, y in
            let p = g.pixel(y * 512 + x)
            let l = 0.2126 * p.x + 0.7152 * p.y + 0.0722 * p.z
            return SIMD3(l, l, l)
        }
        #expect(!(try HaldCLUT.extract(from: mono).issues.contains(.cropped)))
    }

    @Test func grainIsDetected() throws {
        let g = try readPixels(HaldCLUT.makeIdentity())
        var rng = Rng(state: 7)
        let noisy = makeImage(width: 512, height: 512) { x, y in
            let n = SIMD3((rng.next() - 0.5) * 0.08, (rng.next() - 0.5) * 0.08, (rng.next() - 0.5) * 0.08)
            return g.pixel(y * 512 + x) + n
        }
        #expect(try HaldCLUT.extract(from: noisy).issues.contains(.noisy))
    }

    @Test func vignetteIsDetected() throws {
        let g = try readPixels(HaldCLUT.makeIdentity())
        let dark = makeImage(width: 512, height: 512) { x, y in
            let dx = (Float(x) - 255.5) / 255.5, dy = (Float(y) - 255.5) / 255.5
            let v = 1 - 0.7 * (dx * dx + dy * dy) / 2
            return g.pixel(y * 512 + x) * v
        }
        let issues = try HaldCLUT.extract(from: dark).issues
        #expect(issues.contains(.spatialDistortion) || issues.contains(.noisy))
    }
}

// MARK: - C2 成對擬合

@Suite("Capture: PairedFit")
struct PairedFitTests {
    @Test func c2FitGeneralizesToAnotherImage() throws {
        let before = noiseImage(size: 200, seed: 1)
        let after = try apply(testTransform, to: before)
        let (lut, report) = try PairedFit.fit(pairs: [(before, after)])
        #expect(lut.size == 33)

        let test = blobImage(width: 160, height: 120)
        let truth = try readPixels(try apply(testTransform, to: test))
        let src = try readPixels(test)
        var total: Float = 0
        for i in 0..<(src.width * src.height) { total += ColorMath.deltaE(lut.sample(src.pixel(i)), truth.pixel(i)) }
        let mean = total / Float(src.width * src.height)
        print("C2 合成：留一 mean=\(report.leaveOutMeanDeltaE) p95=\(report.leaveOutP95DeltaE) 訓練=\(report.trainMeanDeltaE) 涵蓋=\(report.coverage) 另一張=\(mean)")
        #expect(mean <= 2)
        #expect(report.validation == .leaveOneBlockOut)
        #expect(report.leaveOutMeanDeltaE <= 2)
        #expect(report.coverage > 0.5)
        #expect(report.pairs.count == 1 && report.pairs[0].patches.count == 12)
    }

    @Test func twoPairsUseLeaveOnePairOutAndDifferentSizes() throws {
        let b1 = noiseImage(size: 150, seed: 2), b2 = blobImage(width: 120, height: 120)
        let a1 = try apply(testTransform, to: b1), a2 = try apply(testTransform, to: b2)
        // 第二組的「後」圖縮小一半，尺寸不同但比例相同
        let g = try readPixels(a2)
        let a2small = makeImage(width: 60, height: 60) { x, y in g.pixel(y * 2 * 120 + x * 2) }
        let (_, report) = try PairedFit.fit(pairs: [(b1, a1), (b2, a2small)])
        #expect(report.validation == .leaveOnePairOut)
        #expect(report.pairs.count == 2)
    }

    @Test func mismatchedContentIsRejected() throws {
        let a = noiseImage(size: 100, seed: 3)
        let wide = noiseImage(size: 100, seed: 4).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 40))
        #expect(throws: FitError.self) { try PairedFit.fit(pairs: [(a, wide)]) }
        do { _ = try PairedFit.fit(pairs: [(a, wide)]) } catch let e as FitError {
            if case .aspectMismatch = e {} else { Issue.record("預期 aspectMismatch，得到 \(e)") }
        }
        // 比例相同但內容無關
        let blob = blobImage(width: 100, height: 100)
        do { _ = try PairedFit.fit(pairs: [(blob, a)]); Issue.record("應該丟錯") } catch let e as FitError {
            if case .lowCorrelation = e {} else { Issue.record("預期 lowCorrelation，得到 \(e)") }
        }
        #expect(throws: FitError.noPairs) { try PairedFit.fit(pairs: []) }
    }
}

// MARK: - C4 單張相近

@Suite("Capture: SimilarLook")
struct SimilarLookTests {
    @Test func c4OutputsStayInRange() throws {
        let images: [CIImage] = [
            noiseImage(size: 120, seed: 5),
            blobImage(width: 160, height: 90),
            makeImage(width: 64, height: 64) { _, _ in SIMD3(1, 0, 0) },            // 純紅
            makeImage(width: 64, height: 64) { _, _ in SIMD3(0, 0, 0) },            // 全黑
            makeImage(width: 64, height: 64) { x, _ in SIMD3(repeating: Float(x) / 63) },  // 灰階漸層
            makeImage(width: 64, height: 64) { _, _ in SIMD3(1, 1, 1) },            // 全白
        ]
        for image in images {
            let look = try SimilarLook.fit(reference: image, name: "測")
            #expect(SimilarLook.violations(look).isEmpty, "\(SimilarLook.violations(look))")
            #expect(look.name == "測 相近")
            #expect(look.curves.luma.count == 5)
        }
    }

    @Test func neutralBaselineGivesNearNeutralLook() throws {
        // 灰階漸層應該沒有色環偏移與大飽和度變動
        let gray = makeImage(width: 64, height: 64) { x, _ in SIMD3(repeating: 0.1 + 0.8 * Float(x) / 63) }
        let look = try SimilarLook.fit(reference: gray)
        #expect(look.basic.saturation < 0)  // 無彩度：往減飽和走
        #expect(look.grading.midtones.amount < 0.3)
    }
}
