import XCTest

final class LibraryBackupTests: XCTestCase {
    @MainActor func testExportReviewRestoreSwitchBackAndReopen() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); prepareUITestApp(app)
        let language = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] ?? "en"
        app.launchArguments += ["--document-ui-testing", "--pdf-ui-testing", "--backup-ui-testing", "-AppleLanguages", "(\(language))"]
        app.launch()
        XCTAssertTrue(app.buttons["test.importPDF"].waitForExistence(timeout: 20)); app.buttons["test.importPDF"].tap()
        let title = app.staticTexts["document.title"]; XCTAssertTrue(title.waitForExistence(timeout: 30)); let original = title.label
        let page = app.descendants(matching: .any).matching(identifier: "document.page").firstMatch
        func ready(_ count: String) {
            expectation(for: NSPredicate(format: "value == %@ AND label CONTAINS %@", count, "pdf:true"), evaluatedWith: page)
            waitForExpectations(timeout: 20)
        }
        // 标题出现不代表 PDF 画布已就绪；先确认回放与保存，再检验备份是否保留内容。
        ready("0"); app.buttons["test.storageReplay"].tap(); ready("1")
        app.buttons["document.save"].tap()
        expectation(for: NSPredicate(format: "label == %@", language == "zh-Hans" ? "已保存" : "Saved"), evaluatedWith: app.staticTexts["document.saveStatus"])
        waitForExpectations(timeout: 15)
        app.buttons["document.close"].tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "library.document.", original)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15)); let rowID = row.identifier
        app.buttons["library.transfer"].tap()
        XCTAssertTrue(app.buttons["backup.export"].waitForExistence(timeout: 10)); capture("23-library-transfer")
        app.buttons["backup.export"].tap(); status(app, "backup.exported")
        app.buttons["test.reviewBackup"].tap()
        XCTAssertTrue(app.staticTexts["backup.summary"].waitForExistence(timeout: 20)); capture("24-library-restore")
        app.buttons["backup.cancel"].tap()
        XCTAssertTrue(app.buttons["test.stageBackupInbox"].waitForExistence(timeout: 10)); app.buttons["test.stageBackupInbox"].tap()
        let received = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH %@", "wifi.filename.")).firstMatch
        XCTAssertTrue(received.waitForExistence(timeout: 10))
        let receivedID = String(received.identifier.dropFirst("wifi.filename.".count))
        XCTAssertTrue(app.staticTexts["wifi.size." + receivedID].exists)
        // 这是接收结果夹具，只验证预览和移除确认，不计为真实 Wi-Fi/文件提供者验收。
        let reviewReceived = app.buttons["wifi.import." + receivedID]
        if !reviewReceived.isHittable { app.scrollViews.firstMatch.swipeUp() }
        capture("25-transfer-inbox"); reviewReceived.tap()
        XCTAssertTrue(app.buttons["backup.cancel"].waitForExistence(timeout: 10)); app.buttons["backup.cancel"].tap()
        let discard = app.buttons["wifi.discard." + receivedID]
        XCTAssertTrue(discard.waitForExistence(timeout: 10)); discard.tap()
        let cancelDiscard = app.alerts.buttons.matching(identifier: "wifi.cancelDiscard").firstMatch
        XCTAssertTrue(cancelDiscard.waitForExistence(timeout: 10)); cancelDiscard.tap()
        XCTAssertTrue(received.exists); discard.tap()
        let confirmDiscard = app.alerts.buttons.matching(identifier: "wifi.confirmDiscard").firstMatch
        XCTAssertTrue(confirmDiscard.waitForExistence(timeout: 10)); confirmDiscard.tap()
        XCTAssertTrue(app.staticTexts["wifi.emptyInbox"].waitForExistence(timeout: 10), app.staticTexts["backup.status"].label); XCTAssertFalse(received.exists)
        if !app.buttons["test.reviewBackup"].isHittable { app.scrollViews.firstMatch.swipeDown() }
        app.buttons["test.reviewBackup"].tap()
        XCTAssertTrue(app.buttons["backup.confirm"].waitForExistence(timeout: 15)); app.buttons["backup.confirm"].tap()
        status(app, "backup.restored"); app.buttons["backup.done"].tap()
        let restored = app.buttons[rowID]; XCTAssertTrue(restored.waitForExistence(timeout: 15)); restored.tap()
        XCTAssertTrue(page.waitForExistence(timeout: 15))
        ready("1")
        app.buttons["test.verifyPortable"].tap()
        expectation(for: NSPredicate(format: "label == %@", "valid"), evaluatedWith: app.staticTexts["test.portableEvidence"]); waitForExpectations(timeout: 20)
        app.buttons["document.close"].tap(); XCTAssertTrue(restored.waitForExistence(timeout: 15))
        restored.press(forDuration: 1); app.buttons["files.rename"].tap()
        let field = app.textFields["files.name"]; XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap()
        // 点击落点不保证光标在末尾；先通过真实键盘全选，再替换完整名称。
        field.typeKey("a", modifierFlags: .command); field.typeText("Restored copy")
        XCTAssertEqual(field.value as? String, "Restored copy")
        app.buttons["files.save"].tap()
        expectation(for: NSPredicate(format: "label == %@", "Restored copy"), evaluatedWith: app.buttons[rowID]); waitForExpectations(timeout: 10)
        app.buttons["library.transfer"].tap(); XCTAssertTrue(app.buttons["backup.previous"].waitForExistence(timeout: 10))
        app.buttons["backup.previous"].tap()
        // iPad 的系统确认弹层会将 SwiftUI 按钮暴露为父子两个辅助功能节点。
        let confirmPrevious = app.sheets.buttons.matching(identifier: "backup.confirmPrevious").firstMatch
        XCTAssertTrue(confirmPrevious.waitForExistence(timeout: 10)); confirmPrevious.tap()
        status(app, "backup.restored")
        app.buttons["backup.done"].tap(); XCTAssertTrue(app.buttons[rowID].waitForExistence(timeout: 15)); XCTAssertEqual(app.buttons[rowID].label, original)
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons[rowID].waitForExistence(timeout: 20)); XCTAssertEqual(app.buttons[rowID].label, original)
    }
    @MainActor private func status(_ app: XCUIApplication, _ key: String) {
        let chinese = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] == "zh-Hans"
        let expected: String
        if key == "backup.exported" {
            expected = chinese ? "备份已生成。请通过分享面板保存到“文件”或传到另一台设备。" : "Backup created. Save it to Files or send it to another device using the share sheet."
        } else { expected = chinese ? "笔记库已切换，关联与收藏已恢复。" : "Library switched. Links and favorites restored." }
        expectation(for: NSPredicate(format: "label == %@", expected), evaluatedWith: app.staticTexts["backup.status"])
        waitForExpectations(timeout: 30)
    }
    @MainActor private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
