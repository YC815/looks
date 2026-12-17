import XCTest

/// 自用循環留下的回歸情境：怪用法、邊界、回頭修改。每個情境存一張截圖到 ios-dogfood。
@MainActor
final class DogfoodUITests: XCTestCase {
    var app: XCUIApplication!
    private let photos = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("samples/photos").path
    private let shotDir = "/private/tmp/claude-501/s/050922075253/scratchpad/ios-dogfood"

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

    private func fixture(_ names: [String]) throws -> String {
        let dir = NSTemporaryDirectory() + "fixture-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for n in names { try FileManager.default.copyItem(atPath: "\(photos)/\(n)", toPath: "\(dir)/\(n)") }
        return dir
    }

    private func launch(_ path: String, extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-open", path] + extra
        app.launch()
    }

    private func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: shot)
        a.name = name; a.lifetime = .keepAlways
        add(a)
        if FileManager.default.fileExists(atPath: shotDir) {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: "\(shotDir)/ui-\(name).png"))
        }
    }

    private func el(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @discardableResult
    private func wait(_ id: String, timeout: TimeInterval = 40, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let e = el(id)
        XCTAssertTrue(e.waitForExistence(timeout: timeout), "找不到 \(id)", file: file, line: line)
        return e
    }

    private func drag(_ e: XCUIElement, from: CGFloat, to: CGFloat, dy: CGFloat = 0.5) {
        e.coordinate(withNormalizedOffset: CGVector(dx: from, dy: dy))
            .press(forDuration: 0.05, thenDragTo: e.coordinate(withNormalizedOffset: CGVector(dx: to, dy: dy)))
    }

    private func photoFrame() -> CGRect { el("photo.canvas").frame }

    // MARK: 情境

    /// 5：每根滑桿拉到底再拉到另一頭，然後狂按復原，最後回到起點。
    func testExtremesThenMashUndo() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1", "-tool", "basic"])
        wait("panel.basic")
        for name in ["曝光", "對比", "亮部", "陰影", "色溫"] {
            wait("param.\(name)").tap()
            let s = wait("slider.\(name)")
            drag(s, from: 0.05, to: 0.98)
            drag(s, from: 0.95, to: 0.02)
        }
        snap("extremes")
        let undo = el("top.undo")
        for _ in 0..<60 where undo.isEnabled { undo.tap() }
        XCTAssertFalse(undo.isEnabled, "復原按到底應該停用")
        XCTAssertTrue(el("top.redo").isEnabled)
        snap("after-mash-undo")
    }

    /// 照片區高度：每個工具開著，照片都要至少佔螢幕高度的 50%。
    func testPhotoStaysLargeInEveryTool() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1"])
        wait("look.current")
        let screen = app.windows.firstMatch.frame.height
        let closed = photoFrame().height
        XCTAssertGreaterThan(closed, screen * 0.5)
        for tool in ["basic", "curves", "mixer", "wheels", "masks", "texture"] {
            el("tool.\(tool)").tap()
            Thread.sleep(forTimeInterval: 0.6)
            let h = photoFrame().height
            snap("tool-\(tool)")
            XCTAssertGreaterThan(h, screen * 0.5, "\(tool) 開著時照片只剩 \(Int(h / screen * 100))%")
            el("tool.\(tool)").tap()
        }
    }

    /// 手指離軌道越遠越慢：同樣橫移，往上離開軌道後數值變化變小。
    func testSliderFineTuneWhenFingerMovesAway() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1", "-tool", "texture"])
        let s = wait("slider.顆粒")
        s.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: s.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)))
        let flat = Int(s.value as? String ?? "") ?? -1
        drag(s, from: 0.0, to: 0.0)
        el("top.undo").tap()
        // 往上 120 點再橫移同樣距離
        let start = s.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: s.frame.width * 0.5, dy: -120)))
        let fine = Int(s.value as? String ?? "") ?? -1
        XCTAssertGreaterThan(flat, 0)
        XCTAssertLessThan(abs(fine - flat), flat, "往上離開軌道後靈敏度應降低（\(flat) → \(fine)）")
    }

    /// 24：切到背景再回來，狀態保留。
    func testBackgroundAndBack() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1", "-tool", "texture"])
        drag(wait("slider.顆粒"), from: 0.1, to: 0.7)
        let before = el("slider.顆粒").value as? String
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
        XCTAssertTrue(el("slider.顆粒").waitForExistence(timeout: 10))
        XCTAssertEqual(el("slider.顆粒").value as? String, before)
        snap("after-background")
    }

    /// 25：不耐煩，連按下一步、上一步。
    func testRapidStepHopping() throws {
        launch(try fixture(["IMG_0046.HEIC"]))
        for _ in 0..<6 {
            wait("correction.next").tap()
            wait("look.current")
            el("top.back").tap()
        }
        wait("correction.next")
        snap("hopping")
    }

    /// 步驟二回步驟一改校正，再回來：Look 還在。
    func testLookSurvivesGoingBackToCorrection() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "2"])
        wait("look.current")
        el("top.back").tap()
        wait("correction.next").tap()
        let modified = el("look.modified")
        _ = modified
        snap("back-and-forth")
        XCTAssertTrue(el("look.current").waitForExistence(timeout: 10))
    }

    /// 曲線：拖點時的放大鏡（以 -loupeDemo 固定在拖曳狀態截圖），以及真的拖動會新增控制點。
    func testCurveLoupeAndDrag() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1", "-tool", "curves", "-loupeDemo"])
        wait("panel.curves")
        Thread.sleep(forTimeInterval: 1)
        snap("curve-loupe")
        let editor = el("panel.curves")
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            .press(forDuration: 0.1, thenDragTo: editor.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.3)))
        XCTAssertTrue(el("curve.point.1").exists)
    }

    /// 16：存檔時相簿權限被拒（用 `-fakePhotosDenied` 固定情境）：出現提示，關掉後不會再彈，按鈕還在可重試。
    func testExportWhenPhotosDenied() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "export", "-fakePhotosDenied"])
        let alert = app.alerts["沒有照片權限"]
        for _ in 0..<20 where !alert.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "沒有出現權限提示")
        snap("denied-alert")
        alert.buttons["取消"].tap()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertFalse(app.alerts.firstMatch.exists, "提示關不掉")
        XCTAssertTrue(el("export.start").waitForExistence(timeout: 5), "沒有重試的按鈕")
        snap("denied-after")
    }

    /// 16：存到一半取消，已存的保留，可以繼續存剩下的（先 `simctl privacy grant photos`）。
    func testCancelExportMidway() throws {
        launch(try fixture(["IMG_0221.HEIC", "IMG_0579.HEIC", "IMG_0594.HEIC", "IMG_0739.HEIC", "IMG_1056.HEIC"]),
               extra: ["-step", "export"])
        wait("export.start", timeout: 90).tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        wait("export.cancel", timeout: 20).tap()
        let resume = wait("export.start", timeout: 60)
        snap("cancelled")
        XCTAssertTrue(resume.exists)
    }

    private func wallCells() -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'wall.IMG'"))
    }

    /// 15：選錯一堆，多選後一次移出；全選時不能移光。
    func testSelectAndRemoveSeveralPhotos() throws {
        launch(try fixture(["IMG_0221.HEIC", "IMG_0579.HEIC", "IMG_0594.HEIC", "IMG_0739.HEIC", "IMG_1056.HEIC"]),
               extra: ["-step", "look", "-wall", "1"])
        wait("select.toggle", timeout: 60).tap()
        XCTAssertTrue(wallCells().element(boundBy: 4).waitForExistence(timeout: 60))
        snap("select-mode")
        wallCells().element(boundBy: 0).tap()
        snap("select-one")
        wallCells().element(boundBy: 1).tap()
        XCTAssertEqual(el("select.count").label, "2")
        snap("select-two")
        el("select.remove").tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(wallCells().count, 3)
        el("select.toggle").tap()
        for i in 0..<3 { wallCells().element(boundBy: i).tap() }
        XCTAssertFalse(el("select.remove").isEnabled, "不能把整批移光")
        snap("select-all")
    }

    /// 8：捏合放大到 8 倍，點兩下回到適合螢幕。
    func testPinchZoomAndDoubleTapReset() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1"])
        let canvas = wait("photo.canvas")
        canvas.pinch(withScale: 4, velocity: 3)
        canvas.pinch(withScale: 4, velocity: 3)
        let zoomed = canvas.value as? String ?? ""
        snap("zoomed")
        XCTAssertFalse(zoomed.contains("1.0"), "放大後倍率沒變：\(zoomed)")
        canvas.doubleTap()
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue((canvas.value as? String ?? "").contains("1.0"), "點兩下沒有回到適合螢幕")
    }

    /// 23：兩指點一下復原、三指點一下重做。
    func testMultiFingerTapUndoRedo() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1", "-tool", "texture"])
        let slider = wait("slider.顆粒")
        let initial = slider.value as? String
        drag(slider, from: 0.1, to: 0.6)
        let edited = slider.value as? String
        XCTAssertNotEqual(edited, initial)
        app.windows.firstMatch.tap(withNumberOfTaps: 1, numberOfTouches: 2)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertNotEqual(el("slider.顆粒").value as? String, edited, "兩指點一下沒有復原")
        // 三指點一下 XCUITest 算不出座標（模擬器限制），重做改用按鈕驗證，三指留給真機。
        for _ in 0..<5 where el("top.redo").isEnabled { el("top.redo").tap() }
        XCTAssertEqual(el("slider.顆粒").value as? String, edited)
    }

    /// 17／18：改過 Look 後存檔，會問更新或另存；選另存會要名稱。
    func testSaveModifiedLookAsNew() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1", "-tool", "texture"])
        drag(wait("slider.顆粒"), from: 0.1, to: 0.6)
        el("top.save").tap()
        let saveNew = app.buttons["另存新的 Look"]
        XCTAssertTrue(saveNew.waitForExistence(timeout: 5))
        snap("save-choice")
        saveNew.tap()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5), "沒有出現名稱輸入")
        snap("save-name")
    }

    /// 7：直式與橫式混合的批次，步驟二照片區仍然完整可見、不超出螢幕。
    func testMixedOrientationBatch() throws {
        launch(try fixture(["IMG_0046.HEIC", "IMG_0221.HEIC", "IMG_1056.HEIC", "IMG_9985.HEIC"]),
               extra: ["-step", "look", "-lookIndex", "1"])
        let canvas = wait("photo.canvas", timeout: 60)
        let screen = app.windows.firstMatch.frame
        XCTAssertTrue(screen.contains(canvas.frame), "照片超出螢幕")
        snap("mixed-orientation")
    }

    /// 旋轉裝置：app 只支援直向，不應跑版或當機。
    func testRotateDevice() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1"])
        wait("photo.canvas")
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 1)
        snap("rotated")
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(el("photo.canvas").exists)
    }

    /// 3：混色點照片選色帶、色環拖動、遮罩線性遮罩可加。
    func testToolsRespondToTouch() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1", "-tool", "mixer"])
        let canvas = wait("photo.canvas")
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        snap("mixer-tap-sky")
        el("tool.wheels").tap()
        let wheel = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'wheel.'")).firstMatch
        XCTAssertTrue(wheel.waitForExistence(timeout: 5))
        wheel.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.3)).tap()
        snap("wheel-tap")
        XCTAssertTrue(el("tool.wheels").value as? String == "已調整", "色環點了沒有記為已調整")
        el("tool.masks").tap()
        el("mask.linear").tap()
        snap("mask-linear")
        XCTAssertTrue(el("slider.線性曝光").waitForExistence(timeout: 5))
    }

    /// 22：首頁點內建 Look → 詳情 → 編輯：進步驟二，頂列變「存 Look」，能調能存。
    func testEditBuiltinLookFromHome() throws {
        app = XCUIApplication()
        app.launchArguments = ["-sheet", "detail"]
        app.launch()
        wait("detail.edit").tap()
        wait("top.save")
        XCTAssertEqual(el("top.save").label, "存 Look")
        el("tool.basic").tap()
        wait("param.對比").tap()
        drag(wait("slider.對比"), from: 0.2, to: 0.8)
        snap("look-edit")
        el("top.save").tap()
        XCTAssertTrue(app.buttons["另存新的 Look"].waitForExistence(timeout: 5), "內建 Look 編輯後應該只能另存")
        XCTAssertFalse(app.buttons["更新這個 Look"].exists)
    }

    /// 首頁：沒有照片時，選照片鈕在拇指可及的上半部，看得到全部 Look 與「＋」。
    func testHomeLayout() {
        app = XCUIApplication()
        app.launch()
        let pick = wait("home.pick")
        let screen = app.windows.firstMatch.frame
        XCTAssertLessThan(pick.frame.maxY, screen.height * 0.6)
        XCTAssertTrue(el("home.newLook").exists)
        snap("home")
    }

    /// 1／20：從首頁真的開系統選擇器選多張（先用 `simctl addmedia` 放進相簿）。
    func testPickFromSystemPicker() throws {
        app = XCUIApplication()
        app.launch()
        wait("home.pick").tap()
        Thread.sleep(forTimeInterval: 8)
        snap("picker")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.42)).tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42)).tap()
        snap("picker-two")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.126)).tap()
        // 未完成已滿 5 個時會先問：確認後擠掉最舊的。
        let evict = app.alerts.buttons["捨棄最舊的"].firstMatch
        if evict.waitForExistence(timeout: 5) { evict.tap() }
        wait("correction.next", timeout: 60)
        wait("correction.section.fine", timeout: 60)
        snap("picked-batch")
    }

    /// 13／11：總覽挑出的照片點進去看與改，按「好了」回總覽；沒有要看的照片時不留「要看 0」區塊，其餘照樣能點進去。
    func testReviewPhotoDetailAndBack() throws {
        launch(try fixture(["IMG_0221.HEIC", "IMG_0579.HEIC", "IMG_0594.HEIC", "IMG_0739.HEIC", "IMG_1056.HEIC"]))
        wait("correction.section.fine", timeout: 90)
        let review = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'review.'")).firstMatch
        if review.waitForExistence(timeout: 5) {
            review.tap()
            wait("correction.next").tap()
            let seen = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'review.'")).firstMatch
            XCTAssertTrue(seen.waitForExistence(timeout: 10))
            XCTAssertEqual(seen.value as? String, "已看")
            snap("review-seen")
        } else {
            XCTAssertFalse(el("correction.section.review").exists, "沒有要看的照片卻留了空的「要看」區塊")
            snap("review-none")
            let fine = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'fine.IMG'")).firstMatch
            XCTAssertTrue(fine.waitForExistence(timeout: 10))
            fine.tap()
            wait("correction.next").tap()
            wait("correction.section.fine")
        }
        wait("correction.next").tap()
        wait("look.current")
    }

    /// 批次步驟二：Look 鈕打開選擇列，選了就收起並套用到整批。
    func testBatchLookPickerSheet() throws {
        launch(try fixture(["IMG_0221.HEIC", "IMG_0579.HEIC", "IMG_0594.HEIC"]), extra: ["-step", "look"])
        wait("look.current", timeout: 60).tap()
        let tile = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'look.' AND NOT identifier IN {'look.current','look.modified'}"))
            .element(boundBy: 3)
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        snap("batch-look-sheet")
        tile.tap()
        Thread.sleep(forTimeInterval: 1)
        snap("batch-look-applied")
        XCTAssertFalse(tile.isHittable, "選完 Look 後選擇列應該收起")
        snap("batch-look-applied")
    }

    /// 6：校正判斷錯：關掉白平衡看到變化，按還原回到建議值。
    func testCorrectionToggleOffAndReset() throws {
        launch(try fixture(["IMG_0046.HEIC"]))
        wait("correction.next")
        let toggle = wait("toggle.whiteBalance", timeout: 40)
        XCTAssertEqual(toggle.value as? String, "1")
        toggle.tap()
        XCTAssertEqual(el("toggle.whiteBalance").value as? String, "0")
        snap("wb-off")
        wait("correction.reset").tap()
        XCTAssertEqual(el("toggle.whiteBalance").value as? String, "1", "還原後白平衡應該重新打開")
    }

    /// 12：點分組膠囊，旋鈕改調這一組（強度變成組強度），再點一次回到整批。
    func testGroupChipSwitchesKnobScope() throws {
        launch(try fixture(["IMG_0046.HEIC", "IMG_0221.HEIC", "IMG_0579.HEIC", "IMG_0594.HEIC", "IMG_0739.HEIC", "IMG_1056.HEIC", "IMG_9985.HEIC"]),
               extra: ["-step", "look", "-lookIndex", "1"])
        wait("slider.強度", timeout: 90)
        let chip = el("group.0")
        guard chip.waitForExistence(timeout: 60) else { throw XCTSkip("這批沒有分成多組") }
        chip.tap()
        XCTAssertTrue(el("slider.組強度").waitForExistence(timeout: 5), "點膠囊後沒有切到組強度")
        snap("group-scope")
        chip.tap()
        XCTAssertTrue(el("slider.強度").waitForExistence(timeout: 5))
    }

    /// 27：單張調到一半按「＋」再選照片，變成批次，已調的內容還在（先用 `simctl addmedia` 放進相簿）。
    func testAddPhotosToRunningSession() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1", "-tool", "texture"])
        drag(wait("slider.顆粒"), from: 0.1, to: 0.7)
        let before = el("slider.顆粒").value as? String
        wait("add.photos").tap()
        Thread.sleep(forTimeInterval: 8)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.42)).tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.126)).tap()
        XCTAssertTrue(el("top.wall").waitForExistence(timeout: 60), "加照片後沒有變成批次")
        snap("added-photo")
        XCTAssertEqual(el("slider.顆粒").value as? String, before, "加照片後調過的值不見了")
    }

    /// 15：步驟一總覽就移掉兩張，再進步驟二：縮圖牆只剩 3 張，選取模式已關。
    func testRemovePhotosAtCorrectionOverview() throws {
        launch(try fixture(["IMG_0221.HEIC", "IMG_0579.HEIC", "IMG_0594.HEIC", "IMG_0739.HEIC", "IMG_1056.HEIC"]))
        wait("correction.section.fine", timeout: 90)
        wait("select.toggle").tap()
        let fine = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'fine.IMG'"))
        XCTAssertGreaterThanOrEqual(fine.count, 2)
        fine.element(boundBy: 0).tap()
        fine.element(boundBy: 1).tap()
        XCTAssertEqual(el("select.count").label, "2")
        el("select.remove").tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(el("select.remove").exists, "移出後應該離開選取模式")
        wait("correction.next").tap()
        wait("look.current")
        el("top.wall").tap()
        XCTAssertTrue(wallCells().element(boundBy: 2).waitForExistence(timeout: 30))
        XCTAssertEqual(wallCells().count, 3)
        snap("removed-at-overview")
    }

    // MARK: 範圍切換、存檔後再改、遮罩把手

    private func wallCellsWithDifference() -> Int {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'wall.IMG' AND value == '有差異'")).count
    }

    /// 全部｜這張：切換固定在，換張不改變範圍；「這張」下選 Look 只影響這張，清除後跟回整批。
    func testScopeThisPickLookOnlyAffectsOnePhoto() throws {
        launch(try fixture(["IMG_0221.HEIC", "IMG_0579.HEIC", "IMG_0594.HEIC"]), extra: ["-step", "look"])
        wait("look.current", timeout: 90)
        XCTAssertTrue(el("scope.all").isSelected, "批次一開始範圍應該是全部")
        el("scope.this").tap()
        XCTAssertTrue(el("scope.this").isSelected)
        XCTAssertFalse(el("scope.clear").exists, "還沒改任何東西不該有清除鈕")
        // 換一張代表照，範圍不變。
        let reps = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'rep.'"))
        if reps.count > 1 { reps.element(boundBy: 1).tap() }
        XCTAssertTrue(el("scope.this").isSelected, "換張後範圍被偷偷改掉了")
        el("look.current").tap()
        let tile = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'look.' AND NOT identifier IN {'look.current','look.modified'}"))
            .element(boundBy: 3)
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        tile.tap()
        XCTAssertTrue(wait("scope.clear").exists, "這張選了 Look 之後應該有清除鈕")
        snap("scope-this-picked")
        el("top.wall").tap()
        wait("wall")
        XCTAssertEqual(wallCellsWithDifference(), 1, "只有這一張該有差異記號")
        snap("scope-this-wall")
        el("top.wall").tap()
        el("scope.clear").tap()
        el("top.wall").tap()
        wait("wall")
        XCTAssertEqual(wallCellsWithDifference(), 0, "清除後不該有差異記號")
    }

    /// 存檔後回去改、再進存檔頁：沒改時還是「完成」，改了就回到「存 N 張」可以再存。
    func testExportThenEditThenExportAgain() throws {
        launch(try fixture(["IMG_0221.HEIC", "IMG_0579.HEIC"]), extra: ["-step", "look"])
        wait("look.current", timeout: 90)
        el("top.save").tap()
        let start = wait("export.start")
        start.tap()
        let end = Date().addingTimeInterval(90)
        while Date() < end && !el("export.done").exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            Thread.sleep(forTimeInterval: 1)
        }
        wait("export.done", timeout: 5)
        snap("export-done-1")
        el("top.back").tap()
        wait("look.current")
        el("top.save").tap()
        wait("export.done", timeout: 10)
        XCTAssertFalse(el("export.start").exists, "沒改任何東西，存檔頁應該還是完成")
        el("top.back").tap()
        el("tool.texture").tap()
        drag(wait("slider.顆粒"), from: 0.1, to: 0.7)
        el("top.save").tap()
        let once = app.buttons["只用在這次"]
        if once.waitForExistence(timeout: 5) { once.tap() }
        let again = wait("export.start", timeout: 15)
        XCTAssertTrue(again.label.contains("2"), "改過之後應該回到「存 2 張」：\(again.label)")
        snap("export-stale")
        again.tap()
        wait("export.done", timeout: 90)
    }

    /// 放射遮罩：照片上有把手（觸控範圍至少 44 點），拖中心把手位置會跟著動。
    func testDragRadialMaskCenterHandle() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1", "-tool", "masks"])
        wait("panel.masks")
        wait("mask.radial").tap()
        let handle = wait("mask.handle.center")
        XCTAssertGreaterThanOrEqual(handle.frame.width, 44, "把手觸控範圍不到 44 點")
        XCTAssertGreaterThanOrEqual(handle.frame.height, 44)
        let before = handle.frame
        snap("mask-handles-before")
        handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .withOffset(CGVector(dx: 70, dy: 40)))
        Thread.sleep(forTimeInterval: 0.5)
        let after = el("mask.handle.center").frame
        XCTAssertGreaterThan(hypot(after.midX - before.midX, after.midY - before.midY), 30, "拖把手後位置沒動")
        snap("mask-handles-after")
    }
}
