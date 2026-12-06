import XCTest

/// 每个流程明确设定方向，避免上一流程失败后遗留横屏状态。
@MainActor
func prepareUITestApp(_ app: XCUIApplication) {
    XCUIDevice.shared.orientation = ProcessInfo.processInfo.environment["TEST_ORIENTATION"] == "landscape" ? .landscapeLeft : .portrait
    app.launchEnvironment["MTL_DEBUG_LAYER"] = "1"
}

/// 使用已聚焦输入框和软键盘逐键清空，避免修饰键、编辑菜单或混合退格/文字事件丢失。
@MainActor
func replaceUITestText(_ field: XCUIElement, with text: String, in app: XCUIApplication,
                       file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(field.waitForExistence(timeout: 5), file: file, line: line)
    guard let current = field.value as? String else {
        XCTFail("Expected a text field value", file: file, line: line)
        return
    }
    field.tap()
    // 键盘出现后重新读取控件坐标，点按文字右侧，避免键盘引发布局变化留下旧坐标。
    field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
    let delete = app.keyboards.keys["delete"]
    guard delete.waitForExistence(timeout: 5) else {
        XCTFail("Software keyboard delete key unavailable: \(app.debugDescription)", file: file, line: line)
        return
    }
    if current != field.placeholderValue {
        for _ in current { delete.tap() }
    }
    let cleared = field.value as? String
    guard cleared == "" || cleared == field.placeholderValue else {
        XCTFail("Name was not cleared: \(cleared ?? "<nil>")", file: file, line: line)
        return
    }
    field.typeText(text)
    XCTAssertEqual(field.value as? String, text, file: file, line: line)
}
