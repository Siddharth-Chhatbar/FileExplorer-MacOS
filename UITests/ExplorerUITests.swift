import AppKit
import XCTest

@MainActor
final class ExplorerUITests: XCTestCase {
    func testRecentSearchesAndLocationsCanBeReusedAfterRelaunchAndClearedInSettings() throws {
        try withExplorer { app, root in
            let folder = root.appending(path: "B")
            let path = app.textFields["explorer-path"]
            let search = app.textFields["explorer-search"]
            let recentLocations = app.descendants(matching: .any)["recent-locations"].firstMatch
            let recentSearches = app.descendants(matching: .any)["recent-searches"].firstMatch

            assertPath(root, in: path)
            submit(folder, in: app)
            XCTAssertTrue(row("File with spaces.txt", in: app).waitForExistence(timeout: 5))
            app.typeKey("f", modifierFlags: .command)
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            app.typeText("spaces")
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(row("File with spaces.txt", in: app).waitForExistence(timeout: 5))

            app.terminate()
            app.launch()
            assertPath(root, in: path)
            recentLocations.click()
            let savedLocation = recentLocations.menuItems.firstMatch
            XCTAssertTrue(savedLocation.waitForExistence(timeout: 5))
            XCTAssertTrue(savedLocation.isEnabled)
            savedLocation.click()
            XCTAssertTrue(row("File with spaces.txt", in: app).waitForExistence(timeout: 5))
            assertPath(folder, in: path)

            app.typeKey("f", modifierFlags: .command)
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            recentSearches.click()
            let savedSearch = recentSearches.menuItems.firstMatch
            XCTAssertTrue(savedSearch.waitForExistence(timeout: 5))
            XCTAssertTrue(savedSearch.isEnabled)
            savedSearch.click()
            assertText("spaces", in: search)
            XCTAssertTrue(row("File with spaces.txt", in: app).waitForExistence(timeout: 5))

            app.typeKey(",", modifierFlags: .command)
            let clear = app.buttons["clear-history"]
            XCTAssertTrue(clear.waitForExistence(timeout: 5))
            clear.click()
            app.typeKey("w", modifierFlags: .command)
            XCTAssertTrue(clear.waitForNonExistence(timeout: 5))
            let back = app.buttons["Back"]
            XCTAssertTrue(back.isEnabled)
            back.click()
            assertPath(root, in: path)

            app.terminate()
            app.launch()
            assertPath(root, in: path)
            recentLocations.click()
            XCTAssertTrue(savedLocation.waitForExistence(timeout: 5))
            XCTAssertFalse(savedLocation.isEnabled)
            app.typeKey(.escape, modifierFlags: [])
            app.typeKey("f", modifierFlags: .command)
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            recentSearches.click()
            XCTAssertTrue(savedSearch.waitForExistence(timeout: 5))
            XCTAssertFalse(savedSearch.isEnabled)
            app.typeKey(.escape, modifierFlags: [])
        }
    }

    func testFirstLaunchCanSkipAccessSetupAndFindItInSettingsAfterRelaunch() throws {
        try withExplorer(accessSetupAcknowledged: false) { app, root in
            let skip = app.buttons["continue-without-full-disk-access"]
            let openSettings = app.buttons["open-full-disk-access-settings"]
            let settingsPath = app.staticTexts["filesystem-access-settings-path"]
            let path = app.textFields["explorer-path"]
            let a = root.appending(path: "A")

            XCTAssertTrue(skip.waitForExistence(timeout: 5))
            XCTAssertTrue(openSettings.isEnabled)
            assertText("System Settings → Privacy & Security → Full Disk Access", in: settingsPath)
            skip.click()
            XCTAssertTrue(skip.waitForNonExistence(timeout: 5))
            assertPath(root, in: path)
            app.buttons["A"].click()
            assertPath(a, in: path)
            XCTAssertTrue(row("Nested", in: app).exists)

            app.terminate()
            app.launch()
            assertPath(root, in: path)
            XCTAssertFalse(skip.exists)
            app.buttons["A"].click()
            assertPath(a, in: path)

            app.typeKey(",", modifierFlags: .command)
            XCTAssertTrue(openSettings.waitForExistence(timeout: 5))
            XCTAssertTrue(openSettings.isEnabled)
            assertText("System Settings → Privacy & Security → Full Disk Access", in: settingsPath)
            XCTAssertFalse(skip.exists)
        }
    }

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

