import XCTest

/// 单独 scheme 的线上只读联调。只允许在专门创建的空白模拟器中操作本地收藏和测试照片。
@MainActor
final class GalleryFlowTests: XCTestCase {
    /// 记录真实渲染结果，便于核对手机、平板和窗口变化。
    private func capture(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    /// 从本机入口出发，验证空库切换、成品保存和跨启动收藏。
    func testPublicGallery() throws {
        #if targetEnvironment(simulator)
        let name = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? ""
        try XCTSkipUnless(name.hasPrefix("YunYu-Check-"), "请使用 YunYu-Check- 开头的专用空白模拟器")
        #else
        throw XCTSkip("不在真机自动操作相册")
        #endif
        continueAfterFailure = false
        let app = XCUIApplication()
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        app.launch()
        let alternative = app.buttons["gallery.alternative"]
        let cards = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'work.'"))
        if alternative.waitForExistence(timeout: 8) {
            capture("Empty")
            alternative.tap()
        }
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 25))
        // 等待异步海报渲染后再记录截图，按可见位置选取最上方的作品。
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let first = try XCTUnwrap(cards.allElementsBoundByIndex.filter(\.isHittable)
            .min { $0.frame.minY < $1.frame.minY })
        let id = first.identifier
        capture("Gallery")
        first.tap()
        let save = app.buttons["viewer.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 25))
        let preview = app.buttons["viewer.image"]
        if app.buttons["下一张"].exists {
            let counter = app.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]+ / [0-9]+'")).firstMatch
            let initial = counter.label
            preview.swipeLeft()
            XCTAssertNotEqual(counter.label, initial)
            app.buttons["上一张"].tap()
            XCTAssertTrue(counter.wait(for: \.label, toEqual: initial, timeout: 4))
            XCTAssertTrue(save.waitForExistence(timeout: 25))
        }
        preview.tap()
        XCTAssertTrue(preview.wait(for: \.label, toEqual: "显示操作", timeout: 3))
        preview.tap()
        XCTAssertTrue(save.waitForExistence(timeout: 4))
        let heart = app.buttons["viewer.heart"]
        XCTAssertTrue(heart.waitForExistence(timeout: 4))
        if heart.label == "收藏壁纸" { heart.tap() }
        XCTAssertTrue(heart.wait(for: \.label, toEqual: "取消收藏", timeout: 4))
        capture("Detail")
        let fit = app.buttons["viewer.fit"]
        fit.tap()
        XCTAssertTrue(fit.wait(for: \.label, toEqual: "查看完整图片", timeout: 3))
        capture("Fill")
        fit.tap()
        save.tap()
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = system.alerts.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "允许", "Allow Access to All Photos", "Allow Adding Photos Only", "仅允许添加照片"])).firstMatch
        if allow.waitForExistence(timeout: 4) { allow.tap() }
        let saved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS '已保存'"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 120), .completed)
        capture("Saved")
        app.buttons["viewer.export"].tap()
        let share = app.descendants(matching: .any).matching(NSPredicate(
            format: "label BEGINSWITH '存储到' OR label IN %@", ["拷贝", "Copy", "Save to Files"]
        )).firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 35))
        capture("Share")
        app.terminate()
        app.launch()
        navigate("收藏", in: app)
        XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 6))
        capture("Favorites")
        app.buttons[id].tap()
        XCTAssertTrue(save.waitForExistence(timeout: 20))
        heart.tap()
        app.buttons["关闭预览"].tap()
        XCTAssertTrue(app.staticTexts["还没有收藏"].waitForExistence(timeout: 6))
        navigate("全部壁纸", in: app)
        XCTAssertTrue(app.textFields["gallery.search"].waitForExistence(timeout: 6))
    }

    /// 兼容手机底部标签页及不同窗口尺寸下的 iPad 侧栏。
    private func navigate(_ title: String, in app: XCUIApplication) {
        let item = app.buttons[title].firstMatch
        let label = app.staticTexts[title].firstMatch
        if !item.waitForExistence(timeout: 2) && !label.exists {
            app.navigationBars.buttons.firstMatch.tap()
        }
        if item.exists { item.tap() } else { label.tap() }
    }
}
