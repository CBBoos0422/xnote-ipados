import XCTest

final class CanvasLayersTests: XCTestCase {
    @MainActor func testCanvasLayerVisibilityLockUndoAndReopen() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        prepareUITestApp(app)
        let language = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] ?? "en"
        app.launchArguments += ["--document-ui-testing", "-AppleLanguages", "(\(language))"]
        app.launch()
        XCTAssertTrue(app.buttons["library.createCanvas"].waitForExistence(timeout: 20))
        app.buttons["library.createCanvas"].tap()
        XCTAssertTrue(app.staticTexts["document.title"].waitForExistence(timeout: 20))
        let title = app.staticTexts["document.title"].label
        let page = app.descendants(matching: .any).matching(identifier: "document.page").firstMatch
        func ready(_ count: String, visible: Int) {
            expectation(for: NSPredicate(format: "value == %@ AND label CONTAINS %@ AND label CONTAINS %@", count, "visible:\(visible);", "canvas:true"), evaluatedWith: page)
            waitForExpectations(timeout: 20)
        }
        ready("0", visible: 0)
        XCTAssertFalse(app.buttons["document.addPage"].exists)
        app.buttons["test.storageReplay"].tap(); ready("1", visible: 1)
        app.buttons["document.layers"].tap()
        app.buttons["layers.add"].tap()
        let visibility = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND identifier != %@", "layers.visibility.", "layers.visibility.default")).firstMatch
        XCTAssertTrue(visibility.waitForExistence(timeout: 10))
        let layerID = String(visibility.identifier.dropFirst("layers.visibility.".count))
        app.buttons["test.storageReplay"].tap(); ready("2", visible: 2)
        visibility.tap(); ready("2", visible: 1)
        visibility.tap(); ready("2", visible: 2)
        let lock = app.buttons["layers.lock.\(layerID)"]
        lock.tap()
        app.buttons["test.storageReplay"].tap(); ready("2", visible: 2)
        app.buttons["layers.close"].tap() // 浮动工具栏可能位于图层面板下方，先关闭遮挡再撤销。
        app.buttons["document.undo"].tap() // 撤销锁定。
        app.buttons["test.storageReplay"].tap(); ready("3", visible: 3)
        app.buttons["document.undo"].tap(); ready("2", visible: 2)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "12-canvas-layers"; screenshot.lifetime = .keepAlways; add(screenshot)
        page.pinch(withScale: 1.5, velocity: 1)
        expectation(for: NSPredicate(format: "NOT label CONTAINS %@", "zoom:100;"), evaluatedWith: page); waitForExpectations(timeout: 15)
        let restoredZoom = page.label.components(separatedBy: ";")[1]
        app.buttons["document.save"].tap()
        expectation(for: NSPredicate(format: "label == %@", language == "zh-Hans" ? "已保存" : "Saved"), evaluatedWith: app.staticTexts["document.saveStatus"])
        waitForExpectations(timeout: 15)
        app.terminate(); app.launch()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "library.document.", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20)); row.tap(); ready("2", visible: 2)
        XCTAssertTrue(page.label.contains(restoredZoom + ";"))
        app.buttons["document.layers"].tap()
        XCTAssertTrue(app.buttons["layers.visibility.\(layerID)"].waitForExistence(timeout: 10))
    }
}
