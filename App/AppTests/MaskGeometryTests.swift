import XCTest
import LooksEngine
@testable import Looks_macOS

final class MaskGeometryTests: XCTestCase {
    private let size = CGSize(width: 800, height: 600)

    func testLinearHandlesRoundTrip() {
        var m = MaskAdjustment(kind: .linear)
        m.centerX = 0.5; m.centerY = 0.5; m.angle = 90; m.feather = 0.4
        var g = MaskGeometry(mask: m, size: size)
        let start = g.linearStart
        let end = g.linearEnd
        XCTAssertEqual(start.x, 400, accuracy: 1e-6)
        XCTAssertLessThan(start.y, end.y)
        // 拖終點：起點不動，中心、角度、羽化跟著變。
        g.moveLinear(end: true, to: CGPoint(x: 600, y: 500))
        XCTAssertEqual(g.linearStart.x, start.x, accuracy: 1e-6)
        XCTAssertEqual(g.linearStart.y, start.y, accuracy: 1e-6)
        XCTAssertEqual(g.linearEnd.x, 600, accuracy: 1e-6)
        XCTAssertEqual(g.linearEnd.y, 500, accuracy: 1e-6)
        XCTAssertNotEqual(g.mask.angle, 90)
        // 拖起點同理。
        let e = g.linearEnd
        g.moveLinear(end: false, to: CGPoint(x: 100, y: 100))
        XCTAssertEqual(g.linearEnd.x, e.x, accuracy: 1e-6)
        XCTAssertEqual(g.linearStart.y, 100, accuracy: 1e-6)
    }

    func testRadialEdgeAndFeather() {
        var m = MaskAdjustment(kind: .radial)
        m.centerX = 0.5; m.centerY = 0.5; m.radiusX = 0.3; m.radiusY = 0.3; m.angle = 0; m.feather = 0.5
        var g = MaskGeometry(mask: m, size: size)
        XCTAssertEqual(g.radialEdge.x, 400 + 0.3 * 800, accuracy: 1e-6)
        g.moveRadialEdge(to: CGPoint(x: 400 + 160, y: 300))
        XCTAssertEqual(g.mask.radiusX, 0.2, accuracy: 1e-9)
        XCTAssertEqual(g.mask.radiusY, 0.2, accuracy: 1e-9)
        // 羽化把手在副軸，離中心越近羽化越大。
        g.moveRadialFeather(to: CGPoint(x: 400, y: 300 + 30))
        XCTAssertEqual(g.mask.feather, 1 - 30 / (0.2 * 600), accuracy: 1e-9)
        g.moveCenter(to: CGPoint(x: 2000, y: -5))
        XCTAssertEqual(g.mask.centerX, 1)
        XCTAssertEqual(g.mask.centerY, 0)
    }
}
