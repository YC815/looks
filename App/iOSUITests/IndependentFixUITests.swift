import XCTest

/// 獨立測試報告（out/dogfood/independent-ios.md）的回歸：每個測試對應報告編號。
@MainActor
final class IndependentFixUITests: XCTestCase {
    var app: XCUIApplication!
    private let photos = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("samples/photos").path
    private let shotDir = "/private/tmp/claude-501/s/050922075253/scratchpad/ios-fix"

    override func setUp() {
        continueAfterFailure = false
        addUIInterruptionMonitor(withDescription: "photos") { alert in
            for label in ["允許完整取用", "Allow Full Access"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
    }

    /// 系統的相簿權限提示：點畫面觸發中斷監看器，直到「完成」出現。
    private func allowPhotosIfAsked(timeout: TimeInterval = 40) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end && !el("export.done").exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            Thread.sleep(forTimeInterval: 1)
        }
    }

    private func fixture(_ names: [String]) throws -> String {
        let dir = NSTemporaryDirectory() + "fixture-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for n in names { try FileManager.default.copyItem(atPath: "\(photos)/\(n)", toPath: "\(dir)/\(n)") }
        return dir
    }

    private func launch(_ path: String?, extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = (path.map { ["-open", $0] } ?? []) + extra
        app.launch()
    }

