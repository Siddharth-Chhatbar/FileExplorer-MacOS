import XCTest

@MainActor
final class ExplorerUITests: XCTestCase {
    func testNavigationKeepsPathRowsHistoryAndTableFocusInSync() throws {
        try withExplorer { app, root in
            let a = root.appending(path: "A")
            let nested = a.appending(path: "Nested")
            let c = root.appending(path: "C")
            let path = app.textFields["explorer-path"]
            let back = app.buttons["Back"]
            let forward = app.buttons["Forward"]

            assertPath(root, in: path)
            XCTAssertFalse(back.isEnabled)
            XCTAssertFalse(forward.isEnabled)

            app.buttons["A"].click()
            assertPath(a, in: path)
            XCTAssertTrue(row("Nested", in: app).exists)
            XCTAssertTrue(back.isEnabled)
            back.click()
            assertPath(root, in: path)
            forward.click()
            assertPath(a, in: path)
            app.typeKey(.return, modifierFlags: [])
            assertPath(nested, in: path)
            XCTAssertTrue(row("inside.txt", in: app).exists)
            XCTAssertFalse(forward.isEnabled)

            app.typeKey(.leftArrow, modifierFlags: .option)
            assertPath(a, in: path)
            XCTAssertTrue(row("Nested", in: app).exists)
            XCTAssertTrue(forward.isEnabled)
            app.typeKey(.rightArrow, modifierFlags: .option)
            assertPath(nested, in: path)
            XCTAssertTrue(row("inside.txt", in: app).exists)
            XCTAssertFalse(forward.isEnabled)

            app.typeKey(.leftArrow, modifierFlags: .option)
            submit(c, in: app)
            assertPath(c, in: path)
            XCTAssertFalse(forward.isEnabled)
            XCTAssertEqual(selectedNames(in: app), ["1.txt"])

            submit(root.appending(path: "Missing"), in: app)
            XCTAssertTrue(app.descendants(matching: .any)["path-error"].firstMatch.waitForExistence(timeout: 3))
            XCTAssertEqual(names(in: app), files)
            XCTAssertTrue(back.isEnabled)
            XCTAssertFalse(forward.isEnabled)
            app.typeKey(.escape, modifierFlags: [])
            assertPath(c, in: path)
            XCTAssertFalse(app.descendants(matching: .any)["path-error"].firstMatch.exists)
            app.typeKey(.downArrow, modifierFlags: [])
            XCTAssertEqual(selectedNames(in: app), ["2.txt"])

            app.typeKey(.upArrow, modifierFlags: .option)
            assertPath(root, in: path)
            app.typeKey(.delete, modifierFlags: [])
            assertPath(c, in: path)
            XCTAssertEqual(names(in: app), files)
        }
    }

    func testSelectionFollowsFilesThroughHeaderSortAndPathEditingOwnsTextKeys() throws {
        try withExplorer { app, root in
            let path = app.textFields["explorer-path"]
            let c = root.appending(path: "C")
            submit(c, in: app)
            assertPath(c, in: path)
            XCTAssertEqual(names(in: app), files)

            nameCell("2.txt", in: app).click()
            app.typeKey(.downArrow, modifierFlags: .shift)
            app.typeKey(.downArrow, modifierFlags: .shift)
            app.typeKey(.upArrow, modifierFlags: .shift)
            XCTAssertEqual(selectedNames(in: app), ["2.txt", "3.txt"])
            XCUIElement.perform(withKeyModifiers: .command) {
                nameCell("5.txt", in: app).click()
            }
            let selection: Set<String> = ["2.txt", "3.txt", "5.txt"]
            XCTAssertEqual(selectedNames(in: app), selection)

            let name = nameHeader(in: app)
            name.click()
            XCTAssertEqual(names(in: app), Array(files.reversed()))
            XCTAssertEqual(selectedNames(in: app), selection)
            name.click()
            XCTAssertEqual(names(in: app), files)
            XCTAssertEqual(selectedNames(in: app), selection)

            app.typeKey("l", modifierFlags: .command)
            path.typeText(root.path + "/Z")
            app.typeKey(.leftArrow, modifierFlags: [])
            app.typeText("C")
            app.typeKey(.forwardDelete, modifierFlags: [])
            assertPath(c, in: path)
            app.typeKey(.leftArrow, modifierFlags: .option)
            assertPath(c, in: path)
            XCTAssertEqual(selectedNames(in: app), selection)

            app.typeKey("a", modifierFlags: .command)
            app.typeText(root.appending(path: "B").path)
            app.typeKey(.return, modifierFlags: [])
            assertPath(root.appending(path: "B"), in: path)
            XCTAssertTrue(row("File with spaces.txt", in: app).exists)

            app.typeKey(.leftArrow, modifierFlags: .option)
            assertPath(c, in: path)
            app.typeKey("a", modifierFlags: .command)
            XCTAssertEqual(selectedNames(in: app), Set(files))
        }
    }

