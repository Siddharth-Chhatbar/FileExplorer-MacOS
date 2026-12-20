import AppKit
import XCTest

@MainActor
final class DetailsPaneUITests: XCTestCase {
    func testDetailsPaneTogglesPersistsAndShowsSingleMultipleAndFolderStates() throws {
        try withFixture { fixture in
            let app = makeApp(for: fixture)
            defer { app.terminate() }
            app.launch()

            let pane = app.descendants(matching: .any)["details-pane"].firstMatch
            let toggle = app.buttons["details-pane-toggle"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            XCTAssertFalse(pane.exists)

            toggle.click()
            XCTAssertTrue(pane.waitForExistence(timeout: 5))

            assertText("Subfolder", in: pane.descendants(matching: .any)["details-pane-title"].firstMatch)
            let items = pane.descendants(matching: .any)["details-pane-items"].firstMatch
            XCTAssertTrue(items.waitForExistence(timeout: 5))
            assertText("2 items", in: items)
            XCTAssertFalse(pane.buttons["details-pane-share"].exists)

            nameCell("photo.png", in: app).click()
            assertText("photo.png", in: pane.descendants(matching: .any)["details-pane-title"].firstMatch)
            let dimensions = pane.descendants(matching: .any)["details-pane-dimensions"].firstMatch
            XCTAssertTrue(dimensions.waitForExistence(timeout: 5))
            assertText("96 × 64", in: dimensions)
            XCTAssertTrue(pane.buttons["details-pane-share"].waitForExistence(timeout: 5))
            XCTAssertTrue(pane.buttons["details-pane-properties"].exists)

            app.typeKey(.downArrow, modifierFlags: .shift)
            let multiTitle = pane.descendants(matching: .any)["details-pane-title"].firstMatch
            waitForText("2 items selected", in: multiTitle)
            let combinedSize = pane.descendants(matching: .any)["details-pane-size"].firstMatch
            XCTAssertTrue(combinedSize.waitForExistence(timeout: 5))

            let details = app.outlines["folder-contents"]
            details.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).click()
            waitForText(fixture.root.lastPathComponent, in: pane.descendants(matching: .any)["details-pane-title"].firstMatch)
            let folderItems = pane.descendants(matching: .any)["details-pane-items"].firstMatch
            XCTAssertTrue(folderItems.waitForExistence(timeout: 5))
            waitForText("3 items", in: folderItems)

            let window = app.windows.firstMatch
            resize(window, to: 720)
            XCTAssertTrue(pane.exists)
            XCTAssertLessThanOrEqual(pane.frame.maxX, window.frame.maxX + 2)

            app.terminate()

            let relaunched = makeApp(for: fixture)
            defer { relaunched.terminate() }
            relaunched.launch()
            let relaunchedPane = relaunched.descendants(matching: .any)["details-pane"].firstMatch
            XCTAssertTrue(relaunchedPane.waitForExistence(timeout: 5))

            relaunched.menuBars.menuBarItems["View"].click()
            relaunched.menuItems["Toggle Details Pane"].click()
            XCTAssertTrue(relaunchedPane.waitForNonExistence(timeout: 5))

            relaunched.terminate()

            let afterHide = makeApp(for: fixture)
            defer { afterHide.terminate() }
            afterHide.launch()
            XCTAssertTrue(afterHide.buttons["details-pane-toggle"].waitForExistence(timeout: 5))
            XCTAssertFalse(afterHide.descendants(matching: .any)["details-pane"].firstMatch.exists)
        }
    }