    func testTabsKeepHistorySortAndSelectionAndCloseOneAtATime() throws {
        try withExplorer { app, root in
            let a = root.appending(path: "A")
            let b = root.appending(path: "B")
            let c = root.appending(path: "C")
            let path = app.textFields["explorer-path"]
            let tabs = app.buttons.matching(identifier: "browser-tab")
            let fileMenu = app.menuBars.menuBarItems["File"]
            let window = app.windows.firstMatch

            assertPath(root, in: path)
            app.buttons["A"].click()
            assertPath(a, in: path)
            submit(b, in: app)
            assertPath(b, in: path)
            nameCell("File with spaces.txt", in: app).click()
            XCTAssertEqual(selectedNames(in: app), ["File with spaces.txt"])

            app.typeKey("l", modifierFlags: .command)
            app.typeText(root.appending(path: "Unsubmitted").path)
            app.typeKey("t", modifierFlags: .command)
            assertPath(b, in: path)
            XCTAssertEqual(tabs.count, 2)
            XCTAssertFalse(app.buttons["Back"].isEnabled)
            submit(c, in: app)
            assertPath(c, in: path)
            nameHeader(in: app).click()
            XCTAssertEqual(names(in: app), Array(files.reversed()))
            nameCell("4.txt", in: app).click()

            tabs.matching(NSPredicate(format: "label == %@", "B")).firstMatch.click()
            assertPath(b, in: path)
            XCTAssertEqual(selectedNames(in: app), ["File with spaces.txt"])
            app.typeKey(.leftArrow, modifierFlags: .option)
            assertPath(a, in: path)
            XCTAssertEqual(names(in: app), ["Nested"])

            tabs.matching(NSPredicate(format: "label == %@", "C")).firstMatch.click()
            assertPath(c, in: path)
            XCTAssertEqual(names(in: app), Array(files.reversed()))
            XCTAssertEqual(selectedNames(in: app), ["4.txt"])

            fileMenu.click()
            fileMenu.menuItems["New Tab"].click()
            XCTAssertEqual(tabs.count, 3)
            assertPath(c, in: path)
            XCTAssertEqual(names(in: app), files)
            fileMenu.click()
            fileMenu.menuItems["Close Tab"].click()
            XCTAssertEqual(tabs.count, 2)
            XCTAssertEqual(names(in: app), Array(files.reversed()))

            app.typeKey("l", modifierFlags: .command)
            app.typeKey("w", modifierFlags: .command)
            assertPath(a, in: path)
            XCTAssertEqual(tabs.count, 1)
            XCTAssertTrue(window.exists)
            app.typeKey("w", modifierFlags: .command)
            if !app.wait(for: .notRunning, timeout: 2) {
                XCTAssertTrue(window.waitForNonExistence(timeout: 5))
            }
        }
    }

    func testSearchStaysWithinTheFolderAndEachTabRestoresItsOwnQuery() throws {
        try withExplorer { app, root in
            let a = root.appending(path: "A")
            let nested = a.appending(path: "Nested")
            let b = root.appending(path: "B")
            for path in ["A/Report.txt", "A/Nested/report-draft.txt", "A/Nested/needle.txt", "B/report.txt"] {
                try Data().write(to: root.appending(path: path))
            }
            let bulk = a.appending(path: "Bulk")
            try FileManager.default.createDirectory(at: bulk, withIntermediateDirectories: false)
            for index in 0..<10_000 {
                try Data().write(to: bulk.appending(path: "bulk-\(index).txt"))
            }

            let path = app.textFields["explorer-path"]
            let search = app.textFields["explorer-search"]
            let tabButtons = app.buttons.matching(identifier: "browser-tab")
            assertPath(root, in: path)
            app.buttons["A"].click()
            assertPath(a, in: path)
            nameCell("Report.txt", in: app).click()
            app.typeKey("l", modifierFlags: .command)
            app.typeKey("f", modifierFlags: .command)
            app.typeText("report")
            XCTAssertTrue(row("report-draft.txt", in: app).waitForExistence(timeout: 5))
            XCTAssertEqual(Set(names(in: app)), ["Report.txt", "report-draft.txt"])
            assertText(a.path, in: row("Report.txt", in: app).staticTexts["search-containing-folder"])
            assertText(nested.path, in: row("report-draft.txt", in: app).staticTexts["search-containing-folder"])

            app.typeKey("a", modifierFlags: .command)
            app.typeText("bulk")
            app.typeKey("a", modifierFlags: .command)
            app.typeText("needle")
            XCTAssertTrue(row("needle.txt", in: app).waitForExistence(timeout: 5))
            XCTAssertEqual(names(in: app), ["needle.txt"])

            app.typeKey("t", modifierFlags: .command)
            assertPath(a, in: path)
            XCTAssertFalse(search.exists)
            submit(b, in: app)
            assertPath(b, in: path)
            app.typeKey("f", modifierFlags: .command)
            app.typeText("report")
            XCTAssertTrue(row("report.txt", in: app).waitForExistence(timeout: 5))
            XCTAssertEqual(names(in: app), ["report.txt"])

            tabButtons.matching(NSPredicate(format: "label == %@", "A")).firstMatch.click()
            assertText("needle", in: search)
            XCTAssertEqual(names(in: app), ["needle.txt"])
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(search.waitForNonExistence(timeout: 5))
            XCTAssertEqual(names(in: app), ["Bulk", "Nested", "Report.txt"])
            XCTAssertEqual(selectedNames(in: app), ["Report.txt"])
            app.typeKey(.leftArrow, modifierFlags: .option)
            assertPath(root, in: path)
            app.typeKey(.rightArrow, modifierFlags: .option)
            assertPath(a, in: path)

            tabButtons.matching(NSPredicate(format: "label == %@", "B")).firstMatch.click()
            assertText("report", in: search)
            XCTAssertEqual(names(in: app), ["report.txt"])
        }
    }

