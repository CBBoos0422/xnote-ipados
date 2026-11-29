import XCTest

/// 操作真实应用入口，不把测试回放当作真实 Pencil 或文件提供者验收。
final class ProbeNavigationTests: XCTestCase {
    @MainActor
    func testSwitchTabsAndRelaunch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        if let language = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] {
            app.launchArguments += ["-AppleLanguages", "(\(language))"]
        }
        XCUIDevice.shared.orientation = ProcessInfo.processInfo.environment["TEST_ORIENTATION"] == "landscape" ? .landscapeLeft : .portrait
        app.launch()
        XCTAssertTrue(app.staticTexts["probe.input.title"].waitForExistence(timeout: 20))
        capture("01-input")
        app.buttons["probe.tab.pdf"].tap()
        XCTAssertTrue(app.staticTexts["probe.pdf.title"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["probe.pdf.open"].isEnabled)
        XCTAssertFalse(app.buttons["probe.pdf.previous"].isEnabled)
        XCTAssertFalse(app.buttons["probe.pdf.next"].isEnabled)
        capture("02-pdf-empty")
        app.buttons["probe.tab.input"].tap()
        XCTAssertTrue(app.staticTexts["probe.input.title"].waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["probe.input.title"].waitForExistence(timeout: 20))
        capture("03-relaunch")
    }

    @MainActor
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
