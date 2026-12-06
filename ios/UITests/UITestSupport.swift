import XCTest

/// 每个流程明确设定方向，避免上一流程失败后遗留横屏状态。
@MainActor
func prepareUITestApp(_ app: XCUIApplication) {
    XCUIDevice.shared.orientation = ProcessInfo.processInfo.environment["TEST_ORIENTATION"] == "landscape" ? .landscapeLeft : .portrait
    app.launchEnvironment["MTL_DEBUG_LAYER"] = "1"
}

/// 通过用户可见的清空按钮替换名称，独立验证清空、空名称禁用和真实键盘输入。
@MainActor
func replaceUITestText(_ field: XCUIElement, with text: String, in app: XCUIApplication,
                       file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(field.waitForExistence(timeout: 5), file: file, line: line)
    let clear = app.buttons["files.clearName"]
    XCTAssertTrue(clear.waitForExistence(timeout: 5), file: file, line: line)
    XCTAssertTrue(clear.isEnabled, file: file, line: line)
    clear.tap()
    let cleared = field.value as? String
    guard cleared == "" || cleared == field.placeholderValue else {
        XCTFail("Name was not cleared: \(cleared ?? "<nil>")", file: file, line: line)
        return
    }
    XCTAssertFalse(app.buttons["files.save"].isEnabled, file: file, line: line)
    field.tap()
    field.typeText(text)
    XCTAssertEqual(field.value as? String, text, file: file, line: line)
    XCTAssertTrue(app.buttons["files.save"].isEnabled, file: file, line: line)
}
