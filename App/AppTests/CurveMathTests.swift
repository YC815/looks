import XCTest
import LooksEngine
@testable import Looks_macOS

final class CurveMathTests: XCTestCase {
    func testEndpointsMoveVerticallyButNotHorizontally() {
        let line = CurveMath.identity
        let liftedBlack = CurveMath.moved(line, index: 0, to: CurvePoint(x: 0.3, y: 0.2))
        XCTAssertEqual(liftedBlack[0].x, 0)
        XCTAssertEqual(liftedBlack[0].y, 0.2, accuracy: 1e-9)
        let loweredWhite = CurveMath.moved(line, index: 1, to: CurvePoint(x: 0.7, y: 0.85))
        XCTAssertEqual(loweredWhite[1].x, 1)
        XCTAssertEqual(loweredWhite[1].y, 0.85, accuracy: 1e-9)
    }

    func testEndpointsCannotCrossTheirNeighbour() {
        let pts = [CurvePoint(x: 0, y: 0), CurvePoint(x: 0.5, y: 0.4), CurvePoint(x: 1, y: 1)]
        XCTAssertEqual(CurveMath.moved(pts, index: 0, to: CurvePoint(x: 0, y: 0.9))[0].y, 0.4, accuracy: 1e-9)
        XCTAssertEqual(CurveMath.moved(pts, index: 2, to: CurvePoint(x: 1, y: 0.1))[2].y, 0.4, accuracy: 1e-9)
        XCTAssertTrue(CurveMath.isMonotonic(CurveMath.moved(pts, index: 0, to: CurvePoint(x: 0, y: 0.9))))
    }

    /// 「黑色抬高」起手形狀就是把黑端點抬到 0.16；它必須是端點能表示、能存進去的形狀。
    func testLiftBlacksPresetIsAnEndpointMove() {
        let preset = CurveMath.Preset.liftBlacks.points
        XCTAssertEqual(preset.first?.y ?? 0, 0.16, accuracy: 1e-9)
        XCTAssertEqual(CurveMath.compacted(preset), preset)
        XCTAssertEqual(CurveMath.expanded(preset), preset)
        // 預設形狀再往上拖一點，端點照樣能動。
        let more = CurveMath.moved(preset, index: 0, to: CurvePoint(x: 0, y: 0.3))
        XCTAssertEqual(more[0].y, 0.3, accuracy: 1e-9)
    }

    /// 回歸（獨立測試：端點拖不動）：端點在方框的角上，按在端點正中心＝方框邊緣上。
    /// 外半邊要按得到：手勢區往外多一圈，座標換算後仍要找到端點。
    func testPressExactlyOnACornerEndpointHitsIt() {
        let size = CGSize(width: 180, height: 180)
        let pts = CurveMath.identity
        // 黑端點在左下角 (0, 180)；白端點在右上角 (180, 0)。
        XCTAssertEqual(CurveMath.nearestPoint(pts, to: CGPoint(x: 0, y: 180), size: size, radius: 22), 0)
        XCTAssertEqual(CurveMath.nearestPoint(pts, to: CGPoint(x: 180, y: 0), size: size, radius: 22), 1)
        // 外圈（方框外 10 點）也在觸控半徑內。
        XCTAssertEqual(CurveMath.nearestPoint(pts, to: CGPoint(x: -10, y: 190), size: size, radius: 22), 0)
        XCTAssertEqual(CurveMath.nearestPoint(pts, to: CGPoint(x: 190, y: -10), size: size, radius: 22), 1)
        XCTAssertGreaterThanOrEqual(CurveMath.handleInset, 11, "外圈至少要蓋住觸控半徑的一半")
        // 離端點太遠就不算。
        XCTAssertNil(CurveMath.nearestPoint(pts, to: CGPoint(x: 90, y: 20), size: size, radius: 22))
    }
}