    func testF2RenamesTheBasenameAndKeepsTheNewRowSelectedInSortedOrder() throws {
        try withExplorer { app, root in
            let directory = root.appending(path: "C")
            let source = directory.appending(path: "report.txt")
            let renamed = directory.appending(path: "draft.txt")
            let bytes = Data("report".utf8)
            try bytes.write(to: source)
            submit(directory, in: app)
            XCTAssertTrue(row("report.txt", in: app).waitForExistence(timeout: 5))

            nameCell("report.txt", in: app).click()
            app.typeKey(.F2, modifierFlags: [])
            let editor = app.textFields["rename-editor"]
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            assertText("report.txt", in: editor)
            app.typeText("draft")
            assertText("draft.txt", in: editor)
            app.typeKey(.return, modifierFlags: [])

            XCTAssertTrue(row("draft.txt", in: app).waitForExistence(timeout: 5))
            XCTAssertFalse(row("report.txt", in: app).exists)
            XCTAssertEqual(names(in: app), files + ["draft.txt"])
            XCTAssertEqual(selectedNames(in: app), ["draft.txt"])
            XCTAssertEqual(try Data(contentsOf: renamed), bytes)
            XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
            app.typeKey(.upArrow, modifierFlags: [])
            XCTAssertEqual(selectedNames(in: app), ["5.txt"])
        }
    }

