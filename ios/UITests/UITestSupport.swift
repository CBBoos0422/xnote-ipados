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
    typeUITestName(field, text: text, file: file, line: line)
    XCTAssertEqual(field.value as? String, text, file: file, line: line)
    XCTAssertTrue(app.buttons["files.save"].isEnabled, file: file, line: line)
}

/// 每个键盘事件只发送一次，确认界面接收该字符后再输入下一字符；丢字立即失败，不补字重试。
@MainActor
func typeUITestName(_ field: XCUIElement, text: String,
                    file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(field.waitForExistence(timeout: 5), file: file, line: line)
    let initial = field.value as? String
    guard initial == "" || initial == field.placeholderValue else {
        XCTFail("Expected an empty name field: \(initial ?? "<nil>")", file: file, line: line)
        return
    }
    field.tap()
    var expected = ""
    for character in text {
        field.typeText(String(character))
        expected.append(character)
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: field)
        guard XCTWaiter.wait(for: [visible], timeout: 5) == .completed else {
            XCTFail("Keyboard input mismatch: expected \(expected), received \(field.value as? String ?? "<nil>")", file: file, line: line)
            return
        }
    }
}