    func testDoubleClickOpensTheClickedFolder() throws {
        try withExplorer { app, root in
            let path = app.textFields["explorer-path"]
            assertPath(root, in: path)
            nameCell("B", in: app).doubleClick()
            assertPath(root.appending(path: "B"), in: path)
            XCTAssertTrue(row("File with spaces.txt", in: app).exists)
        }
    }

    private let files = (1...5).map { "\($0).txt" }

    private func withExplorer(_ test: (XCUIApplication, URL) throws -> Void) throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let app = XCUIApplication()
        defer {
            app.terminate()
            try? manager.removeItem(at: root)
        }
        for directory in ["A/Nested", "B", "C"] {
            try manager.createDirectory(at: root.appending(path: directory), withIntermediateDirectories: true)
        }
        try Data().write(to: root.appending(path: "A/Nested/inside.txt"))
        try Data().write(to: root.appending(path: "B/File with spaces.txt"))
        try Data().write(to: root.appending(path: "C/.hidden"))
        try manager.createSymbolicLink(at: root.appending(path: "B/Link"), withDestinationURL: root.appending(path: "A"))
        for (offset, name) in files.enumerated() {
            let url = root.appending(path: "C/\(name)")
            try Data(count: offset + 1).write(to: url)
            try manager.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(offset) * 3600)], ofItemAtPath: url.path)
        }
        app.launchEnvironment["FILE_EXPLORER_INITIAL_DIRECTORY"] = root.path
        app.launchEnvironment["FILE_EXPLORER_SIDEBAR_DIRECTORY"] = root.appending(path: "A").path
        continueAfterFailure = false
        app.launch()
        try test(app, root)
    }

    private func submit(_ directory: URL, in app: XCUIApplication) {
        app.typeKey("l", modifierFlags: .command)
        app.typeText(directory.path)
        app.typeKey(.return, modifierFlags: [])
    }

    private func assertPath(_ directory: URL, in field: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = ContinuousClock.now + .seconds(10)
        var value = field.value as? String
        while value != directory.path, ContinuousClock.now < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            value = field.value as? String
        }
        if value != directory.path { value = field.value as? String }
        XCTAssertEqual(value, directory.path, file: file, line: line)
    }

    private func detailRows(in app: XCUIApplication) -> XCUIElementQuery {
        app.outlines["folder-contents"].descendants(matching: .outlineRow)
    }

    private func row(_ name: String, in app: XCUIApplication) -> XCUIElement {
        detailRows(in: app).containing(.any, identifier: name).firstMatch
    }

    private func nameHeader(in app: XCUIApplication) -> XCUICoordinate {
        app.buttons["Name"].coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
    }

    private func nameCell(_ name: String, in app: XCUIApplication) -> XCUICoordinate {
        row(name, in: app).cells.firstMatch.staticTexts[name]
            .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    }

    private func names(in app: XCUIApplication) -> [String] {
        detailRows(in: app).allElementsBoundByIndex.map(name)
    }

    private func selectedNames(in app: XCUIApplication) -> Set<String> {
        Set(detailRows(in: app).allElementsBoundByIndex.filter(\.isSelected).map(name))
    }

    private func name(of row: XCUIElement) -> String {
        row.cells.firstMatch.descendants(matching: .any).allElementsBoundByIndex
            .first(where: { !$0.identifier.isEmpty })?.identifier ?? ""
    }
}