    func testRenameMenuRequiresOneRowAndEscapeRestoresTableFocusWithoutWriting() throws {
        try withExplorer { app, root in
            let directory = root.appending(path: "C")
            let source = directory.appending(path: "3.txt")
            let original = try Data(contentsOf: source)
            submit(directory, in: app)
            XCTAssertTrue(row("3.txt", in: app).waitForExistence(timeout: 5))
            let navigate = app.menuBars.menuBarItems["Navigate"]
            let rename = navigate.menuItems["Rename"]
            let editor = app.textFields["rename-editor"]

            nameCell("3.txt", in: app).click()
            app.typeKey(.downArrow, modifierFlags: .shift)
            XCTAssertEqual(selectedNames(in: app), ["3.txt", "4.txt"])
            app.typeKey(.F2, modifierFlags: [])
            XCTAssertFalse(editor.exists)
            navigate.click()
            XCTAssertFalse(rename.isEnabled)
            app.typeKey(.escape, modifierFlags: [])

            nameCell("2.txt", in: app).click()
            nameCell("3.txt", in: app).click()
            XCTAssertEqual(selectedNames(in: app), ["3.txt"])
            navigate.click()
            XCTAssertTrue(rename.isEnabled)
            rename.click()
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            app.typeText("discarded")
            app.typeKey(.escape, modifierFlags: [])

            XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
            XCTAssertEqual(try Data(contentsOf: source), original)
            XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appending(path: "discarded.txt").path))
            XCTAssertEqual(selectedNames(in: app), ["3.txt"])
            app.typeKey(.downArrow, modifierFlags: [])
            XCTAssertEqual(selectedNames(in: app), ["4.txt"])
        }
    }

    func testRenameFailureKeepsTheEditorFocusedAndExtensionChangeRequiresConfirmation() throws {
        try withExplorer { app, root in
            let directory = root.appending(path: "C")
            let source = directory.appending(path: "3.txt")
            let sibling = directory.appending(path: "5.txt")
            let destination = directory.appending(path: "draft.md")
            let original = try Data(contentsOf: source)
            let siblingBytes = try Data(contentsOf: sibling)
            submit(directory, in: app)
            XCTAssertTrue(row("3.txt", in: app).waitForExistence(timeout: 5))
            nameCell("3.txt", in: app).click()
            app.typeKey(.F2, modifierFlags: [])
            let editor = app.textFields["rename-editor"]
            let error = app.descendants(matching: .any)["rename-error"].firstMatch
            XCTAssertTrue(editor.waitForExistence(timeout: 5))

            app.typeText("5")
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(error.waitForExistence(timeout: 5))
            assertText("Couldn’t rename “3.txt”. That name already exists in this folder.", in: error)
            XCTAssertEqual(try Data(contentsOf: source), original)
            XCTAssertEqual(try Data(contentsOf: sibling), siblingBytes)

            app.typeKey("a", modifierFlags: .command)
            app.typeText("bad/name")
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(error.waitForExistence(timeout: 5))
            assertText("Names can’t contain a slash", in: error)
            XCTAssertEqual(try Data(contentsOf: source), original)

            app.typeKey("a", modifierFlags: .command)
            app.typeText("canceled.md")
            app.typeKey(.return, modifierFlags: [])
            let warning = app.staticTexts["Change file extension?"]
            XCTAssertTrue(warning.waitForExistence(timeout: 5))
            XCTAssertEqual(try Data(contentsOf: source), original)
            XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appending(path: "canceled.md").path))

            app.buttons["Cancel"].click()
            XCTAssertTrue(warning.waitForNonExistence(timeout: 5))
            assertText("canceled.md", in: editor)
            XCTAssertEqual(try Data(contentsOf: source), original)

            app.typeKey("a", modifierFlags: .command)
            app.typeText("draft.md")
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(warning.waitForExistence(timeout: 5))
            XCTAssertEqual(try Data(contentsOf: source), original)
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
            app.buttons["OK"].click()

            XCTAssertTrue(row("draft.md", in: app).waitForExistence(timeout: 5))
            XCTAssertFalse(editor.exists)
            XCTAssertFalse(error.exists)
            XCTAssertEqual(selectedNames(in: app), ["draft.md"])
            XCTAssertEqual(try Data(contentsOf: destination), original)
            XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
            XCTAssertEqual(try Data(contentsOf: sibling), siblingBytes)
        }
    }

    func testMixedPasteRefreshesTheListAndShowsOnlyTheCollisionInTheDetailPane() throws {
        try withExplorer { app, root in
            let a = root.appending(path: "A")
            let b = root.appending(path: "B")
            let file = "alpha.txt"
            let collision = "collision.txt"
            let fileBytes = Data("the file to copy".utf8)
            let sourceCollisionBytes = Data("source collision".utf8)
            let destinationCollisionBytes = Data("existing destination".utf8)
            let existingFolder = b.appending(path: collision, directoryHint: .isDirectory)
            let existingFile = existingFolder.appending(path: "existing.txt")
            try fileBytes.write(to: a.appending(path: file))
            try sourceCollisionBytes.write(to: a.appending(path: collision))
            try FileManager.default.createDirectory(at: existingFolder, withIntermediateDirectories: false)
            try destinationCollisionBytes.write(to: existingFile)

            app.buttons["A"].click()
            let path = app.textFields["explorer-path"]
            assertPath(a, in: path)
            nameCell(file, in: app).click()
            XCUIElement.perform(withKeyModifiers: .command) {
                nameCell(collision, in: app).click()
            }
            XCTAssertEqual(selectedNames(in: app), [file, collision])

            copyFiles([file, collision].map { a.appending(path: $0) }, in: app)
            let banner = errorBanner(in: app)
            XCTAssertFalse(banner.exists)

            submit(b, in: app)
            assertPath(b, in: path)
            let selected = "File with spaces.txt"
            nameCell(selected, in: app).click()
            let topOfContents = app.outlines["folder-contents"].frame.minY
            app.typeKey("v", modifierFlags: .command)

            XCTAssertTrue(banner.waitForExistence(timeout: 5))
            XCTAssertTrue(row(file, in: app).waitForExistence(timeout: 5))
            let errors = app.staticTexts.matching(identifier: "operation-error-message")
            XCTAssertEqual(errors.count, 1)
            assertText("Skipped \(collision). That name already exists in B.", in: errors.firstMatch)
            assertBannerFitsDetailPane(banner, in: app)
            XCTAssertEqual(try Data(contentsOf: b.appending(path: file)), fileBytes)
            XCTAssertEqual(try Data(contentsOf: a.appending(path: file)), fileBytes)
            XCTAssertEqual(try Data(contentsOf: a.appending(path: collision)), sourceCollisionBytes)
            XCTAssertEqual(try Data(contentsOf: existingFile), destinationCollisionBytes)

            XCTAssertEqual(selectedNames(in: app), [selected])
            app.typeKey(.downArrow, modifierFlags: [])
            XCTAssertEqual(selectedNames(in: app), ["Link"])
            app.buttons["dismiss-operation-errors"].click()
            XCTAssertTrue(banner.waitForNonExistence(timeout: 2))
            XCTAssertEqual(app.outlines["folder-contents"].frame.minY, topOfContents, accuracy: 1)
            app.typeKey(.upArrow, modifierFlags: [])
            XCTAssertEqual(selectedNames(in: app), [selected])
            app.typeKey(.leftArrow, modifierFlags: .option)
            assertPath(a, in: path)
            app.typeKey(.rightArrow, modifierFlags: .option)
            assertPath(b, in: path)
        }
    }

    func testCopyOffersSkipAndReplaceForEachExistingFileWhileOtherItemsCopy() throws {
        try withExplorer { app, root in
            let source = root.appending(path: "A", directoryHint: .isDirectory)
            let destination = root.appending(path: "B", directoryHint: .isDirectory)
            let names = ["keep.txt", "new.txt", "replace.txt"]
            let original = Data("existing destination".utf8)
            let copied = Data("source to copy".utf8)
            for name in names { try copied.write(to: source.appending(path: name)) }
            let kept = destination.appending(path: names[0])
            let added = destination.appending(path: names[1])
            let replaced = destination.appending(path: names[2])
            try original.write(to: kept)
            try original.write(to: replaced)

            app.buttons["A"].click()
            assertPath(source, in: app.textFields["explorer-path"])
            nameCell(names[0], in: app).click()
            XCUIElement.perform(withKeyModifiers: .command) {
                nameCell(names[1], in: app).click()
                nameCell(names[2], in: app).click()
            }
            copyFiles(names.map { source.appending(path: $0) }, in: app)
            submit(destination, in: app)
            assertPath(destination, in: app.textFields["explorer-path"])
            app.typeKey("v", modifierFlags: .command)

            let first = app.staticTexts["Replace “\(names[0])”?"]
            let second = app.staticTexts["Replace “\(names[2])”?"]
            XCTAssertTrue(first.waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["Skip"].isEnabled)
            XCTAssertTrue(app.buttons["Replace"].isEnabled)
            XCTAssertTrue(row(names[1], in: app).waitForExistence(timeout: 5))
            XCTAssertEqual(try Data(contentsOf: added), copied)
            XCTAssertEqual(try Data(contentsOf: kept), original)
            XCTAssertEqual(try Data(contentsOf: replaced), original)
            app.buttons["Skip"].click()

            XCTAssertTrue(second.waitForExistence(timeout: 5))
            XCTAssertFalse(errorBanner(in: app).exists)
            XCTAssertEqual(try Data(contentsOf: kept), original)
            XCTAssertEqual(try Data(contentsOf: replaced), original)
            app.buttons["Replace"].click()

            let published = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                (try? Data(contentsOf: replaced)) == copied
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [published], timeout: 5), .completed)
            XCTAssertTrue(second.waitForNonExistence(timeout: 5))
            XCTAssertFalse(errorBanner(in: app).exists)
            XCTAssertEqual(try Data(contentsOf: kept), original)
            for name in names { XCTAssertEqual(try Data(contentsOf: source.appending(path: name)), copied) }
        }
    }

    func testRepeatedPasteInTheSameFolderShowsDuplicatesWithoutStatusFeedback() throws {
        try withExplorer { app, root in
            let folder = root.appending(path: "A")
            let file = "report.txt"
            let duplicates = ["report - copy.txt", "report - copy 2.txt"]
            let contents = Data("original report".utf8)
            try contents.write(to: folder.appending(path: file))
            app.buttons["A"].click()
            assertPath(folder, in: app.textFields["explorer-path"])
            nameCell(file, in: app).click()
            let contentsTable = app.outlines["folder-contents"]
            let topOfContents = contentsTable.frame.minY
            let banner = errorBanner(in: app)
            copyFiles([folder.appending(path: file)], in: app)
            XCTAssertFalse(banner.exists)
            XCTAssertEqual(contentsTable.frame.minY, topOfContents, accuracy: 1)

            for name in duplicates {
                app.typeKey("v", modifierFlags: .command)
                XCTAssertTrue(row(name, in: app).waitForExistence(timeout: 5))
                XCTAssertEqual(try Data(contentsOf: folder.appending(path: name)), contents)
                XCTAssertEqual(selectedNames(in: app), [file])
                XCTAssertFalse(banner.exists)
                XCTAssertEqual(contentsTable.frame.minY, topOfContents, accuracy: 1)
            }
            XCTAssertEqual(try Data(contentsOf: folder.appending(path: file)), contents)

            app.typeKey("a", modifierFlags: .command)
            XCTAssertEqual(selectedNames(in: app), Set(["Nested", file] + duplicates))
        }
    }

    func testCutDimsBothFilesAndPasteRetriesOnlyTheBlockedMove() throws {
        try withExplorer { app, root in
            let a = root.appending(path: "A")
            let b = root.appending(path: "B")
            let file = "alpha.txt"
            let collision = "collision.txt"
            let original = a.appending(path: file)
            let moved = b.appending(path: file)
            let blocked = a.appending(path: collision)
            let existing = b.appending(path: collision)
            let fileBytes = Data("file to move".utf8)
            let blockedBytes = Data("blocked source".utf8)
            let existingBytes = Data("existing destination".utf8)
            let manager = FileManager.default
            try fileBytes.write(to: original)
            try blockedBytes.write(to: blocked)
            try existingBytes.write(to: existing)

            app.buttons["A"].click()
            let path = app.textFields["explorer-path"]
            assertPath(a, in: path)
            nameCell(file, in: app).click()
            XCUIElement.perform(withKeyModifiers: .command) {
                nameCell(collision, in: app).click()
            }
            XCTAssertEqual(selectedNames(in: app), [file, collision])
            app.typeKey("x", modifierFlags: .command)
            assertPendingMove(true, for: file, in: app)
            assertPendingMove(true, for: collision, in: app)

            submit(b, in: app)
            assertPath(b, in: path)
            app.typeKey("v", modifierFlags: .command)
            XCTAssertTrue(row(file, in: app).waitForExistence(timeout: 5))
            let errors = app.staticTexts.matching(identifier: "operation-error-message")
            XCTAssertEqual(errors.count, 1)
            assertText("Skipped \(collision). That name already exists in B.", in: errors.firstMatch)
            assertBannerFitsDetailPane(errorBanner(in: app), in: app)
            XCTAssertFalse(manager.fileExists(atPath: original.path))
            XCTAssertEqual(try Data(contentsOf: moved), fileBytes)
            XCTAssertEqual(try Data(contentsOf: blocked), blockedBytes)
            XCTAssertEqual(try Data(contentsOf: existing), existingBytes)

            app.buttons["A"].click()
            assertPath(a, in: path)
            XCTAssertFalse(row(file, in: app).exists)
            assertPendingMove(true, for: collision, in: app)
            try manager.removeItem(at: existing)

            submit(b, in: app)
            assertPath(b, in: path)
            app.buttons["dismiss-operation-errors"].click()
            app.typeKey("v", modifierFlags: .command)
            XCTAssertTrue(row(collision, in: app).waitForExistence(timeout: 5))
            XCTAssertFalse(errorBanner(in: app).exists)
            XCTAssertFalse(manager.fileExists(atPath: blocked.path))
            XCTAssertEqual(try Data(contentsOf: moved), fileBytes)
            XCTAssertEqual(try Data(contentsOf: existing), blockedBytes)
        }
    }

    func testFinderFolderCopyCanBePastedWithItsNestedContents() throws {
        try withExplorer { app, root in
            let destination = root.appending(path: "B")
            let folder = root.appending(path: "A/Nested", directoryHint: .isDirectory)
            let inside = folder.appending(path: "inside.txt")
            let contents = Data("copied from Finder".utf8)
            try contents.write(to: inside)
            submit(destination, in: app)
            assertPath(destination, in: app.textFields["explorer-path"])

            let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
            let clipboard = NSPasteboard.general
            let changeCount = clipboard.changeCount
            NSWorkspace.shared.activateFileViewerSelecting([folder])
            finder.activate()
            finder.typeKey("c", modifierFlags: .command)
            XCTAssertGreaterThan(clipboard.changeCount, changeCount)
            let finderURLs = clipboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            XCTAssertEqual(finderURLs?.compactMap { ($0 as? NSURL)?.resolvingSymlinksInPath?.path }, [
                folder.resolvingSymlinksInPath().path
            ])

            app.activate()
            app.typeKey("v", modifierFlags: .command)
            XCTAssertTrue(row("Nested", in: app).waitForExistence(timeout: 8))
            XCTAssertEqual(try Data(contentsOf: destination.appending(path: "Nested/inside.txt")), contents)
            XCTAssertEqual(try Data(contentsOf: inside), contents)
            XCTAssertFalse(errorBanner(in: app).exists)
        }
    }

    func testPathEditorCopiesAndPastesTextWhileAFileIsSelected() throws {
        try withExplorer { app, root in
            let a = root.appending(path: "A")
            let b = root.appending(path: "B")
            let path = app.textFields["explorer-path"]
            submit(a, in: app)
            assertPath(a, in: path)
            XCTAssertEqual(selectedNames(in: app), ["Nested"])

            app.typeKey("l", modifierFlags: .command)
            app.typeKey("c", modifierFlags: .command)
            app.typeText(b.path)
            assertPath(b, in: path)
            app.typeKey("a", modifierFlags: .command)
            app.typeKey("v", modifierFlags: .command)
            assertPath(a, in: path)
            XCTAssertFalse(errorBanner(in: app).exists)
            XCTAssertEqual(selectedNames(in: app), ["Nested"])
        }
    }

    func testCuttingPathTextClearsThePendingFileWithoutMovingIt() throws {
        try withExplorer { app, root in
            let a = root.appending(path: "A")
            let source = a.appending(path: "original.txt")
            let bytes = Data("original file".utf8)
            try bytes.write(to: source)
            app.buttons["A"].click()
            let path = app.textFields["explorer-path"]
            assertPath(a, in: path)
            nameCell(source.lastPathComponent, in: app).click()
            app.typeKey("x", modifierFlags: .command)
            assertPendingMove(true, for: source.lastPathComponent, in: app)

            app.typeKey("l", modifierFlags: .command)
            app.typeKey("x", modifierFlags: .command)
            XCTAssertEqual(NSPasteboard.general.string(forType: .string), a.path)
            assertPendingMove(false, for: source.lastPathComponent, in: app)
            app.typeKey("v", modifierFlags: .command)
            assertPath(a, in: path)
            XCTAssertEqual(try Data(contentsOf: source), bytes)
            XCTAssertFalse(errorBanner(in: app).exists)
        }
    }

    func testCommandDeleteMovesOnlyTheSelectedFilesToTrash() throws {
        try withExplorer { app, root in
            let manager = FileManager.default
            let directory = root.appending(path: "C")
            let prefix = "trash-\(UUID())"
            let first = directory.appending(path: "\(prefix)-1.txt")
            let second = directory.appending(path: "\(prefix)-2.txt")
            let contents = Data("Trash fixture".utf8)
            try contents.write(to: first)
            try contents.write(to: second)
            defer { removeTrashedFixtures([first, second], from: root) }

            submit(directory, in: app)
            XCTAssertTrue(row(first.lastPathComponent, in: app).waitForExistence(timeout: 5))
            nameCell(first.lastPathComponent, in: app).click()
            app.typeKey(.downArrow, modifierFlags: .shift)
            XCTAssertEqual(selectedNames(in: app), [first.lastPathComponent, second.lastPathComponent])
            app.typeKey(.delete, modifierFlags: .command)

            XCTAssertTrue(row(first.lastPathComponent, in: app).waitForNonExistence(timeout: 5))
            XCTAssertFalse(row(second.lastPathComponent, in: app).exists)
            XCTAssertFalse(manager.fileExists(atPath: first.path))
            XCTAssertFalse(manager.fileExists(atPath: second.path))
            XCTAssertEqual(names(in: app), files)
            XCTAssertTrue(selectedNames(in: app).isEmpty)
            assertPath(directory, in: app.textFields["explorer-path"])
            XCTAssertFalse(errorBanner(in: app).exists)
            XCTAssertTrue(app.staticTexts["trash-status"].waitForNonExistence(timeout: 5))
        }
    }

    func testMoveToTrashMenuMovesASymlinkAndLeavesItsTargetInPlace() throws {
        try withExplorer { app, root in
            let manager = FileManager.default
            let directory = root.appending(path: "B")
            let target = root.appending(path: "A/Nested", directoryHint: .isDirectory)
            let contents = try Data(contentsOf: target.appending(path: "inside.txt"))
            let link = directory.appending(path: "trash-link-\(UUID())")
            try manager.createSymbolicLink(at: link, withDestinationURL: target)
            defer { removeTrashedFixtures([link], from: root) }

            submit(directory, in: app)
            XCTAssertTrue(row(link.lastPathComponent, in: app).waitForExistence(timeout: 5))
            nameCell(link.lastPathComponent, in: app).click()
            let navigate = app.menuBars.menuBarItems["Navigate"]
            navigate.click()
            let trash = navigate.menuItems["Move to Trash"]
            XCTAssertTrue(trash.isEnabled)
            trash.click()

            XCTAssertTrue(row(link.lastPathComponent, in: app).waitForNonExistence(timeout: 5))
            XCTAssertThrowsError(try manager.destinationOfSymbolicLink(atPath: link.path))
            XCTAssertEqual(try Data(contentsOf: target.appending(path: "inside.txt")), contents)
            XCTAssertFalse(errorBanner(in: app).exists)
        }
    }

    func testDeleteKeysBelongToTheActivePathAndRenameEditors() throws {
        try withExplorer { app, root in
            let directory = root.appending(path: "C")
            let source = directory.appending(path: "1.txt")
            let contents = try Data(contentsOf: source)
            let path = app.textFields["explorer-path"]
            submit(directory, in: app)
            XCTAssertTrue(row("1.txt", in: app).waitForExistence(timeout: 5))

            app.typeKey("l", modifierFlags: .command)
            app.typeText("draft")
            app.typeKey(.delete, modifierFlags: [])
            XCTAssertEqual(path.value as? String, "draf")
            app.typeKey(.delete, modifierFlags: .command)
            XCTAssertEqual(try Data(contentsOf: source), contents)
            XCTAssertEqual(selectedNames(in: app), ["1.txt"])
            app.typeKey(.escape, modifierFlags: [])
            assertPath(directory, in: path)

            app.typeKey(.F2, modifierFlags: [])
            let editor = app.textFields["rename-editor"]
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            app.typeKey(.delete, modifierFlags: .command)
            XCTAssertTrue(editor.exists)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(row("1.txt", in: app).waitForExistence(timeout: 5))
            XCTAssertEqual(try Data(contentsOf: source), contents)
            app.typeKey(.delete, modifierFlags: [])
            assertPath(root, in: path)
            XCTAssertFalse(errorBanner(in: app).exists)
        }
    }

    private let files = (1...5).map { "\($0).txt" }

    private func removeTrashedFixtures(_ sources: [URL], from root: URL) {
        let manager = FileManager.default
        guard let trash = try? manager.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: root, create: false) else { return }
        for source in sources {
            try? manager.removeItem(at: trash.appending(path: source.lastPathComponent))
        }
    }

    private func withExplorer(accessSetupAcknowledged: Bool = true, _ test: (XCUIApplication, URL) throws -> Void) throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let preferencesSuite = "local.fileexplorer.uitests.\(UUID().uuidString)"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: preferencesSuite))
        let app = XCUIApplication()
        defer {
            app.terminate()
            preferences.removePersistentDomain(forName: preferencesSuite)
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
        app.launchEnvironment["FILE_EXPLORER_PREFERENCES_SUITE"] = preferencesSuite
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        if accessSetupAcknowledged { app.launchArguments += ["-hasAcknowledgedAccessSetup", "YES"] }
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

    private func assertText(_ expected: String, in element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let value = element.value as? String ?? ""
        let label = element.label
        XCTAssertTrue(
            value.contains(expected) || label.contains(expected),
            "Expected \(expected) in value \(value) or label \(label).",
            file: file,
            line: line
        )
    }

    private func assertPendingMove(_ expected: Bool, for name: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let cell = row(name, in: app).cells.firstMatch.staticTexts[name]
        XCTAssertTrue(cell.exists, file: file, line: line)
        let pending = NSPredicate(format: expected ? "value == %@" : "value != %@", "Pending move")
        let expectation = XCTNSPredicateExpectation(predicate: pending, object: cell)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 3), .completed, file: file, line: line)
    }

    private func copyFiles(_ urls: [URL], in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let clipboard = NSPasteboard.general
        let changeCount = clipboard.changeCount
        app.typeKey("c", modifierFlags: .command)
        XCTAssertGreaterThan(clipboard.changeCount, changeCount, file: file, line: line)
        let items = clipboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        let paths = items?.compactMap { ($0 as? NSURL)?.resolvingSymlinksInPath?.path }
        XCTAssertEqual(paths, urls.map { $0.resolvingSymlinksInPath().path }, file: file, line: line)
    }

    private func errorBanner(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["operation-error-banner"].firstMatch
    }

    private func assertBannerFitsDetailPane(_ banner: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let frame = banner.frame
        let contents = app.outlines["folder-contents"].frame
        let sidebar = app.descendants(matching: .any)["explorer-sidebar"].firstMatch.frame
        XCTAssertEqual(frame.minX, contents.minX, accuracy: 1, file: file, line: line)
        XCTAssertEqual(frame.maxX, contents.maxX, accuracy: 1, file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.minX, sidebar.maxX - 1, file: file, line: line)
        let message = app.staticTexts.matching(identifier: "operation-error-message").firstMatch
        XCTAssertGreaterThanOrEqual(message.frame.minY, app.buttons["Back"].frame.maxY, file: file, line: line)
        XCTAssertLessThanOrEqual(frame.maxY, app.textFields["explorer-path"].frame.minY, file: file, line: line)
        XCTAssertLessThanOrEqual(frame.maxY, contents.minY, file: file, line: line)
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
