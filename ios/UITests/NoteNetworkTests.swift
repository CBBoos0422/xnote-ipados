import XCTest

final class NoteNetworkTests: XCTestCase {
    @MainActor func testChooserLinksBacklinksGraphAndRestart() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); prepareUITestApp(app)
        let language = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] ?? "en"
        app.launchArguments += ["--document-ui-testing", "-AppleLanguages", "(\(language))"]
        app.launch()
        let suffix = String(UUID().uuidString.prefix(6))
        let a = create(app, name: "Network-A-" + suffix, ink: true)
        let b = create(app, name: "Network-B-" + suffix, ink: false)
        let rowA = app.buttons["library.document." + a], rowB = app.buttons["library.document." + b]
        rowA.press(forDuration: 1); app.buttons["files.pin"].tap()
        app.buttons["library.scope.pinned"].tap()
        XCTAssertTrue(rowA.waitForExistence(timeout: 10)); XCTAssertFalse(rowB.exists)
        app.buttons["library.list"].tap(); XCTAssertTrue(rowA.exists)
        app.buttons["library.cards"].tap(); XCTAssertTrue(rowA.exists)
        app.buttons["library.scope.folder"].tap()
        capture("20-note-chooser")
        rowA.press(forDuration: 1); app.buttons["files.links"].tap()
        XCTAssertTrue(app.textFields["network.search"].waitForExistence(timeout: 5))
        app.textFields["network.search"].tap(); app.textFields["network.search"].typeText("Network-B-" + suffix)
        app.buttons["network.add." + b].tap()
        let outgoing = app.buttons["network.outgoing." + b]
        XCTAssertTrue(outgoing.waitForExistence(timeout: 10)); outgoing.tap()
        title(app, equals: "Network-B-" + suffix)
        connections(app, action: "document.links")
        let incoming = app.buttons["network.incoming." + a]
        XCTAssertTrue(incoming.waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["network.incoming.count"].label, "1")
        capture("21-note-backlinks")
        incoming.tap(); title(app, equals: "Network-A-" + suffix)
        let page = app.descendants(matching: .any).matching(identifier: "document.page").firstMatch
        expectation(for: NSPredicate(format: "value == %@", "1"), evaluatedWith: page); waitForExpectations(timeout: 15)
        connections(app, action: "document.network")
        XCTAssertTrue(app.buttons["network.local"].waitForExistence(timeout: 5)); app.buttons["network.local"].tap()
        let nodeA = app.buttons["network.node." + a], nodeB = app.buttons["network.node." + b]
        XCTAssertTrue(nodeA.waitForExistence(timeout: 10)); XCTAssertTrue(nodeB.exists)
        let before = nodeA.frame
        nodeA.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.1,
            thenDragTo: nodeA.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 35, dy: 70)))
        XCTAssertEqual(nodeA.frame.midX - before.midX, 35, accuracy: 8)
        XCTAssertEqual(nodeA.frame.midY - before.midY, 70, accuracy: 8)
        capture("22-note-network")
        nodeB.tap(); title(app, equals: "Network-B-" + suffix)
        app.buttons["document.close"].tap(); XCTAssertTrue(rowB.waitForExistence(timeout: 15))
        app.terminate(); app.launch()
        XCTAssertTrue(rowA.waitForExistence(timeout: 20))
        app.buttons["library.scope.pinned"].tap(); XCTAssertTrue(rowA.exists); XCTAssertFalse(rowB.exists)
        app.buttons["library.scope.folder"].tap()
        rowB.press(forDuration: 1); app.buttons["files.toTrash"].tap()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: rowB); waitForExpectations(timeout: 10)
        app.buttons["library.network"].tap()
        XCTAssertTrue(nodeA.waitForExistence(timeout: 10)); XCTAssertFalse(nodeB.exists)
        app.buttons["network.close"].tap(); app.buttons["library.scope.trash"].tap()
        XCTAssertTrue(rowB.waitForExistence(timeout: 10)); rowB.tap()
        app.buttons["library.scope.folder"].tap()
        rowA.press(forDuration: 1); app.buttons["files.links"].tap()
        XCTAssertTrue(outgoing.waitForExistence(timeout: 10))
        app.buttons["network.remove.outgoing." + b].tap()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: outgoing); waitForExpectations(timeout: 10)
        app.buttons["network.done"].tap()
    }
    @MainActor private func create(_ app: XCUIApplication, name: String, ink: Bool) -> String {
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 20)); app.buttons["library.create"].tap()
        let label = app.staticTexts["document.title"]
        XCTAssertTrue(label.waitForExistence(timeout: 15)); let old = label.label
        if ink { app.buttons["test.storageReplay"].tap() }
        app.buttons["document.close"].tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "library.document.", old)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15)); let identifier = row.identifier
        row.press(forDuration: 1); app.buttons["files.rename"].tap()
        let field = app.textFields["files.name"]; XCTAssertTrue(field.waitForExistence(timeout: 5))
        // 点击后的光标位置随系统和布局变化；通过真实键盘全选后替换，避免残留旧名称。
        field.tap(); field.typeKey("a", modifierFlags: .command); field.typeText(name)
        XCTAssertEqual(field.value as? String, name)
        app.buttons["files.save"].tap()
        expectation(for: NSPredicate(format: "label == %@", name), evaluatedWith: app.buttons[identifier]); waitForExpectations(timeout: 10)
        return String(identifier.dropFirst("library.document.".count))
    }
    @MainActor private func connections(_ app: XCUIApplication, action: String) {
        app.buttons[app.buttons["document.connections"].exists ? "document.connections" : "workspace.more"].tap()
        app.buttons[action].tap()
    }
    @MainActor private func title(_ app: XCUIApplication, equals value: String) {
        expectation(for: NSPredicate(format: "label == %@", value), evaluatedWith: app.staticTexts["document.title"])
        waitForExpectations(timeout: 15)
    }
    @MainActor private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