    func testPropertiesOpensFromContextMenuAndDetailsPaneAndRestoresBrowserFocus() throws {
        try withFixture { fixture in
            let app = makeApp(for: fixture)
            defer { app.terminate() }
            app.launch()

            let toggle = app.buttons["details-pane-toggle"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            toggle.click()

            let pane = app.descendants(matching: .any)["details-pane"].firstMatch
            XCTAssertTrue(pane.waitForExistence(timeout: 5))

            nameCell("photo.png", in: app).click()
            waitForText("photo.png", in: pane.descendants(matching: .any)["details-pane-title"].firstMatch)
            pane.scroll(byDeltaX: 0, deltaY: -240)
            pane.buttons["details-pane-properties"].click()

            let sheet = app.descendants(matching: .any)["properties-sheet"].firstMatch
            XCTAssertTrue(sheet.waitForExistence(timeout: 5))
            waitForText("photo.png", in: sheet.descendants(matching: .any)["properties-name"].firstMatch)
            waitForText(fixture.imageURL.path, in: sheet.descendants(matching: .any)["properties-path"].firstMatch)
            waitForText("96 × 64", in: sheet.descendants(matching: .any)["properties-dimensions"].firstMatch)
            XCTAssertTrue(sheet.descendants(matching: .any)["properties-permissions"].firstMatch.waitForExistence(timeout: 5))
            XCTAssertTrue(sheet.descendants(matching: .any)["properties-default-app"].firstMatch.waitForExistence(timeout: 5))

            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

            app.typeKey(.downArrow, modifierFlags: [])
            waitForText("report.txt", in: pane.descendants(matching: .any)["details-pane-title"].firstMatch)

            nameCell("Subfolder", in: app).rightClick()
            clickMenuItem("Properties", in: app)
            XCTAssertTrue(sheet.waitForExistence(timeout: 5))
            waitForText("Subfolder", in: sheet.descendants(matching: .any)["properties-name"].firstMatch)
            waitForText("2 items", in: sheet.descendants(matching: .any)["properties-items"].firstMatch)
            sheet.buttons["properties-done"].click()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

            let details = app.outlines["folder-contents"]
            details.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).rightClick()
            clickMenuItem("Properties", in: app)
            XCTAssertTrue(sheet.waitForExistence(timeout: 5))
            waitForText(fixture.root.lastPathComponent, in: sheet.descendants(matching: .any)["properties-name"].firstMatch)
            waitForText("3 items", in: sheet.descendants(matching: .any)["properties-items"].firstMatch)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

            chooseLayout("Medium Icons", in: app)
            let grid = app.descendants(matching: .any)["folder-icon-grid"].firstMatch
            XCTAssertTrue(grid.waitForExistence(timeout: 5))

            let photoTile = grid.descendants(matching: .any)["photo.png"].firstMatch
            XCTAssertTrue(photoTile.waitForExistence(timeout: 5))
            photoTile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
            waitForText("photo.png", in: pane.descendants(matching: .any)["details-pane-title"].firstMatch)

            photoTile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).rightClick()
            clickMenuItem("Properties", in: app)
            XCTAssertTrue(sheet.waitForExistence(timeout: 5))
            waitForText("photo.png", in: sheet.descendants(matching: .any)["properties-name"].firstMatch)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

            app.typeKey(.rightArrow, modifierFlags: [])
            waitForText("report.txt", in: pane.descendants(matching: .any)["details-pane-title"].firstMatch)

            grid.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.85)).rightClick()
            clickMenuItem("Properties", in: app)
            XCTAssertTrue(sheet.waitForExistence(timeout: 5))
            waitForText(fixture.root.lastPathComponent, in: sheet.descendants(matching: .any)["properties-name"].firstMatch)
            sheet.buttons["properties-done"].click()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        }
    }

    private struct Fixture {
        let root: URL
        let imageURL: URL
        let preferencesSuite: String
    }

    private func withFixture(_ body: (Fixture) throws -> Void) throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory
            .resolvingSymlinksInPath()
            .appending(path: "DetailsPane-\(UUID().uuidString)", directoryHint: .isDirectory)
        let suite = "local.fileexplorer.uitests.\(UUID().uuidString)"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            preferences.removePersistentDomain(forName: suite)
            try? manager.removeItem(at: root)
        }
        let subfolder = root.appending(path: "Subfolder", directoryHint: .isDirectory)
        try manager.createDirectory(at: subfolder, withIntermediateDirectories: true)
        try Data("one".utf8).write(to: subfolder.appending(path: "inside.txt"))
        try Data("two".utf8).write(to: subfolder.appending(path: "other.txt"))
        try Data("hidden".utf8).write(to: subfolder.appending(path: ".hidden"))
        let imageURL = root.appending(path: "photo.png")
        try writePNG(width: 96, height: 64, to: imageURL)
        try Data(repeating: 66, count: 128).write(to: root.appending(path: "report.txt"))
        continueAfterFailure = false
        try body(Fixture(root: root, imageURL: imageURL, preferencesSuite: suite))
    }

    private func makeApp(for fixture: Fixture) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["FILE_EXPLORER_INITIAL_DIRECTORY"] = fixture.root.path
        app.launchEnvironment["FILE_EXPLORER_PREFERENCES_SUITE"] = fixture.preferencesSuite
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES", "-hasAcknowledgedAccessSetup", "YES"]
        return app
    }

    private func writePNG(width: Int, height: Int, to url: URL) throws {
        let bitmap = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        bitmap.setFillColor(red: 0.1, green: 0.5, blue: 0.8, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let representation = NSBitmapImageRep(cgImage: try XCTUnwrap(bitmap.makeImage()))
        try XCTUnwrap(representation.representation(using: .png, properties: [:])).write(to: url)
    }

    private func chooseLayout(_ title: String, in app: XCUIApplication) {
        let layout = app.descendants(matching: .any)["browse-layout"].firstMatch
        layout.click()
        layout.menuItems[title].click()
    }

    private func clickMenuItem(_ title: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate { _, _ in
            app.menuItems.matching(identifier: title).allElementsBoundByIndex.contains(where: \.isHittable)
        }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed, app.debugDescription, file: file, line: line)
        let item = app.menuItems.matching(identifier: title).allElementsBoundByIndex.first(where: \.isHittable)
            ?? app.menuItems[title].firstMatch
        item.click()
    }

    private func resize(_ window: XCUIElement, to width: CGFloat) {
        let edge = window.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: -1, dy: 0))
        let target = edge.withOffset(CGVector(dx: width - window.frame.width, dy: 0))
        edge.click(forDuration: 0.1, thenDragTo: target)
    }

    private func row(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.outlines["folder-contents"].descendants(matching: .outlineRow)
            .containing(.any, identifier: name).firstMatch
    }

    private func nameCell(_ name: String, in app: XCUIApplication) -> XCUICoordinate {
        row(name, in: app).cells.firstMatch.staticTexts[name]
            .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    }

    private func waitForText(_ expected: String, in element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate { _, _ in
            guard element.exists else { return false }
            let value = element.value as? String ?? ""
            return value.contains(expected) || element.label.contains(expected)
        }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed, element.debugDescription, file: file, line: line)
    }

    private func assertText(_ expected: String, in element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let value = element.value as? String ?? ""
        XCTAssertTrue(
            value.contains(expected) || element.label.contains(expected),
            "Expected \(expected) in value \(value) or label \(element.label).",
            file: file,
            line: line
        )
    }
}