    private func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: shot)
        a.name = name; a.lifetime = .keepAlways
        add(a)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: "\(shotDir)/ui-\(name).png"))
    }

    private func el(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @discardableResult
    private func wait(_ id: String, timeout: TimeInterval = 40, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let e = el(id)
        XCTAssertTrue(e.waitForExistence(timeout: timeout), "找不到 \(id)", file: file, line: line)
        return e
    }

    /// #3：比較按鈕。步驟二點一下＝顯示「沒套 Look」，再點一下＝關。混色工具開著也一樣。
    func testCompareButtonTogglesInLookStep() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1", "-tool", "mixer"])
        wait("photo.canvas")
        let button = wait("compare.button")
        let badge = app.staticTexts["沒套 Look"]
        XCTAssertFalse(badge.exists)
        button.tap()
        XCTAssertTrue(badge.waitForExistence(timeout: 3), "點比較鈕後沒出現「沒套 Look」")
        snap("compare-on")
        button.tap()
        XCTAssertTrue(badge.waitForNonExistence(timeout: 3))
    }

    /// #3：步驟一的比較鈕顯示原圖。
    func testCompareButtonInCorrection() throws {
        launch(try fixture(["IMG_0046.HEIC"]))
        let button = wait("compare.button")
        XCTAssertTrue(app.staticTexts["校正前"].waitForExistence(timeout: 10), "分隔線沒標哪邊是校正前")
        snap("correction-split")
        button.tap()
        XCTAssertTrue(app.staticTexts["原圖"].waitForExistence(timeout: 3))
    }

    private func drag(_ e: XCUIElement, from: CGFloat, to: CGFloat) {
        e.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: e.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.5)))
    }

    /// #6 #7 #17：Look 改過才出現「存成 Look」；命名框一出現鍵盤就在，第一下點「儲存」就存；預設名不是「我的 Look 1」。
    func testSaveLookEntryAndNaming() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1", "-tool", "basic"])
        wait("panel.basic")
        XCTAssertFalse(el("savelook.button").exists, "沒改動時不該出現存成 Look")
        wait("param.對比").tap()
        drag(wait("slider.對比"), from: 0.5, to: 0.8)
        el("tool.basic").tap()
        let save = wait("savelook.button")
        snap("savelook-entry")
        save.tap()
        let field = app.textFields["saveLook.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3), "命名框出現時鍵盤沒有就緒")
        let name = field.value as? String ?? ""
        XCTAssertFalse(name.hasPrefix("我的 Look"), "預設名稱太籠統：\(name)")
        XCTAssertFalse(name.isEmpty)
        snap("savelook-alert")
        el("saveLook.save").tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 3))
        XCTAssertFalse(el("savelook.button").waitForExistence(timeout: 2), "存好後 Look 已是乾淨的，不該還有存成 Look")
        XCTAssertEqual(el("top.step").value as? String, "2 / 3 Look", "只存 Look 不該跳去存檔頁")
    }

    /// #2：再開一批，舊的未完成還在，首頁並排列出。
    func testUnfinishedSessionsAreKept() throws {
        launch(try fixture(["IMG_0046.HEIC"]))
        wait("top.back").tap()
        XCTAssertTrue(wait("home.unfinished.0").exists)
        app.terminate()
        launch(try fixture(["IMG_0221.HEIC"]))
        wait("top.back").tap()
        XCTAssertTrue(wait("home.unfinished.1").exists, "第二批不該蓋掉第一批")
        snap("home-two-unfinished")
    }

    /// #8：存完後改了東西再進存檔頁：標明已存過，按鈕寫「再存」；存完畫面寫出相簿名（#25）。
    func testResaveIsExplicit() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "export", "-lookIndex", "1"])
        allowPhotosIfAsked()
        wait("export.done", timeout: 90)
        XCTAssertTrue(el("export.album").exists, "完成畫面沒寫存到哪個相簿")
        snap("export-done")
        // 回 Look 步驟改一下，再進存檔頁。
        el("top.back").tap()
        wait("panel.knobs")
        el("param.冷暖").tap()
        drag(wait("slider.冷暖"), from: 0.5, to: 0.8)
        el("top.save").tap()
        let once = app.buttons["只用在這次"]
        if once.waitForExistence(timeout: 2) { once.tap() }
        XCTAssertTrue(wait("export.alreadySaved").exists)
        snap("export-resave")
    }

    /// 補測：回步驟一改校正，再進 Look，Look 還在。
    func testBackToCorrectionKeepsLook() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "2"])
        let name = wait("look.current").label
        el("top.back").tap()
        wait("correction.next").tap()
        XCTAssertEqual(wait("look.current").label, name)
    }

    /// 補測：復原後重做回到原值。
    func testRedoRestoresValue() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "2", "-tool", "texture"])
        let s = wait("slider.顆粒")
        drag(s, from: 0.1, to: 0.7)
        let edited = s.value as? String
        el("top.undo").tap()
        XCTAssertNotEqual(s.value as? String, edited)
        el("top.redo").tap()
        XCTAssertEqual(s.value as? String, edited)
    }

    /// 補測：縮圖牆選取、點進單張。
    func testWallSelectAndOpen() throws {
        launch(try fixture(["IMG_0221.HEIC", "IMG_0579.HEIC", "IMG_0594.HEIC"]), extra: ["-step", "look", "-wall", "1"])
        wait("wall")
        el("select.toggle").tap()
        el("wall.IMG_0221").tap()
        el("wall.IMG_0579").tap()
        snap("wall-selected")
        el("select.toggle").tap()
        el("wall.IMG_0594").tap()
        XCTAssertTrue(wait("photo.canvas").exists)
    }

    /// 補測：Look 詳情的複製、刪除；編輯進調整畫面。
    func testLookDetailDuplicateEditDelete() throws {
        launch(nil, extra: ["-sheet", "detail"])
        let before = wait("detail.name").label
        wait("detail.duplicate").tap()
        let copy = app.descendants(matching: .any)["detail.name"].firstMatch
        XCTAssertTrue(NSPredicate(format: "label == %@", "\(before) 副本").evaluate(with: copy) || copy.waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 1)
        let copyName = el("detail.name").value as? String ?? el("detail.name").label
        XCTAssertTrue(copyName.hasPrefix("\(before) 副本"), "複製的名稱：\(copyName)")
        snap("detail-copy")
        el("detail.edit").tap()
        XCTAssertTrue(wait("top.save").exists)
        XCTAssertEqual(el("top.save").label, "存 Look")
        el("top.back").tap()
        // 刪掉剛複製的
        wait("home.pick")
        app.swipeUp()
        wait("home.look.\(copyName)").tap()
        wait("detail.delete").tap()
        let confirms = app.buttons.matching(NSPredicate(format: "label == %@", "刪除"))
        XCTAssertTrue(confirms.element(boundBy: 1).waitForExistence(timeout: 3), "沒出現刪除確認")
        confirms.element(boundBy: confirms.count - 1).tap()
        XCTAssertTrue(el("home.look.\(copyName)").waitForNonExistence(timeout: 5))
    }

    /// 補測：20 張整批存檔。
    func testTwentyPhotoExport() throws {
        let all = try FileManager.default.contentsOfDirectory(atPath: photos).filter { !$0.hasPrefix(".") }.sorted().prefix(20)
        launch(try fixture(Array(all)), extra: ["-step", "export"])
        wait("export.start", timeout: 120).tap()
        allowPhotosIfAsked(timeout: 400)
        wait("export.done", timeout: 400)
        snap("export-20-done")
    }
}
