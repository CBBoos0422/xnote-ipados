import XCTest

final class WorkspaceTests: XCTestCase {
    @MainActor
    func testFloatingToolsAndSidebarSwitchPreserveNotes() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        prepareUITestApp(app)
        let language = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] ?? "en"
        let landscape = ProcessInfo.processInfo.environment["TEST_ORIENTATION"] == "landscape"
        XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
        app.launchArguments += ["--document-ui-testing", "--disable-debounce-testing", "-AppleLanguages", "(\(language))"]
        app.launch()
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 20))
        capture("07-workspace-home")
        XCTAssertFalse(app.buttons["probe.tab.input"].exists)
        app.buttons["library.scope.recent"].tap()
        XCTAssertTrue(app.buttons["library.scope.recent"].isSelected)
        let search = app.textFields["library.search"]
        search.tap(); search.typeText("missing-" + UUID().uuidString)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "library.emptyState").firstMatch.waitForExistence(timeout: 5))
        app.buttons["library.clearSearch"].tap()
        app.buttons["library.scope.folder"].tap()
        app.buttons["library.create"].tap()
        let title = app.staticTexts["document.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        for id in ["tool.pen", "brush.settings", "document.undo", "workspace.focus", "document.addPage"] {
            let button = app.buttons[id]
            XCTAssertTrue(button.waitForExistence(timeout: 5), id)
            XCTAssertGreaterThanOrEqual(button.frame.width, 56, id)
            XCTAssertGreaterThanOrEqual(button.frame.height, 56, id)
            XCTAssertTrue(app.frame.contains(button.frame), id)
        }
        let first = title.label
        let page = app.descendants(matching: .any).matching(identifier: "document.page").firstMatch
        func count(_ value: String) {
            expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: page)
            waitForExpectations(timeout: 15)
        }
        count("0")
        // 除紧凑文档栏和系统安全区外，画布不再被三行工具与底栏挤占。
        XCTAssertGreaterThan(page.frame.height / app.frame.height, 0.85)
        app.buttons["test.storageReplay"].tap()
        count("1")
        page.pinch(withScale: 1.3, velocity: 1)
        expectation(for: NSPredicate(format: "NOT label CONTAINS %@", "zoom:100;"), evaluatedWith: page)
        waitForExpectations(timeout: 10)
        func zoom() throws -> Int {
            let field = try XCTUnwrap(page.label.split(separator: ";").first { $0.hasPrefix("zoom:") })
            return try XCTUnwrap(Int(field.dropFirst(5)))
        }
        let originalZoom = try zoom()
        let regularHeight = page.frame.height
        let handle = app.descendants(matching: .any).matching(identifier: "workspace.drag.tools").firstMatch
        XCTAssertTrue(handle.exists)
        handle.doubleTap()
        let expandedWidth = handle.frame.union(app.buttons["document.redo"].frame).width
        app.buttons["workspace.collapseTools"].tap()
        XCTAssertTrue(app.buttons["workspace.expandTools"].isHittable)
        XCTAssertFalse(app.buttons["tool.pen"].exists)
        XCTAssertLessThan(handle.frame.union(app.buttons["document.redo"].frame).width, expandedWidth)
        app.buttons["workspace.focus"].tap()
        XCTAssertTrue(app.buttons["workspace.exitFocus"].waitForExistence(timeout: 5))
        XCTAssertFalse(title.exists)
        XCTAssertFalse(app.buttons["document.addPage"].exists)
        count("1")
        XCTAssertGreaterThan(page.frame.height, regularHeight + 40)
        XCTAssertEqual(Double(try zoom()), Double(originalZoom), accuracy: 1)
        app.buttons["test.storageReplay"].tap(); count("2")
        app.buttons["document.undo"].tap(); count("1")
        app.buttons["document.redo"].tap(); count("2")
        capture("18-workspace-focus")
        app.buttons["workspace.exitFocus"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, first)
        app.buttons["document.undo"].tap(); count("1")
        XCTAssertEqual(Double(try zoom()), Double(originalZoom), accuracy: 1)
        app.buttons["workspace.expandTools"].tap()
        XCTAssertTrue(app.buttons["tool.pen"].isHittable)
        let before = handle.frame
        handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.40)))
        XCTAssertGreaterThan(handle.frame.midY, before.midY + 40)
        XCTAssertTrue(app.frame.contains(handle.frame.union(app.buttons["document.redo"].frame)), "Dragged toolbar must remain inside the window")
        let moved = handle.frame
        XCTAssertTrue(app.buttons["tool.pen"].isHittable)
        capture("08-workspace-floating-tools")
        app.buttons["workspace.sidebarToggle"].tap()
        capture("09-workspace-sidebar")
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["workspace.hideSidebar"].exists)
        XCTAssertTrue(app.textFields["library.search"].exists)
        app.buttons["library.create"].tap()
        expectation(for: NSPredicate(format: "label != %@", first), evaluatedWith: title)
        waitForExpectations(timeout: 15)
        let second = title.label
        count("0")
        app.buttons["test.storageReplay"].tap()
        count("1")
        app.buttons["workspace.sidebarToggle"].tap()
        let firstRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "library.document.", first)).firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: 5))
        firstRow.tap()
        expectation(for: NSPredicate(format: "label == %@", first), evaluatedWith: title)
        waitForExpectations(timeout: 15)
        count("1")
        XCTAssertFalse(app.buttons["library.create"].exists)
        XCTAssertEqual(handle.frame.midY, moved.midY, accuracy: 4)
        app.terminate(); app.launch()
        let secondRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "library.document.", second)).firstMatch
        XCTAssertTrue(secondRow.waitForExistence(timeout: 20))
        secondRow.tap()
        count("1") // 关闭定时保存后，侧栏切换仍必须把第二份笔记落盘。
        XCTAssertEqual(handle.frame.midY, moved.midY, accuracy: 4)
        XCUIDevice.shared.orientation = landscape ? .portrait : .landscapeLeft
        expectation(for: NSPredicate { _, _ in (app.frame.width > app.frame.height) == !landscape }, evaluatedWith: app)
        waitForExpectations(timeout: 10)
        // 先刷新旋转后的屏幕/AX 快照，再等待两块工具栏完成布局。
        // 仅等待笔按钮“存在”不能证明底部翻页栏已迁移到新的窗口坐标。
        capture("rotation-layout-refresh")
        let pen = app.buttons["tool.pen"], addPage = app.buttons["document.addPage"]
        let pageHandle = app.descendants(matching: .any).matching(identifier: "workspace.drag.pages").firstMatch
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            pen.exists && addPage.exists && pageHandle.exists && pen.isHittable && addPage.isHittable &&
            app.frame.contains(handle.frame.union(app.buttons["document.redo"].frame)) &&
            app.frame.contains(pageHandle.frame.union(addPage.frame))
        }, object: app)
        let rotationResult = XCTWaiter.wait(for: [settled], timeout: 10)
        XCTAssertEqual(rotationResult, .completed, "Window: \(app.frame), tool grip: \(handle.frame), redo: \(app.buttons["document.redo"].frame), page grip: \(pageHandle.frame), add page: \(addPage.frame), hittable: \(addPage.isHittable)")
        capture("10-workspace-rotated")
        // 可触达性之外，实际点击并撤销，验证旋转后仍能编辑且原笔迹没有丢失。
        addPage.tap()
        expectation(for: NSPredicate(format: "label == %@", "2/2"), evaluatedWith: app.staticTexts["document.pageNumber"])
        waitForExpectations(timeout: 10); count("0")
        app.buttons["document.undo"].tap()
        expectation(for: NSPredicate(format: "label == %@", "1/1"), evaluatedWith: app.staticTexts["document.pageNumber"])
        waitForExpectations(timeout: 10); count("1")
        handle.doubleTap()
        XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
    }
    @MainActor private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
