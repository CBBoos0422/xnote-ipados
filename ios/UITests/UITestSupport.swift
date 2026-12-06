import XCTest

/// 每个流程明确设定方向，避免上一流程失败后遗留横屏状态。
@MainActor
func prepareUITestApp(_ app: XCUIApplication) {
    XCUIDevice.shared.orientation = ProcessInfo.processInfo.environment["TEST_ORIENTATION"] == "landscape" ? .landscapeLeft : .portrait
    app.launchEnvironment["MTL_DEBUG_LAYER"] = "1"
}

/// 通过系统触控编辑菜单替换文本，不依赖模拟器硬件键盘修饰键或点按后的光标位置。
@MainActor
func replaceUITestText(_ field: XCUIElement, with text: String, in app: XCUIApplication,
                       file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(field.waitForExistence(timeout: 5), file: file, line: line)
    field.tap()
    field.press(forDuration: 1)
    // 系统编辑菜单可随系统或应用语言显示；不同 runtime 分别暴露为 MenuItem 或 Button。
    let selectAll = app.descendants(matching: .any).matching(NSPredicate(
        format: "(elementType == %d OR elementType == %d) AND label IN %@",
        XCUIElement.ElementType.menuItem.rawValue, XCUIElement.ElementType.button.rawValue,
        ["Select All", "全选"])).firstMatch
    guard selectAll.waitForExistence(timeout: 5) else {
        XCTFail("System Select All action unavailable: \(app.debugDescription)", file: file, line: line)
        return
    }
    selectAll.tap()
    field.typeText(text)
    XCTAssertEqual(field.value as? String, text, file: file, line: line)
}
