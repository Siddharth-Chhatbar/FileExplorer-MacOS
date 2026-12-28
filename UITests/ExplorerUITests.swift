import AppKit
import XCTest

@MainActor
final class ExplorerUITests: XCTestCase {
    func testDetailsKeepsColumnWidthAndScrollPositionAfterVisitingIconGrid() throws {
        try withExplorer { app, root in
            let folder = root.appending(path: "C")
            for index in 100...199 {
                try Data().write(to: folder.appending(path: "\(index)-Example document.txt"))
            }
            submit(folder, in: app)
            assertCommittedPath(folder, in: app)
            resize(app.windows.firstMatch, to: 960)
            let header = app.buttons["Name"]
            let originalWidth = header.frame.width
            let divider = header.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            divider.hover()
            divider.click(forDuration: 0.1, thenDragTo: divider.withOffset(CGVector(dx: 90, dy: 0)))
            let width = header.frame.width
            XCTAssertGreaterThan(width, originalWidth + 10)

            let details = app.outlines["folder-contents"]
            details.scroll(byDeltaX: 0, deltaY: -5000)
            let last = row("199-Example document.txt", in: app)
            XCTAssertTrue(last.isHittable)
            let position = last.frame.minY
            chooseLayout("Small Icons", in: app)
            XCTAssertTrue(app.descendants(matching: .any)["folder-icon-grid"].firstMatch.waitForExistence(timeout: 5))
            chooseLayout("Details", in: app)
            XCTAssertTrue(details.waitForExistence(timeout: 5))
            XCTAssertEqual(header.frame.width, width, accuracy: 1)
            XCTAssertEqual(last.frame.minY, position, accuracy: 1)
        }
    }

    func testEmptyFolderRestoresItsHintAfterSearchAndAcceptsNewFolderFromBackground() throws {
        try withExplorer { app, root in
            let empty = root.appending(path: "Empty")
            try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: false)
            submit(empty, in: app)
            let hint = app.staticTexts["This folder is empty"]
            XCTAssertTrue(hint.waitForExistence(timeout: 5))
            app.typeKey("f", modifierFlags: .command)
            app.typeText("missing")
            XCTAssertTrue(app.staticTexts["No matching files"].waitForExistence(timeout: 5))
            XCTAssertFalse(hint.exists)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(hint.waitForExistence(timeout: 5))

            app.outlines["folder-contents"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).rightClick()
            let item = try XCTUnwrap(app.menuItems.matching(identifier: "New Folder")
                .allElementsBoundByIndex.first(where: { $0.isHittable }))
            item.click()
            submitNewFolder("Drafts", in: app)
            XCTAssertTrue(row("Drafts", in: app).waitForExistence(timeout: 5))
            XCTAssertFalse(hint.exists)
        }
    }

    func testEmptyFolderLinkCreatesAFolderInBothLayouts() throws {
        try withExplorer { app, root in
            let grid = app.descendants(matching: .any)["folder-icon-grid"].firstMatch
            let hint = app.staticTexts["This folder is empty"]
            let link = app.descendants(matching: .any)["empty-new-folder"].firstMatch

            for icons in [false, true] {
                if icons {
                    chooseLayout("Medium Icons", in: app)
                    XCTAssertTrue(grid.waitForExistence(timeout: 5))
                }
                let empty = root.appending(path: icons ? "Empty Grid" : "Empty Details")
                try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: false)
                submit(empty, in: app)
                assertCommittedPath(empty, in: app)
                XCTAssertTrue(hint.waitForExistence(timeout: 5))
                XCTAssertTrue(link.waitForExistence(timeout: 5))
                XCTAssertTrue(link.isHittable)
                link.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
                let name = icons ? "From Empty Grid" : "From Empty Details"
                submitNewFolder(name, in: app)
                let created = icons ? grid.descendants(matching: .any)[name].firstMatch : row(name, in: app)
                XCTAssertTrue(created.waitForExistence(timeout: 5))
                XCTAssertFalse(hint.exists)
                XCTAssertTrue(try empty.appending(path: name).resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
            }
        }
    }

    func testBreadcrumbContentsListFilesAndNavigateToSiblingWithoutLosingHistory() throws {
        try withExplorer { app, root in
            let window = app.windows.firstMatch
            if window.frame.width < 960 { resize(window, to: 960) }
            let parent = root.appending(path: "Studio")
            let first = parent.appending(path: "Design")
            let second = parent.appending(path: "Research")
            for folder in [first, second] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            try Data().write(to: parent.appending(path: "Brief.txt"))
            try Data().write(to: parent.appending(path: ".hidden"))
            submit(first, in: app)
            assertCommittedPath(first, in: app)
            let contents = app.buttons["Show contents of Studio"]
            contents.hover()
            contents.click()
            let file = app.buttons["Brief.txt"]
            XCTAssertTrue(file.waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons[".hidden"].exists)
            XCTAssertLessThan(app.buttons["Research"].frame.minY, file.frame.minY)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(file.waitForNonExistence(timeout: 3))
            assertCommittedPath(first, in: app)
            contents.click()
            app.buttons["Research"].click()
            assertCommittedPath(second, in: app)
            app.buttons["Back"].click()
            assertCommittedPath(first, in: app)
        }
    }

    func testFinderStyleFavoritesCanBeAppliedAtFirstLaunchAndFromSettings() throws {
        try withExplorer { app, root in
            let applications = app.buttons["Applications"]
            assertCommittedPath(root, in: app)
            XCTAssertTrue(applications.waitForExistence(timeout: 3))
            XCTAssertLessThan(applications.frame.minY, app.buttons["Desktop"].frame.minY)
            XCTAssertTrue(app.buttons["Documents"].exists)
            XCTAssertTrue(app.buttons["Downloads"].exists)

            applications.rightClick()
            app.menuItems["Remove from Favorites"].click()
            XCTAssertTrue(applications.waitForNonExistence(timeout: 3))
            app.terminate()
            app.launchArguments.removeLast(2)
            app.launch()

            let apply = app.buttons["apply-finder-style-favorites"]
            let skip = app.buttons["continue-without-full-disk-access"]
            XCTAssertTrue(apply.waitForExistence(timeout: 5))
            apply.click()
            skip.click()
            assertCommittedPath(root, in: app)

            XCTAssertTrue(applications.waitForExistence(timeout: 3))
            for folder in ["Desktop", "Documents", "Downloads"] {
                XCTAssertTrue(app.buttons[folder].exists)
            }
            applications.rightClick()
            app.menuItems["Remove from Favorites"].click()
            XCTAssertTrue(applications.waitForNonExistence(timeout: 3))

            app.typeKey(",", modifierFlags: .command)
            XCTAssertTrue(apply.waitForExistence(timeout: 5))
            apply.click()
            app.typeKey("w", modifierFlags: .command)
            XCTAssertTrue(applications.waitForExistence(timeout: 5))
            XCTAssertLessThan(applications.frame.minY, app.buttons["Desktop"].frame.minY)
        }
    }

    func testDoubleClickingNameDividerFitsALongFilenameAndKeepsSelection() throws {
        try withExplorer { app, root in
            let folder = root.appending(path: "C")
            let longName = String(repeating: "Wide", count: 30) + ".txt"
            try Data().write(to: folder.appending(path: longName))
            submit(folder, in: app)
            assertCommittedPath(folder, in: app)
            resize(app.windows.firstMatch, to: 760)
            let header = app.buttons["Name"]
            let width = header.frame.width
            let first = detailRows(in: app).firstMatch
            first.click()
            let divider = header.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            divider.hover()
            divider.doubleClick()
            XCTAssertGreaterThan(header.frame.width, width)
            XCTAssertTrue(first.isSelected)
        }
    }

    func testSidebarFavoritesCanBeAddedReorderedRemovedAndReopenedAfterRelaunch() throws {
        try withExplorer { app, root in
            let desktop = app.buttons["Desktop"]
            let applications = app.buttons["Applications"]
            let b = app.buttons["B"]
            let c = app.buttons["C"]
            let a = app.buttons["A"]

            assertCommittedPath(root, in: app)
            for folder in ["B", "C", "A"] {
                nameCell(folder, in: app).rightClick()
                let add = app.windows.firstMatch.menuItems["Add to Favorites"]
                XCTAssertTrue(add.waitForExistence(timeout: 3))
                add.click()
            }

            XCTAssertTrue(c.waitForExistence(timeout: 3))
            XCTAssertLessThan(b.frame.minY, c.frame.minY)
            a.click(forDuration: 0.2, thenDragTo: b, withVelocity: .default, thenHoldForDuration: 0.3)
            XCTAssertLessThan(a.frame.minY, b.frame.minY)
            XCTAssertLessThan(b.frame.minY, c.frame.minY)
            b.click(forDuration: 0.2, thenDragTo: c, withVelocity: .default, thenHoldForDuration: 0.3)
            XCTAssertLessThan(a.frame.minY, c.frame.minY)
            XCTAssertLessThan(c.frame.minY, b.frame.minY)
            b.click(forDuration: 0.2, thenDragTo: committedAddress(in: app), withVelocity: .default, thenHoldForDuration: 0.3)
            XCTAssertLessThan(a.frame.minY, c.frame.minY)
            XCTAssertLessThan(c.frame.minY, b.frame.minY)
            assertCommittedPath(root, in: app)

            applications.rightClick()
            app.menuItems["Move Down"].click()
            XCTAssertLessThan(desktop.frame.minY, applications.frame.minY)
            applications.rightClick()
            app.menuItems["Remove from Favorites"].click()
            XCTAssertTrue(applications.waitForNonExistence(timeout: 3))

            app.typeKey("t", modifierFlags: .command)
            b.click()
            assertCommittedPath(root.appending(path: "B"), in: app)
            XCTAssertTrue(row("File with spaces.txt", in: app).waitForExistence(timeout: 5))
            app.typeKey("w", modifierFlags: .command)
            assertCommittedPath(root, in: app)

            app.terminate()
            app.launch()
            assertCommittedPath(root, in: app)
            XCTAssertTrue(c.waitForExistence(timeout: 3))
            XCTAssertLessThan(a.frame.minY, c.frame.minY)
            XCTAssertLessThan(c.frame.minY, b.frame.minY)
            XCTAssertFalse(applications.exists)

            b.rightClick()
            app.menuItems["Remove from Favorites"].click()
            XCTAssertTrue(b.waitForNonExistence(timeout: 3))
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: "B/File with spaces.txt").path))
        }
    }

    func testFavoriteGroupRestoresCollapsedOrderAndReturnsShortcutsOnRemoval() throws {
        try withExplorer { app, root in
            assertCommittedPath(root, in: app)
            for name in ["B", "C"] {
                nameCell(name, in: app).rightClick()
                app.windows.firstMatch.menuItems["Add to Favorites"].click()
            }
            let b = app.buttons["B"]
            let c = app.buttons["C"]
            let nameField = app.textFields["favorite-group-name"]
            app.buttons["New Group"].click()
            XCTAssertTrue(nameField.waitForExistence(timeout: 3))
            XCTAssertFalse(app.buttons["Create"].isEnabled)
            nameField.typeText("Projects")
            app.typeKey(.return, modifierFlags: [])
            let projects = app.buttons["Projects"]
            XCTAssertTrue(projects.waitForExistence(timeout: 3))
            b.rightClick()
            app.menuItems["Move to Group"].hover()
            app.menuItems["Projects"].click()
            XCTAssertGreaterThan(b.frame.midY, projects.frame.midY)
            c.click(forDuration: 0.2, thenDragTo: projects, withVelocity: .default, thenHoldForDuration: 0.3)
            XCTAssertGreaterThan(c.frame.midY, projects.frame.midY)
            let first = b.frame.midY < c.frame.midY ? b : c
            let second = b.frame.midY < c.frame.midY ? c : b
            second.click(forDuration: 0.2, thenDragTo: first, withVelocity: .default, thenHoldForDuration: 0.3)
            XCTAssertLessThan(second.frame.midY, first.frame.midY)
            projects.rightClick()
            app.menuItems["Rename Group…"].click()
            XCTAssertTrue(nameField.waitForExistence(timeout: 3))
            app.typeKey("a", modifierFlags: .command)
            app.typeKey(.delete, modifierFlags: [])
            XCTAssertFalse(app.sheets.buttons["Rename"].isEnabled)
            app.typeText("Archive")
            app.typeKey(.return, modifierFlags: [])
            let archive = app.buttons["Archive"]
            XCTAssertTrue(archive.waitForExistence(timeout: 3))
            archive.click()
            XCTAssertTrue(b.waitForNonExistence(timeout: 3))
            XCTAssertFalse(c.exists)
            app.terminate()
            app.launch()
            assertCommittedPath(root, in: app)
            XCTAssertTrue(archive.waitForExistence(timeout: 3))
            XCTAssertFalse(b.exists)
            XCTAssertFalse(c.exists)
            archive.click()
            XCTAssertTrue(first.waitForExistence(timeout: 3))
            XCTAssertLessThan(second.frame.midY, first.frame.midY)
            archive.rightClick()
            app.menuItems["Ungroup Favorites"].click()
            XCTAssertTrue(archive.waitForNonExistence(timeout: 3))
            XCTAssertTrue(b.exists)
            XCTAssertTrue(c.exists)
            assertCommittedPath(root, in: app)
            b.click()
            assertCommittedPath(root.appending(path: "B"), in: app)
            XCTAssertTrue(row("File with spaces.txt", in: app).waitForExistence(timeout: 5))
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appending(path: "C/3.txt").path))
        }
    }

    func testRecentSearchesAndLocationsCanBeReusedAfterRelaunchAndClearedInSettings() throws {
        try withExplorer { app, root in
            let folder = root.appending(path: "B")
            let search = app.textFields["explorer-search"]
            let recentLocations = app.descendants(matching: .any)["recent-locations"].firstMatch
            let recentSearches = app.descendants(matching: .any)["recent-searches"].firstMatch

            assertCommittedPath(root, in: app)
            submit(folder, in: app)
            XCTAssertTrue(row("File with spaces.txt", in: app).waitForExistence(timeout: 5))
            app.typeKey("f", modifierFlags: .command)
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            app.typeText("spaces")
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(row("File with spaces.txt", in: app).waitForExistence(timeout: 5))

            app.terminate()
            app.launch()
            assertCommittedPath(root, in: app)
            recentLocations.click()
            let savedLocation = recentLocations.menuItems.firstMatch
            XCTAssertTrue(savedLocation.waitForExistence(timeout: 5))
            XCTAssertTrue(savedLocation.isEnabled)
            savedLocation.click()
            XCTAssertTrue(row("File with spaces.txt", in: app).waitForExistence(timeout: 5))
            assertCommittedPath(folder, in: app)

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
            assertCommittedPath(root, in: app)

            app.terminate()
            app.launch()
            assertCommittedPath(root, in: app)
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
            let a = root.appending(path: "A")

            XCTAssertTrue(skip.waitForExistence(timeout: 5))
            XCTAssertTrue(openSettings.isEnabled)
            assertText("System Settings → Privacy & Security → Full Disk Access", in: settingsPath)
            skip.click()
            XCTAssertTrue(skip.waitForNonExistence(timeout: 5))
            assertCommittedPath(root, in: app)
            app.buttons["A"].click()
            assertCommittedPath(a, in: app)
            XCTAssertTrue(row("Nested", in: app).exists)

            app.terminate()
            app.launch()
            assertCommittedPath(root, in: app)
            XCTAssertFalse(skip.exists)
            app.buttons["A"].click()
            assertCommittedPath(a, in: app)

            app.typeKey(",", modifierFlags: .command)
            selectSettingsSection("Access", in: app)
            XCTAssertTrue(openSettings.waitForExistence(timeout: 5))
            XCTAssertTrue(openSettings.isEnabled)
            assertText("System Settings → Privacy & Security → Full Disk Access", in: settingsPath)
            XCTAssertFalse(skip.exists)
        }
    }

    func testShareKeepsLongFilenameInsideNarrowBrowserAndHighlightsDestination() throws {
        try withExplorer { app, root in
            let name = String(repeating: "Long file name ", count: 8) + "end.txt"
            try Data().write(to: root.appending(path: name))
            let window = app.windows.firstMatch
            assertCommittedPath(root, in: app)
            resize(window, to: 724)
            nameCell(name, in: app).rightClick()
            app.menuItems["Share"].firstMatch.click()
            let sheet = app.sheets.firstMatch
            XCTAssertTrue(sheet.waitForExistence(timeout: 5))
            XCTAssertLessThan(sheet.frame.width, window.frame.width)
            let more = sheet.buttons["More…"]
            app.typeKey(.tab, modifierFlags: [])
            let focus = XCTAttachment(screenshot: sheet.screenshot())
            focus.name = "Share focus"
            focus.lifetime = .keepAlways
            add(focus)
            more.hover()
            let capture = XCTAttachment(screenshot: sheet.screenshot())
            capture.name = "Share hover"
            capture.lifetime = .keepAlways
            add(capture)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        }
    }

    func testShareSheetAllowsNavigationInAnotherBrowserWindow() throws {
        try withExplorer { app, root in
            let directory = submitFilesFolder(under: root, in: app)
            assertCommittedPath(directory, in: app)
            nameCell("2.txt", in: app).rightClick()
            app.menuItems["Share"].firstMatch.click()
            let sheet = app.sheets.firstMatch
            XCTAssertTrue(sheet.waitForExistence(timeout: 5))
            app.typeKey("n", modifierFlags: .command)
            XCTAssertTrue(app.windows.element(boundBy: 1).waitForExistence(timeout: 5))
            let next = root.appending(path: "B")
            submit(next, in: app)
            assertCommittedPath(next, in: app)
            XCTAssertTrue(sheet.exists)
            app.typeKey("w", modifierFlags: .command)
            sheet.buttons["Cancel"].click()
        }
    }

    func testShareShortcutsPersistAndMoreRemainsAvailable() throws {
        try withExplorer { app, root in
            assertCommittedPath(root, in: app)
            app.typeKey(",", modifierFlags: .command)
            selectSettingsSection("Apps", in: app)
            let capture = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
            capture.name = "Share settings"
            capture.lifetime = .keepAlways
            add(capture)
            let picker = app.buttons["share-shortcuts"]
            picker.click()
            let list = app.popovers.firstMatch
            XCTAssertTrue(list.waitForExistence(timeout: 5))
            picker.click()
            XCTAssertTrue(list.waitForNonExistence(timeout: 5))
            picker.click()
            XCTAssertTrue(list.waitForExistence(timeout: 5))
            let expanded = XCTAttachment(screenshot: list.screenshot())
            expanded.name = "Share shortcuts"
            expanded.lifetime = .keepAlways
            add(expanded)
            let apps = [("LocalSend", "org.localsend.localsendApp"), ("Blip", "net.blip.macos"), ("WhatsApp", "net.whatsapp.WhatsApp")]
            for (title, bundleID) in apps {
                XCTAssertEqual(app.checkBoxes[title].exists, NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil)
            }
            let toggles = list.checkBoxes.allElementsBoundByIndex
            XCTAssertGreaterThan(toggles.count, 0)
            XCTAssertEqual(picker.value as? String, "\(toggles.count) selected")
            app.typeKey(.space, modifierFlags: [])
            XCTAssertEqual((toggles[0].value as? NSNumber)?.intValue, 0)
            app.typeKey(.space, modifierFlags: [])
            for toggle in toggles {
                XCTAssertEqual((toggle.value as? NSNumber)?.intValue, 1)
                toggle.click()
                XCTAssertTrue(list.exists)
            }
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(list.waitForNonExistence(timeout: 5))
            XCTAssertEqual(picker.value as? String, "0 selected")
            app.terminate()
            app.launch()
            let directory = submitFilesFolder(under: root, in: app)
            assertCommittedPath(directory, in: app)
            nameCell("2.txt", in: app).rightClick()
            app.menuItems["Share"].firstMatch.click()
            let sheet = app.sheets.firstMatch
            XCTAssertTrue(sheet.buttons["More…"].waitForExistence(timeout: 5))
            for title in ["AirDrop", "Mail", "Messages"] + apps.map(\.0) {
                XCTAssertFalse(sheet.buttons[title].exists)
            }
            app.typeKey(.space, modifierFlags: [])
            XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 5))
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(app.popovers.firstMatch.waitForNonExistence(timeout: 5))
        }
    }

    func testSettingsOpensFromMenuBarAndPathErrorAndSwitchesAcrossEverySection() throws {
        try withExplorer { app, root in
            let locked = root.appending(path: "Locked")
            try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: false)
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
            let mockTerm = try createMockApplication(named: "MockTerm", in: root)
            let mockEditor = try createMockApplication(named: "MockEditor", in: root)

            assertCommittedPath(root, in: app)
            let settingsMenu = app.menuBars.menuBarItems["Settings"]
            XCTAssertTrue(settingsMenu.waitForExistence(timeout: 5))
            settingsMenu.click()
            let openSettings = settingsMenu.menuItems["Open Settings…"]
            XCTAssertTrue(openSettings.waitForExistence(timeout: 5))
            openSettings.click()

            let clearHistory = app.buttons["clear-history"]
            let finderFavorites = app.buttons["apply-finder-style-favorites"]
            XCTAssertTrue(finderFavorites.waitForExistence(timeout: 5))
            XCTAssertTrue(finderFavorites.isEnabled)
            XCTAssertTrue(clearHistory.exists)
            XCTAssertTrue(clearHistory.isEnabled)

            selectSettingsSection("Apps", in: app)
            let terminal = app.buttons["terminalPath"]
            let editor = app.buttons["codeEditorPath"]
            let useDefault = app.buttons["Use Default Terminal"]
            XCTAssertTrue(terminal.waitForExistence(timeout: 5))
            XCTAssertEqual(terminal.label, "Choose Terminal")
            XCTAssertEqual(editor.label, "Choose Code Editor")
            XCTAssertEqual(terminal.value as? String, "Terminal (Default)")
            XCTAssertTrue(editor.exists)
            XCTAssertEqual(editor.value as? String, "None")
            XCTAssertFalse(useDefault.exists)

            selectSettingsSection("Access", in: app)
            let accessTitle = app.descendants(matching: .any)["filesystem-access-title"].firstMatch
            let accessPath = app.staticTexts["filesystem-access-settings-path"]
            let openSystemSettings = app.buttons["open-full-disk-access-settings"]
            XCTAssertTrue(openSystemSettings.waitForExistence(timeout: 5))
            XCTAssertTrue(openSystemSettings.isEnabled)
            XCTAssertTrue(accessTitle.exists)
            assertText("System Settings → Privacy & Security → Full Disk Access", in: accessPath)

            selectSettingsSection("Updates", in: app)
            let checkUpdates = app.buttons["Check for Updates"]
            XCTAssertTrue(checkUpdates.waitForExistence(timeout: 5))
            XCTAssertTrue(checkUpdates.isEnabled)

            selectSettingsSection("General", in: app)
            XCTAssertTrue(clearHistory.waitForExistence(timeout: 5))
            app.typeKey("w", modifierFlags: .command)
            XCTAssertTrue(clearHistory.waitForNonExistence(timeout: 5))

            app.typeKey(",", modifierFlags: .command)
            XCTAssertTrue(clearHistory.waitForExistence(timeout: 5))
            selectSettingsSection("Apps", in: app)
            XCTAssertTrue(terminal.waitForExistence(timeout: 5))
            chooseApplication(mockTerm, from: terminal, in: app)
            XCTAssertTrue(useDefault.waitForExistence(timeout: 5))
            XCTAssertEqual(terminal.value as? String, "MockTerm")
            chooseApplication(mockEditor, from: editor, in: app)
            XCTAssertEqual(editor.value as? String, "MockEditor")
            XCTAssertEqual(terminal.frame.minX, editor.frame.minX, accuracy: 1)
            XCTAssertEqual(terminal.frame.maxX, editor.frame.maxX, accuracy: 1)
            let configured = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
            configured.name = "Share configured"
            configured.lifetime = .keepAlways
            add(configured)
            app.typeKey("w", modifierFlags: .command)
            XCTAssertTrue(terminal.waitForNonExistence(timeout: 5))

            app.terminate()
            app.launch()
            assertCommittedPath(root, in: app)
            settingsMenu.click()
            XCTAssertTrue(openSettings.waitForExistence(timeout: 5))
            openSettings.click()
            selectSettingsSection("Apps", in: app)
            XCTAssertTrue(terminal.waitForExistence(timeout: 5))
            XCTAssertEqual(terminal.value as? String, "MockTerm")
            XCTAssertEqual(editor.value as? String, "MockEditor")
            XCTAssertTrue(useDefault.exists)
            useDefault.click()
            XCTAssertTrue(useDefault.waitForNonExistence(timeout: 5))
            XCTAssertEqual(terminal.value as? String, "Terminal (Default)")
            app.typeKey("w", modifierFlags: .command)
            XCTAssertTrue(terminal.waitForNonExistence(timeout: 5))

            app.terminate()
            app.launch()
            assertCommittedPath(root, in: app)
            settingsMenu.click()
            XCTAssertTrue(openSettings.waitForExistence(timeout: 5))
            openSettings.click()
            selectSettingsSection("Apps", in: app)
            XCTAssertTrue(terminal.waitForExistence(timeout: 5))
            XCTAssertEqual(terminal.value as? String, "Terminal (Default)")
            XCTAssertEqual(editor.value as? String, "MockEditor")
            XCTAssertFalse(useDefault.exists)
            app.typeKey("w", modifierFlags: .command)
            XCTAssertTrue(terminal.waitForNonExistence(timeout: 5))

            submit(locked, in: app)
            let pathErrorSettings = app.descendants(matching: .any)["path-error-settings"].firstMatch
            XCTAssertTrue(pathErrorSettings.waitForExistence(timeout: 5))
            pathErrorSettings.click()
            selectSettingsSection("Access", in: app)
            XCTAssertTrue(openSystemSettings.waitForExistence(timeout: 5))
            app.typeKey("w", modifierFlags: .command)
        }
    }

    func testNavigationKeepsPathRowsHistoryAndTableFocusInSync() throws {
        try withExplorer { app, root in
            let a = root.appending(path: "A")
            let nested = a.appending(path: "Nested")
            let c = root.appending(path: "C")
            let back = app.buttons["Back"]
            let forward = app.buttons["Forward"]

            assertCommittedPath(root, in: app)
            XCTAssertFalse(back.isEnabled)
            XCTAssertFalse(forward.isEnabled)

            app.buttons["A"].click()
            assertCommittedPath(a, in: app)
            XCTAssertTrue(row("Nested", in: app).exists)
            XCTAssertTrue(back.isEnabled)
            back.click()
            assertCommittedPath(root, in: app)
            forward.click()
            assertCommittedPath(a, in: app)
            app.typeKey(.return, modifierFlags: [])
            assertCommittedPath(nested, in: app)
            XCTAssertTrue(row("inside.txt", in: app).exists)
            XCTAssertFalse(forward.isEnabled)

            app.typeKey(.leftArrow, modifierFlags: .option)
            assertCommittedPath(a, in: app)
            XCTAssertTrue(row("Nested", in: app).exists)
            XCTAssertTrue(forward.isEnabled)
            app.typeKey(.rightArrow, modifierFlags: .option)
            assertCommittedPath(nested, in: app)
            XCTAssertTrue(row("inside.txt", in: app).exists)
            XCTAssertFalse(forward.isEnabled)

            app.typeKey(.leftArrow, modifierFlags: .option)
            submit(c, in: app)
            assertCommittedPath(c, in: app)
            XCTAssertFalse(forward.isEnabled)
            XCTAssertEqual(selectedNames(in: app), ["1.txt"])

            submit(root.appending(path: "Missing"), in: app)
            XCTAssertTrue(app.descendants(matching: .any)["path-error"].firstMatch.waitForExistence(timeout: 3))
            XCTAssertEqual(names(in: app), files)
            XCTAssertTrue(back.isEnabled)
            XCTAssertFalse(forward.isEnabled)
            app.typeKey(.escape, modifierFlags: [])
            assertCommittedPath(c, in: app)
            XCTAssertFalse(app.descendants(matching: .any)["path-error"].firstMatch.exists)
            app.typeKey(.downArrow, modifierFlags: [])
            XCTAssertEqual(selectedNames(in: app), ["2.txt"])

            app.typeKey(.upArrow, modifierFlags: .option)
            assertCommittedPath(root, in: app)
            app.typeKey(.delete, modifierFlags: [])
            assertCommittedPath(c, in: app)
            XCTAssertEqual(names(in: app), files)
        }
    }

    func testLatestHeaderSortSurvivesRefreshAndSearchExit() throws {
        try withExplorer { app, root in
            @MainActor func assertOrder(_ expected: [String], line: UInt = #line) {
                let matches = NSPredicate { _, _ in self.names(in: app) == expected }
                let order = XCTNSPredicateExpectation(predicate: matches, object: nil)
                XCTAssertEqual(XCTWaiter.wait(for: [order], timeout: 5), .completed, line: line)
                XCTAssertEqual(names(in: app), expected, line: line)
            }

            let folder = submitFilesFolder(under: root, in: app)
            assertCommittedPath(folder, in: app)
            nameCell("3.txt", in: app).click()
            nameHeader(in: app).click()
            assertOrder(Array(files.reversed()))
            nameHeader(in: app).click()
            assertOrder(files)

            try Data(count: 8).write(to: folder.appending(path: "1.txt"))
            app.typeKey("r", modifierFlags: .command)
            app.buttons["Date Modified"].coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).click()
            let byModificationDate = ["2.txt", "3.txt", "4.txt", "5.txt", "1.txt"]
            assertOrder(byModificationDate)
            XCTAssertEqual(selectedNames(in: app), ["3.txt"])

            app.typeKey("f", modifierFlags: .command)
            app.typeText(".txt")
            XCTAssertTrue(row("1.txt", in: app).waitForExistence(timeout: 5))
            assertOrder(byModificationDate)
            nameCell("2.txt", in: app).click()
            app.typeKey("r", modifierFlags: .command)
            nameHeader(in: app).click()
            assertOrder(files)
            nameHeader(in: app).click()
            assertOrder(Array(files.reversed()))
            XCTAssertEqual(selectedNames(in: app), ["2.txt"])
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(app.textFields["explorer-search"].waitForNonExistence(timeout: 5))
            assertOrder(Array(files.reversed()))
            XCTAssertEqual(selectedNames(in: app), ["3.txt"])
        }
    }

    func testSelectionFollowsFilesThroughHeaderSortAndPathEditingOwnsTextKeys() throws {
        try withExplorer { app, root in
            let c = submitFilesFolder(under: root, in: app)
            assertCommittedPath(c, in: app)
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
            app.typeText(root.path + "/Z")
            app.typeKey(.leftArrow, modifierFlags: [])
            app.typeText("C")
            app.typeKey(.forwardDelete, modifierFlags: [])
            assertPathDraft(c.path, in: app)
            app.typeKey(.leftArrow, modifierFlags: .option)
            assertPathDraft(c.path, in: app)
            XCTAssertEqual(selectedNames(in: app), selection)

            app.typeKey("a", modifierFlags: .command)
            app.typeText(root.appending(path: "B").path)
            app.typeKey(.return, modifierFlags: [])
            assertCommittedPath(root.appending(path: "B"), in: app)
            XCTAssertTrue(row("File with spaces.txt", in: app).exists)

            app.typeKey(.leftArrow, modifierFlags: .option)
            assertCommittedPath(c, in: app)
            app.typeKey("a", modifierFlags: .command)
            XCTAssertEqual(selectedNames(in: app), Set(files))
        }
    }

    func testDetailsSizeChangesWithShortcutsAndContextMenuAndStopsAtBothLimits() throws {
        try withExplorer { app, root in
            let directory = submitFilesFolder(under: root, in: app)
            assertCommittedPath(directory, in: app)

            nameCell("2.txt", in: app).click()
            let item = row("2.txt", in: app)
            let standardHeight = item.frame.height
            app.typeKey("-", modifierFlags: .command)
            let minimumHeight = item.frame.height
            XCTAssertLessThan(minimumHeight, standardHeight)
            app.typeKey("-", modifierFlags: .command)
            XCTAssertEqual(item.frame.height, minimumHeight)

            app.typeKey("=", modifierFlags: .command)
            XCTAssertEqual(item.frame.height, standardHeight)
            app.typeKey("+", modifierFlags: .command)
            let largeHeight = item.frame.height
            XCTAssertGreaterThan(largeHeight, standardHeight)
            app.typeKey("=", modifierFlags: [.command, .shift])
            let maximumHeight = item.frame.height
            XCTAssertGreaterThan(maximumHeight, largeHeight)
            app.typeKey("=", modifierFlags: .command)
            XCTAssertEqual(item.frame.height, maximumHeight)

            nameCell("2.txt", in: app).rightClick()
            let decrease = app.menuItems.matching(identifier: "Decrease Details Size")
                .allElementsBoundByIndex.first(where: { $0.isHittable })
            try XCTUnwrap(decrease).click()
            XCTAssertEqual(item.frame.height, largeHeight)
            XCTAssertEqual(selectedNames(in: app), ["2.txt"])
            XCTAssertEqual(names(in: app), files)
        }
    }

    func testBrowseLayoutAndDetailsRowSizeAreRestoredAfterRelaunch() throws {
        try withExplorer { app, root in
            let layout = app.descendants(matching: .any)["browse-layout"].firstMatch
            let grid = app.descendants(matching: .any)["folder-icon-grid"].firstMatch
            let tile = grid.descendants(matching: .any)["A"].firstMatch
            let detailsRow = row("A", in: app)

            assertCommittedPath(root, in: app)
            nameCell("A", in: app).click()
            let standardHeight = detailsRow.frame.height
            app.typeKey("+", modifierFlags: .command)
            let resizedHeight = detailsRow.frame.height
            XCTAssertGreaterThan(resizedHeight, standardHeight)

            app.terminate()
            app.launch()
            XCTAssertTrue(detailsRow.waitForExistence(timeout: 5))
            XCTAssertEqual(detailsRow.frame.height, resizedHeight)

            var previousTileHeight: CGFloat = 0
            for size in ["Small Icons", "Medium Icons", "Large Icons"] {
                layout.click()
                layout.menuItems[size].click()
                XCTAssertTrue(tile.waitForExistence(timeout: 5))
                let tileHeight = tile.frame.height
                XCTAssertGreaterThan(tileHeight, previousTileHeight)
                previousTileHeight = tileHeight

                app.terminate()
                app.launch()
                XCTAssertTrue(tile.waitForExistence(timeout: 5))
                XCTAssertEqual(tile.frame.height, tileHeight)
            }

            layout.click()
            layout.menuItems["Details"].click()
            XCTAssertTrue(detailsRow.waitForExistence(timeout: 5))
            XCTAssertEqual(detailsRow.frame.height, resizedHeight)
            app.terminate()
            app.launch()
            XCTAssertTrue(detailsRow.waitForExistence(timeout: 5))
            XCTAssertEqual(detailsRow.frame.height, resizedHeight)

            layout.click()
            layout.menuItems["Icon Grid"].click()
            XCTAssertTrue(tile.waitForExistence(timeout: 5))
            XCTAssertEqual(tile.frame.height, previousTileHeight)
        }
    }

    func testBrowseLayoutsPreserveSelectionSortAndKeyboardActionsAndRestoreGridAfterSearch() throws {
        try withExplorer { app, root in
            let folder = root.appending(path: "C")
            let nested = folder.appending(path: "Nested")
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
            try Data().write(to: nested.appending(path: "A.txt"))
            try Data().write(to: nested.appending(path: "Z.txt"))
            submit(folder, in: app)
            assertCommittedPath(folder, in: app)

            let layoutMenu = app.descendants(matching: .any)["browse-layout"].firstMatch
            let grid = app.descendants(matching: .any)["folder-icon-grid"].firstMatch
            let details = app.outlines["folder-contents"]
            @MainActor func chooseLayout(_ title: String) {
                layoutMenu.click()
                layoutMenu.menuItems[title].click()
            }
            @MainActor func icon(_ name: String) -> XCUIElement {
                grid.descendants(matching: .any)[name].firstMatch
            }
            @MainActor func clickIcon(_ name: String) {
                icon(name).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
            }
            @MainActor func selectedIcons() -> Set<String> {
                Set((files + ["Nested", "Renamed.txt"]).filter { name in
                    let tile = icon(name)
                    return tile.exists && (tile.isSelected || tile.value as? String == "Selected")
                })
            }

            XCTAssertTrue(details.exists)
            XCTAssertFalse(grid.exists)
            nameHeader(in: app).click()
            XCTAssertEqual(names(in: app), ["Nested"] + Array(files.reversed()))
            nameCell("4.txt", in: app).click()
            XCTAssertEqual(selectedNames(in: app), ["4.txt"])
            XCUIElement.perform(withKeyModifiers: .command) { nameCell("2.txt", in: app).click() }
            XCTAssertEqual(selectedNames(in: app), ["4.txt", "2.txt"])

            app.typeKey("l", modifierFlags: .command)
            app.typeText(folder.path + "/draft")
            chooseLayout("Large Icons")
            XCTAssertTrue(icon("Nested").waitForExistence(timeout: 5))
            XCTAssertFalse(details.exists)
            XCTAssertEqual(selectedIcons(), ["4.txt", "2.txt"])
            assertPathDraft(folder.path + "/draft", in: app)
            app.typeKey(.leftArrow, modifierFlags: [])
            app.typeText("X")
            assertPathDraft(folder.path + "/drafXt", in: app)
            app.typeKey(.escape, modifierFlags: [])
            assertCommittedPath(folder, in: app)
            chooseLayout("Medium Icons")
            XCTAssertEqual(selectedIcons(), ["4.txt", "2.txt"])
            app.typeKey(.rightArrow, modifierFlags: [])
            XCTAssertEqual(selectedIcons(), ["3.txt"])
            chooseLayout("Small Icons")
            XCTAssertEqual(selectedIcons(), ["3.txt"])

            clickIcon("4.txt")
            XCUIElement.perform(withKeyModifiers: .command) { clickIcon("2.txt") }
            XCTAssertEqual(selectedIcons(), ["4.txt", "2.txt"])
            XCUIElement.perform(withKeyModifiers: .command) { clickIcon("2.txt") }
            XCTAssertEqual(selectedIcons(), ["4.txt"])
            XCUIElement.perform(withKeyModifiers: .shift) { clickIcon("2.txt") }
            XCTAssertEqual(selectedIcons(), ["4.txt", "3.txt", "2.txt"])
            app.typeKey(.leftArrow, modifierFlags: .shift)
            XCTAssertEqual(selectedIcons(), ["4.txt", "3.txt"])
            app.typeKey("a", modifierFlags: .command)
            XCTAssertEqual(selectedIcons(), Set(files + ["Nested"]))

            clickIcon("3.txt")
            app.typeKey(.F2, modifierFlags: [])
            let rename = app.textFields["rename-editor"]
            XCTAssertTrue(rename.waitForExistence(timeout: 5))
            XCTAssertEqual(app.textFields.matching(identifier: "rename-editor").count, 1)
            app.typeText("Renamed")
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(icon("Renamed.txt").waitForExistence(timeout: 5))
            XCTAssertEqual(selectedIcons(), ["Renamed.txt"])
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appending(path: "Renamed.txt").path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appending(path: "3.txt").path))

            app.typeKey("f", modifierFlags: .command)
            app.typeText("Renamed")
            let result = row("Renamed.txt", in: app)
            XCTAssertTrue(result.waitForExistence(timeout: 5))
            assertText(folder.path, in: result.staticTexts["search-containing-folder"])
            XCTAssertFalse(grid.exists)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(icon("Renamed.txt").waitForExistence(timeout: 5))
            XCTAssertEqual(selectedIcons(), ["Renamed.txt"])

            clickIcon("Nested")
            app.typeKey(.return, modifierFlags: [])
            assertCommittedPath(nested, in: app)
            XCTAssertTrue(icon("Z.txt").waitForExistence(timeout: 5))
            app.typeKey(.delete, modifierFlags: [])
            assertCommittedPath(folder, in: app)
            icon("Nested").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleClick()
            assertCommittedPath(nested, in: app)

            chooseLayout("Details")
            XCTAssertTrue(details.waitForExistence(timeout: 5))
            XCTAssertFalse(grid.exists)
            assertCommittedPath(nested, in: app)
            XCTAssertEqual(names(in: app), ["Z.txt", "A.txt"])
            app.typeKey(.downArrow, modifierFlags: [])
            XCTAssertEqual(selectedNames(in: app), ["A.txt"])
        }
    }

    func testLargeDragMovesOnlyToTheFinalFolderInBothLayouts() throws {
        try withExplorer { app, root in
            let manager = FileManager.default
            let files = (1...1_000).map { String(format: "%04d.txt", $0) }
            for icons in [false, true] {
                let source = root.appending(path: icons ? "Grid" : "Details")
                let destination = source.appending(path: "Archive")
                let other = source.appending(path: "Inbox")
                try manager.createDirectory(at: destination, withIntermediateDirectories: true)
                try manager.createDirectory(at: other, withIntermediateDirectories: false)
                for name in files { try Data().write(to: source.appending(path: name)) }
                submit(source, in: app)
                assertCommittedPath(source, in: app)
                let grid = app.descendants(matching: .any)["folder-icon-grid"].firstMatch
                if icons {
                    let layout = app.descendants(matching: .any)["browse-layout"].firstMatch
                    layout.click()
                    layout.menuItems["Small Icons"].click()
                    XCTAssertTrue(grid.waitForExistence(timeout: 5))
                }
                @MainActor func item(_ name: String) -> XCUIElement {
                    if icons { return grid.descendants(matching: .any)[name].firstMatch }
                    return row(name, in: app).cells.firstMatch.staticTexts[name]
                }
                let archive = item("Archive")
                let inbox = item("Inbox")
                let first = item(files[0])
                first.click()
                app.typeKey("a", modifierFlags: .command)
                XCUIElement.perform(withKeyModifiers: .command) {
                    archive.click()
                    inbox.click()
                }
                first.click(forDuration: 0.1, thenDragTo: item(files[1]))
                XCTAssertEqual(try manager.contentsOfDirectory(atPath: source.path).count, 1_002)
                first.click(forDuration: 0.1, thenDragTo: archive, withVelocity: .slow, thenHoldForDuration: 0.2)
                XCTAssertTrue(first.waitForNonExistence(timeout: 20))
                XCTAssertEqual(try manager.contentsOfDirectory(atPath: destination.path).sorted(), files)
                XCTAssertTrue(try manager.contentsOfDirectory(atPath: other.path).isEmpty)
                XCTAssertEqual(try manager.contentsOfDirectory(atPath: source.path).sorted(), ["Archive", "Inbox"])
            }
        }
    }

    func testDraggingSelectionOntoAFolderMovesOnlyTheSelectedFilesInBothLayouts() throws {
        try withExplorer { app, root in
            let source = root.appending(path: "C")
            let destination = source.appending(path: "Destination")
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
            submit(source, in: app)
            XCTAssertTrue(row("Destination", in: app).waitForExistence(timeout: 5))

            nameCell("1.txt", in: app).click()
            XCUIElement.perform(withKeyModifiers: .command) { nameCell("3.txt", in: app).click() }
            XCTAssertEqual(selectedNames(in: app), ["1.txt", "3.txt"])
            nameCell("1.txt", in: app).click(
                forDuration: 0.1, thenDragTo: nameCell("Destination", in: app),
                withVelocity: .default, thenHoldForDuration: 0.15
            )
            for name in ["1.txt", "3.txt"] {
                XCTAssertTrue(row(name, in: app).waitForNonExistence(timeout: 5))
                XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appending(path: name).path))
                XCTAssertFalse(FileManager.default.fileExists(atPath: source.appending(path: name).path))
            }

            XCTAssertFalse(selectedNames(in: app).contains("4.txt"))
            nameCell("4.txt", in: app).click(
                forDuration: 0.1, thenDragTo: nameCell("Destination", in: app),
                withVelocity: .default, thenHoldForDuration: 0.15
            )
            XCTAssertTrue(row("4.txt", in: app).waitForNonExistence(timeout: 5))
            XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appending(path: "4.txt").path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: source.appending(path: "4.txt").path))

            let layoutMenu = app.descendants(matching: .any)["browse-layout"].firstMatch
            layoutMenu.click()
            layoutMenu.menuItems["Medium Icons"].click()
            let grid = app.descendants(matching: .any)["folder-icon-grid"].firstMatch
            let tile = grid.descendants(matching: .any)["2.txt"].firstMatch
            let folder = grid.descendants(matching: .any)["Destination"].firstMatch
            XCTAssertTrue(tile.waitForExistence(timeout: 5))
            tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click(
                forDuration: 0.1, thenDragTo: folder.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            )
            XCTAssertTrue(tile.waitForNonExistence(timeout: 5))
            XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appending(path: "2.txt").path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: source.appending(path: "2.txt").path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: source.appending(path: "5.txt").path))
        }
    }

    func testPlainClicksReplaceOrClearDetailsSelection() throws {
        try withExplorer { app, root in
            let directory = submitFilesFolder(under: root, in: app)
            assertCommittedPath(directory, in: app)
            let blank = row("5.txt", in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1))
                .withOffset(CGVector(dx: 0, dy: 30))
            assertPlainClicksReplaceOrClearSelection(
                first: nameCell("1.txt", in: app), second: nameCell("2.txt", in: app), blank: blank,
                selection: { self.selectedNames(in: app) }
            )
        }
    }

    func testClickingAnotherGridTileCancelsRenameWithoutChangingTheFile() throws {
        try withExplorer { app, root in
            let folder = submitFilesFolder(under: root, in: app)
            assertCommittedPath(folder, in: app)
            chooseLayout("Medium Icons", in: app)
            let grid = app.descendants(matching: .any)["folder-icon-grid"].firstMatch
            let first = grid.descendants(matching: .any)["2.txt"].firstMatch
            let second = grid.descendants(matching: .any)["3.txt"].firstMatch
            XCTAssertTrue(first.waitForExistence(timeout: 5))
            first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
            app.typeKey(.F2, modifierFlags: [])
            let editor = app.textFields["rename-editor"]
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            app.typeText("Draft")
            second.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
            XCTAssertTrue(editor.waitForNonExistence(timeout: 3))
            XCTAssertTrue(second.isSelected || second.value as? String == "Selected")
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appending(path: "2.txt").path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appending(path: "Draft.txt").path))
        }
    }

    func testGridControlClickAndDoubleClickTargetTheVisibleFolder() throws {
        try withExplorer { app, root in
            let folder = root.appending(path: "A")
            submit(folder, in: app)
            assertCommittedPath(folder, in: app)
            chooseLayout("Medium Icons", in: app)
            let grid = app.descendants(matching: .any)["folder-icon-grid"].firstMatch
            let tile = grid.descendants(matching: .any)["Nested"].firstMatch
            XCTAssertTrue(tile.waitForExistence(timeout: 5))
            let center = tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            XCUIElement.perform(withKeyModifiers: .control) { center.click() }
            let copy = try XCTUnwrap(app.menuItems.matching(identifier: "Copy Path")
                .allElementsBoundByIndex.first(where: { $0.isHittable }))
            copy.click()
            let nested = folder.appending(path: "Nested")
            XCTAssertEqual(NSPasteboard.general.string(forType: .string), nested.path)
            center.doubleClick()
            assertCommittedPath(nested, in: app)
        }
    }

    func testPlainClicksReplaceOrClearIconGridSelection() throws {
        try withExplorer { app, root in
            let directory = submitFilesFolder(under: root, in: app)
            assertCommittedPath(directory, in: app)
            let layout = app.descendants(matching: .any)["browse-layout"].firstMatch
            layout.click()
            layout.menuItems["Small Icons"].click()
            let grid = app.descendants(matching: .any)["folder-icon-grid"].firstMatch
            @MainActor func tile(_ name: String) -> XCUIElement {
                grid.descendants(matching: .any)[name].firstMatch
            }
            XCTAssertTrue(tile("1.txt").waitForExistence(timeout: 5))
            let blank = tile("5.txt").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1))
                .withOffset(CGVector(dx: 0, dy: 30))
            assertPlainClicksReplaceOrClearSelection(
                first: tile("1.txt").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                second: tile("2.txt").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                blank: blank,
                selection: { Set(self.files.filter { tile($0).isSelected || tile($0).value as? String == "Selected" }) }
            )
        }
    }

    private func assertPlainClicksReplaceOrClearSelection(
        first: XCUICoordinate, second: XCUICoordinate, blank: XCUICoordinate, selection: () -> Set<String>
    ) {
        first.click()
        XCUIElement.perform(withKeyModifiers: .command) { second.click() }
        XCTAssertEqual(selection(), ["1.txt", "2.txt"])
        first.click()
        XCTAssertEqual(selection(), ["1.txt"])
        XCUIElement.perform(withKeyModifiers: .shift) { second.click() }
        XCTAssertEqual(selection(), ["1.txt", "2.txt"])
        blank.click()
        XCTAssertTrue(selection().isEmpty)
    }

    func testDraggingFromEmptyFileAreaSelectsIntersectingRowsAndTiles() throws {
        try withExplorer { app, root in
            submit(root.appending(path: "C"), in: app)
            let lastRow = row("5.txt", in: app)
            XCTAssertTrue(lastRow.waitForExistence(timeout: 5))
            lastRow.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 1))
                .withOffset(CGVector(dx: 0, dy: 25))
                .click(forDuration: 0.1, thenDragTo: nameCell("4.txt", in: app))
            XCTAssertEqual(selectedNames(in: app), ["4.txt", "5.txt"])

            let layoutMenu = app.descendants(matching: .any)["browse-layout"].firstMatch
            layoutMenu.click()
            layoutMenu.menuItems["Small Icons"].click()
            let grid = app.descendants(matching: .any)["folder-icon-grid"].firstMatch
            let first = grid.descendants(matching: .any)["1.txt"].firstMatch
            let second = grid.descendants(matching: .any)["2.txt"].firstMatch
            XCTAssertTrue(first.waitForExistence(timeout: 5))
            XCTAssertEqual(first.frame.minY, second.frame.minY)
            first.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 1))
                .withOffset(CGVector(dx: 0, dy: 3))
                .click(forDuration: 0.1, thenDragTo: second.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
            XCTAssertEqual(Set(files.filter { name in
                let tile = grid.descendants(matching: .any)[name].firstMatch
                return tile.isSelected || tile.value as? String == "Selected"
            }), ["1.txt", "2.txt"])
        }
    }

    func testOpeningATabDismissesThePreviousTabsFileMenu() throws {
        try withExplorer { app, root in
            let directory = submitFilesFolder(under: root, in: app)
            assertCommittedPath(directory, in: app)
            nameCell("2.txt", in: app).rightClick()
            let copy = try XCTUnwrap(app.menuItems.matching(identifier: "Copy Files")
                .allElementsBoundByIndex.first(where: { $0.isHittable }))
            app.typeKey("t", modifierFlags: .command)
            XCTAssertTrue(copy.waitForNonExistence(timeout: 5))
            XCTAssertEqual(app.buttons.matching(identifier: "browser-tab").count, 2)
            app.typeKey("w", modifierFlags: .command)
            XCTAssertEqual(app.buttons.matching(identifier: "browser-tab").count, 1)
            assertCommittedPath(directory, in: app)
        }
    }

    func testCancellingCodeEditorChoiceLeavesTheFileSelectedAndPromptsAgain() throws {
        try withExplorer { app, root in
            let directory = submitFilesFolder(under: root, in: app)
            assertCommittedPath(directory, in: app)
            nameCell("2.txt", in: app).click()
            for _ in 0..<2 {
                nameCell("2.txt", in: app).rightClick()
                let open = try XCTUnwrap(app.menuItems.matching(identifier: "Open in Code Editor")
                    .allElementsBoundByIndex.first(where: { $0.isHittable }))
                open.click()
                let sheet = app.sheets.firstMatch
                XCTAssertTrue(sheet.buttons["Choose"].waitForExistence(timeout: 5))
                sheet.buttons["Cancel"].click()
                XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
                XCTAssertEqual(selectedNames(in: app), ["2.txt"])
            }
        }
    }

    func testContextMenusCopyTheClickedFileOrTheExistingSelectionInBothLayouts() throws {
        try withExplorer { app, root in
            let directory = submitFilesFolder(under: root, in: app)
            assertCommittedPath(directory, in: app)
            let clipboard = NSPasteboard.general
            for icons in [false, true] {
                let grid = app.descendants(matching: .any)["folder-icon-grid"].firstMatch
                if icons {
                    let layout = app.descendants(matching: .any)["browse-layout"].firstMatch
                    layout.click()
                    layout.menuItems["Medium Icons"].click()
                    XCTAssertTrue(grid.waitForExistence(timeout: 5))
                }

                @MainActor func item(_ name: String) -> XCUICoordinate {
                    if icons {
                        return grid.descendants(matching: .any)[name].firstMatch
                            .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                    }
                    return nameCell(name, in: app)
                }

                let selection = ["2.txt", "3.txt"]
                item("1.txt").click()
                item("2.txt").click()
                XCUIElement.perform(withKeyModifiers: .command) { item("3.txt").click() }
                for (clicked, targets) in [("4.txt", ["4.txt"]), ("2.txt", selection), ("3.txt", selection)] {
                    let generation = clipboard.changeCount
                    item(clicked).rightClick()
                    for title in ["Open in Terminal", "Open in Code Editor"] {
                        XCTAssertTrue(app.menuItems.matching(identifier: title).allElementsBoundByIndex
                            .contains(where: { $0.isHittable && $0.isEnabled }), title)
                    }
                    XCTAssertEqual(app.menuItems.matching(identifier: "Open With").allElementsBoundByIndex
                        .contains(where: { $0.isHittable && $0.isEnabled }), targets.count == 1)
                    XCTAssertFalse(app.menuItems["Set Default App"].exists)
                    if targets.count == 1 {
                        let openWith = try XCTUnwrap(app.menuItems.matching(identifier: "Open With")
                            .allElementsBoundByIndex.first(where: { $0.isHittable }))
                        openWith.hover()
                        let selectDefault = app.menuItems["Select Default App…"].firstMatch
                        XCTAssertTrue(selectDefault.waitForExistence(timeout: 5))
                        selectDefault.click()

                        let sheet = app.sheets.firstMatch
                        XCTAssertTrue(sheet.staticTexts["Select Default App"].waitForExistence(timeout: 5))
                        XCTAssertTrue(sheet.popUpButtons.firstMatch.exists)
                        XCTAssertTrue(sheet.buttons["Set Default"].isEnabled)
                        sheet.buttons["Cancel"].click()
                        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))

                        item(clicked).rightClick()
                    }
                    let share = try XCTUnwrap(app.menuItems.matching(identifier: "Share")
                        .allElementsBoundByIndex.first(where: { $0.isHittable && $0.isEnabled }))
                    let browser = app.windows.firstMatch.frame
                    share.click()
                    let picker = app.sheets.firstMatch
                    XCTAssertTrue(picker.waitForExistence(timeout: 5))
                    let title = targets.count == 1 ? "Share “\(clicked)”" : "Share 2 files"
                    XCTAssertTrue(picker.staticTexts[title].exists)
                    XCTAssertEqual(picker.frame.midX, browser.midX, accuracy: 2)
                    XCTAssertEqual(picker.frame.midY, browser.midY, accuracy: 2)
                    XCTAssertTrue(picker.buttons["Cancel"].exists)
                    app.typeKey(.escape, modifierFlags: [])
                    XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
                    if icons {
                        let selected = files.filter { name in
                            let tile = grid.descendants(matching: .any)[name].firstMatch
                            return tile.isSelected || tile.value as? String == "Selected"
                        }
                        XCTAssertEqual(selected, selection)
                    } else {
                        XCTAssertEqual(selectedNames(in: app), Set(selection))
                    }
                    item(clicked).rightClick()
                    let copy = try XCTUnwrap(app.menuItems.matching(identifier: "Copy Files")
                        .allElementsBoundByIndex.first(where: { $0.isHittable }))
                    copy.click()
                    XCTAssertGreaterThan(clipboard.changeCount, generation)
                    assertClipboardURLs(targets.map { directory.appending(path: $0) })
                }
            }
        }
    }

    func testCopyPathConfirmsTheSelectionClickedItemOrCurrentFolderInBothLayouts() throws {
        try withExplorer { app, root in
            let filename = "File with spaces.txt"
            let file = root.appending(path: filename)
            try Data().write(to: file)
            submit(root, in: app)
            assertCommittedPath(root, in: app)

            for icons in [false, true] {
                let grid = app.descendants(matching: .any)["folder-icon-grid"].firstMatch
                if icons {
                    let layout = app.descendants(matching: .any)["browse-layout"].firstMatch
                    layout.click()
                    layout.menuItems["Medium Icons"].click()
                    XCTAssertTrue(grid.waitForExistence(timeout: 5))
                }

                @MainActor func item(_ name: String) -> XCUICoordinate {
                    if icons {
                        return grid.descendants(matching: .any)[name].firstMatch
                            .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                    }
                    return nameCell(name, in: app)
                }

                let pane = icons ? grid : app.outlines["folder-contents"]
                let blank = pane.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
                let clipboard = NSPasteboard.general
                let confirmation = app.descendants(matching: .any)["path-copy-confirmation"].firstMatch
                blank.click()
                let generation = clipboard.changeCount
                app.typeKey("c", modifierFlags: [.command, .shift])
                XCTAssertGreaterThan(clipboard.changeCount, generation)
                XCTAssertEqual(clipboard.string(forType: .string), root.path)
                XCTAssertEqual(confirmation.label, "Path copied")

                item(filename).click()
                app.typeKey("c", modifierFlags: [.command, .shift])
                XCTAssertEqual(clipboard.string(forType: .string), file.path)
                XCTAssertEqual(confirmation.label, "Path copied")
                app.typeKey("l", modifierFlags: .command)
                app.typeKey("v", modifierFlags: .command)
                assertPathDraft(file.path, in: app)
                app.typeKey(.escape, modifierFlags: [])
                item(filename).click()
                copyFiles([file], in: app)

                item("A").click()
                app.typeKey("c", modifierFlags: [.command, .shift])
                XCTAssertEqual(clipboard.string(forType: .string), root.appending(path: "A").path)
                XCTAssertEqual(confirmation.label, "Path copied")
                let second = item("B")
                XCUIElement.perform(withKeyModifiers: .command) { second.click() }
                if icons {
                    for name in ["A", "B"] {
                        let tile = grid.descendants(matching: .any)[name].firstMatch
                        XCTAssertTrue(tile.isSelected || tile.value as? String == "Selected")
                    }
                } else {
                    XCTAssertEqual(selectedNames(in: app), ["A", "B"])
                }
                app.typeKey("c", modifierFlags: [.command, .shift])
                XCTAssertEqual(clipboard.string(forType: .string), ["A", "B"].map { root.appending(path: $0).path }.joined(separator: "\n"))
                XCTAssertEqual(confirmation.label, "2 paths copied")

                for name in ["B", "A", filename] {
                    item(name).rightClick()
                    try XCTUnwrap(app.menuItems.matching(identifier: "Copy Path")
                        .allElementsBoundByIndex.first(where: { $0.isHittable })).click()
                    XCTAssertEqual(clipboard.string(forType: .string), root.appending(path: name).path)
                    XCTAssertEqual(confirmation.label, "Path copied")
                }

                blank.rightClick()
                let copyFolder = app.menuItems["Copy Current Folder Path"].firstMatch
                XCTAssertTrue(copyFolder.waitForExistence(timeout: 5))
                copyFolder.click()
                XCTAssertEqual(clipboard.string(forType: .string), root.path)
                XCTAssertEqual(confirmation.label, "Path copied")
                XCTAssertTrue(confirmation.waitForNonExistence(timeout: 4))
            }
        }
    }

    func testQuickLookArrowsMoveDetailsSelectionWithThePreview() throws {
        try withQuickLookFiles { app, names in
            let preview = app.windows["quick-look-preview"]
            let first = names[0]
            let second = names[1]
            nameCell(first, in: app).click()
            openQuickLook(for: first, panel: preview, in: app)

            for (key, filename) in [(XCUIKeyboardKey.upArrow, first), (.downArrow, second),
                                    (.upArrow, first), (.downArrow, second)] {
                app.typeKey(key, modifierFlags: [])
                assertQuickLookTitle(filename, panel: preview)
                XCTAssertEqual(selectedNames(in: app), [filename])
            }

            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
            XCTAssertEqual(selectedNames(in: app), [second])
            app.typeKey(.downArrow, modifierFlags: [])
            XCTAssertEqual(selectedNames(in: app), [names[2]])
        }
    }

    func testQuickLookArrowsMoveGridSelectionInThePressedDirection() throws {
        try withQuickLookFiles { app, names in
            let window = app.windows.firstMatch
            if window.frame.width < 1000 { resize(window, to: 1000) }
            let layout = app.descendants(matching: .any)["browse-layout"].firstMatch
            layout.click()
            layout.menuItems["Large Icons"].click()
            let grid = app.descendants(matching: .any)["folder-icon-grid"].firstMatch
            let first = grid.descendants(matching: .any)[names[0]].firstMatch
            let right = grid.descendants(matching: .any)[names[1]].firstMatch
            XCTAssertTrue(first.waitForExistence(timeout: 5))
            let origin = first.frame
            let below = try XCTUnwrap(names.dropFirst(2).first { name in
                let tile = grid.descendants(matching: .any)[name].firstMatch
                return tile.exists && abs(tile.frame.midX - origin.midX) < 1 && tile.frame.minY > origin.minY
            })

            let preview = app.windows["quick-look-preview"]
            first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
            openQuickLook(for: names[0], panel: preview, in: app)
            for (key, filename) in [(XCUIKeyboardKey.leftArrow, names[0]), (.downArrow, below),
                                    (.upArrow, names[0]), (.rightArrow, names[1]), (.leftArrow, names[0]),
                                    (.rightArrow, names[1])] {
                app.typeKey(key, modifierFlags: [])
                assertQuickLookTitle(filename, panel: preview)
                let tile = grid.descendants(matching: .any)[filename].firstMatch
                XCTAssertTrue(tile.isSelected || tile.value as? String == "Selected")
            }

            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
            XCTAssertTrue(right.isSelected || right.value as? String == "Selected")
            app.typeKey(.leftArrow, modifierFlags: [])
            XCTAssertTrue(first.isSelected || first.value as? String == "Selected")
            app.typeKey(.rightArrow, modifierFlags: .shift)
            XCTAssertTrue(first.isSelected || first.value as? String == "Selected")
            XCTAssertTrue(right.isSelected || right.value as? String == "Selected")
        }
    }

    func testQuickLookPreservesFileSelectionAndReturnsKeyboardFocusInDetailsAndIconGrid() throws {
        try withExplorer { app, root in
            let folder = root.appending(path: "Preview Fixtures", directoryHint: .isDirectory)
            let nested = folder.appending(path: "Nested", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
            let image = "A Preview.png"
            let pdf = "B Preview.pdf"
            let nestedPDF = "Nested Preview.pdf"
            try writePreviewFixtures(image: folder.appending(path: image), pdf: folder.appending(path: pdf))
            try FileManager.default.copyItem(at: folder.appending(path: pdf), to: nested.appending(path: nestedPDF))

            submit(folder, in: app)
            assertCommittedPath(folder, in: app)
            XCTAssertTrue(row(image, in: app).waitForExistence(timeout: 5))

            let preview = app.windows["quick-look-preview"]
            nameCell(image, in: app).click()
            openQuickLook(for: image, panel: preview, in: app)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
            XCTAssertEqual(selectedNames(in: app), [image])

            app.typeKey(.downArrow, modifierFlags: [])
            XCTAssertEqual(selectedNames(in: app), [pdf])
            openQuickLook(for: pdf, panel: preview, in: app)
            app.typeKey(.space, modifierFlags: [])
            XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
            XCTAssertEqual(selectedNames(in: app), [pdf])

            let layout = app.descendants(matching: .any)["browse-layout"].firstMatch
            layout.click()
            layout.menuItems["Medium Icons"].click()
            let grid = app.descendants(matching: .any)["folder-icon-grid"].firstMatch
            let imageIcon = grid.descendants(matching: .any)[image].firstMatch
            let pdfIcon = grid.descendants(matching: .any)[pdf].firstMatch
            XCTAssertTrue(pdfIcon.waitForExistence(timeout: 5))
            pdfIcon.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
            openQuickLook(for: pdf, panel: preview, in: app)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
            XCTAssertTrue(pdfIcon.isSelected || pdfIcon.value as? String == "Selected")

            app.typeKey(.leftArrow, modifierFlags: [])
            XCTAssertTrue(imageIcon.isSelected || imageIcon.value as? String == "Selected")
            openQuickLook(for: image, panel: preview, in: app)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
            XCTAssertTrue(imageIcon.isSelected || imageIcon.value as? String == "Selected")
            app.typeKey(.rightArrow, modifierFlags: [])
            XCTAssertTrue(pdfIcon.isSelected || pdfIcon.value as? String == "Selected")

            app.typeKey("l", modifierFlags: .command)
            app.typeText("draft")
            app.typeKey(.space, modifierFlags: [])
            app.typeText("path")
            assertPathDraft("draft path", in: app)
            XCTAssertFalse(preview.exists)
            app.typeKey(.escape, modifierFlags: [])

            app.typeKey("f", modifierFlags: .command)
            app.typeText("Nested")
            app.typeKey(.space, modifierFlags: [])
            app.typeText("Preview")
            let search = app.textFields["explorer-search"]
            assertText("Nested Preview", in: search)
            XCTAssertFalse(preview.exists)
            let result = row(nestedPDF, in: app)
            XCTAssertTrue(result.waitForExistence(timeout: 5))
            assertText(nested.path, in: result.staticTexts["search-containing-folder"])
            nameCell(nestedPDF, in: app).click()
            openQuickLook(for: nestedPDF, panel: preview, in: app)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
            XCTAssertTrue(search.exists)
            XCTAssertEqual(selectedNames(in: app), [nestedPDF])
        }
    }

    func testTypeToSelectMatchesAcrossDetailsIconGridAndSearchAndSharesSpaceWithQuickLook() throws {
        try withExplorer { app, root in
            let folder = root.appending(path: "TypeSelect", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for name in ["Alpha.txt", "Apricot.txt", "Café.txt", "Zeta.txt"] {
                try Data().write(to: folder.appending(path: name))
            }
            for index in 1...40 {
                let padded = String(format: "%02d", index)
                try Data().write(to: folder.appending(path: "Item \(padded).txt"))
            }
            let sampleImage = root.appending(path: "Sample.png")
            let reportAlpha = folder.appending(path: "Report alpha.pdf")
            let reportBeta = folder.appending(path: "Report beta.pdf")
            try writePreviewFixtures(image: sampleImage, pdf: reportAlpha)
            try FileManager.default.copyItem(at: reportAlpha, to: reportBeta)

            submit(folder, in: app)
            assertCommittedPath(folder, in: app)
            XCTAssertTrue(row("Alpha.txt", in: app).waitForExistence(timeout: 5))

            let preview = app.windows["quick-look-preview"]

            app.typeText("ze")
            assertDetailsRowSelected("Zeta.txt", in: app)
            XCTAssertTrue(row("Zeta.txt", in: app).isHittable)

            app.typeText("a")
            assertDetailsRowSelected("Alpha.txt", in: app)
            XCTAssertTrue(row("Alpha.txt", in: app).isHittable)

            app.typeText("z")
            assertDetailsRowSelected("Zeta.txt", in: app)
            XCTAssertTrue(row("Zeta.txt", in: app).isHittable)

            Thread.sleep(forTimeInterval: 1.2)
            app.typeText("cafe")
            assertDetailsRowSelected("Café.txt", in: app)

            app.typeKey(.escape, modifierFlags: [])
            app.typeText("aa")
            assertDetailsRowSelected("Apricot.txt", in: app)

            app.typeKey(.escape, modifierFlags: [])
            app.typeText("aaa")
            assertDetailsRowSelected("Apricot.txt", in: app)

            app.typeKey(.escape, modifierFlags: [])
            app.typeText("report b")
            assertDetailsRowSelected("Report beta.pdf", in: app)
            XCTAssertFalse(preview.exists)

            Thread.sleep(forTimeInterval: 1.2)
            openQuickLook(for: "Report beta.pdf", panel: preview, in: app)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(preview.waitForNonExistence(timeout: 5))

            app.typeKey("l", modifierFlags: .command)
            app.typeText("alpha")
            assertPathDraft("alpha", in: app)
            app.typeKey(.escape, modifierFlags: [])
            assertDetailsRowSelected("Report beta.pdf", in: app)

            app.typeKey(.F2, modifierFlags: [])
            let renameEditor = app.textFields["rename-editor"]
            XCTAssertTrue(renameEditor.waitForExistence(timeout: 5))
            app.typeText("zeta")
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(renameEditor.waitForNonExistence(timeout: 5))
            assertDetailsRowSelected("Report beta.pdf", in: app)

            chooseLayout("Medium Icons", in: app)
            let grid = app.descendants(matching: .any)["folder-icon-grid"].firstMatch
            XCTAssertTrue(grid.waitForExistence(timeout: 5))

            app.typeText("aa")
            assertGridSelected("Apricot.txt", in: grid)

            app.typeText("z")
            assertGridSelected("Zeta.txt", in: grid)
            app.typeKey(.leftArrow, modifierFlags: [])
            assertGridSelected("Report beta.pdf", in: grid)

            app.typeText("cafe")
            assertGridSelected("Café.txt", in: grid)

            app.typeKey(.escape, modifierFlags: [])
            app.typeText("report b")
            assertGridSelected("Report beta.pdf", in: grid)
            XCTAssertFalse(preview.exists)

            app.typeKey(.rightArrow, modifierFlags: [])
            assertGridSelected("Zeta.txt", in: grid)
            app.typeKey(.leftArrow, modifierFlags: [])
            assertGridSelected("Report beta.pdf", in: grid)

            openQuickLook(for: "Report beta.pdf", panel: preview, in: app)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(preview.waitForNonExistence(timeout: 5))

            app.typeKey("f", modifierFlags: .command)
            app.typeText("report")
            XCTAssertTrue(row("Report beta.pdf", in: app).waitForExistence(timeout: 5))
            app.typeKey(.return, modifierFlags: [])
            app.typeText("report b")
            assertDetailsRowSelected("Report beta.pdf", in: app)
            XCTAssertFalse(preview.exists)
        }
    }

    func testDoubleClickOpensTheClickedFolder() throws {
        try withExplorer { app, root in
            assertCommittedPath(root, in: app)
            nameCell("B", in: app).doubleClick()
            assertCommittedPath(root.appending(path: "B"), in: app)
            XCTAssertTrue(row("File with spaces.txt", in: app).exists)
        }
    }

    func testBreadcrumbsOpenVisibleAndHiddenAncestorsAndKeepTheCommittedFolderAfterInvalidEditing() throws {
        try withExplorer { app, root in
            let window = app.windows.firstMatch
            if window.frame.width < 960 { resize(window, to: 960) }
            let hidden = root.appending(path: "Hidden Fixture")
            let deep = (1...12).reduce(hidden) { $0.appending(path: "Level \($1)") }
            let nearby = deep.appending(path: "Near")
            let leaf = nearby.appending(path: "Middle/Leaf")
            let destination = root.appending(path: "B")
            let missing = root.appending(path: "Missing")
            try FileManager.default.createDirectory(at: leaf, withIntermediateDirectories: true)
            try Data().write(to: leaf.appending(path: "leaf.txt"))

            submit(leaf, in: app)
            assertCommittedPath(leaf, in: app)
            assertText("Leaf", in: app.buttons["breadcrumb-current-folder"])
            XCTAssertTrue(row("leaf.txt", in: app).exists)
            app.buttons["breadcrumb-current-folder"].click()
            assertPathDraft(leaf.path, in: app)
            app.typeKey(.escape, modifierFlags: [])
            assertCommittedPath(leaf, in: app)
            app.buttons["Go to Near"].click()
            assertCommittedPath(nearby, in: app)
            XCTAssertTrue(row("Middle", in: app).exists)

            let back = app.buttons["Back"]
            back.click()
            assertCommittedPath(leaf, in: app)
            resize(window, to: 650)
            XCTAssertLessThanOrEqual(window.frame.width, 730)
            assertText("Leaf", in: app.buttons["breadcrumb-current-folder"])
            XCTAssertFalse(app.buttons["Go to Hidden Fixture"].exists)
            let tabs = app.descendants(matching: .any)["browser-tabs"].firstMatch
            let actions = app.descendants(matching: .any)["file-actions"].firstMatch
            XCTAssertLessThan(tabs.frame.midY, back.frame.midY)
            XCTAssertLessThan(back.frame.midY, actions.frame.midY)
            XCTAssertTrue(window.buttons["_XCUI:CloseWindow"].exists)
            XCTAssertFalse(window.staticTexts["File Explorer"].exists)
            let chrome = XCTAttachment(screenshot: window.screenshot())
            chrome.name = "Browser chrome at minimum width"
            chrome.lifetime = .keepAlways
            add(chrome)

            let overflow = app.descendants(matching: .any)["breadcrumb-overflow"].firstMatch
            overflow.click()
            overflow.menuItems["Hidden Fixture"].click()
            assertCommittedPath(hidden, in: app)
            XCTAssertTrue(row("Level 1", in: app).exists)
            back.click()
            assertCommittedPath(leaf, in: app)

            app.buttons["edit-path"].coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).click()
            assertPathDraft(leaf.path, in: app)
            app.typeText(destination.path)
            app.typeKey(.return, modifierFlags: [])
            assertCommittedPath(destination, in: app)
            XCTAssertTrue(row("File with spaces.txt", in: app).exists)

            let recent = app.descendants(matching: .any)["recent-locations"].firstMatch
            recent.click()
            XCTAssertTrue(recent.menuItems.firstMatch.isEnabled)
            app.typeKey(.escape, modifierFlags: [])

            app.typeKey("l", modifierFlags: .command)
            assertPathDraft(destination.path, in: app)
            app.typeText("Unsubmitted")
            app.typeKey("l", modifierFlags: .command)
            app.typeText(missing.path)
            app.typeKey(.return, modifierFlags: [])
            let pathError = app.descendants(matching: .any)["path-error"].firstMatch
            XCTAssertTrue(pathError.waitForExistence(timeout: 5))
            XCTAssertTrue(window.frame.contains(pathError.frame))
            XCTAssertEqual(tabs.frame.midY, window.buttons["_XCUI:CloseWindow"].frame.midY, accuracy: 8)
            assertPathDraft(missing.path, in: app)
            XCTAssertTrue(row("File with spaces.txt", in: app).exists)
            app.typeKey(.escape, modifierFlags: [])
            assertCommittedPath(destination, in: app)
            XCTAssertFalse(app.descendants(matching: .any)["path-error"].firstMatch.exists)
            back.click()
            assertCommittedPath(leaf, in: app)
            XCTAssertEqual(selectedNames(in: app), ["leaf.txt"])
        }
    }

    func testSelectionAtTheEndOfALargeListingSurvivesLayoutChangeAndRefresh() throws {
        try withExplorer { app, root in
            let folder = root.appending(path: "Large")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            for index in 1...10_000 {
                try Data().write(to: folder.appending(path: String(format: "%05d.txt", index)))
            }
            let first = folder.appending(path: "00001.txt")
            let second = folder.appending(path: "00002.txt")
            let window = app.windows.firstMatch
            if window.frame.width < 1100 { resize(window, to: 1100) }
            let origin = window.frame.origin
            let header = nameHeader(in: app).screenPoint
            let layout = app.descendants(matching: .any)["browse-layout"].firstMatch.frame
            let corner = window.coordinate(withNormalizedOffset: .zero)
            let sortButton = corner.withOffset(CGVector(dx: header.x - origin.x, dy: header.y - origin.y))
            let layoutButton = corner.withOffset(CGVector(dx: layout.midX - origin.x, dy: layout.midY - origin.y))
            submit(folder, in: app)
            assertCommittedPath(folder, in: app)
            app.typeKey(.downArrow, modifierFlags: .shift)
            copyFiles([first, second], in: app)
            sortButton.click()
            copyFiles([second, first], in: app)

            layoutButton.click()
            app.typeKey("s", modifierFlags: [])
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(app.descendants(matching: .any)["folder-icon-grid"].firstMatch.waitForExistence(timeout: 5))
            copyFiles([second, first], in: app)
            try FileManager.default.removeItem(at: first)
            app.typeKey("r", modifierFlags: .command)
            XCTAssertTrue(app.staticTexts["1 of \(9_999.formatted()) selected"].waitForExistence(timeout: 10))
            copyFiles([second], in: app)
        }
    }

    func testRefreshUpdatesOnlyTheActiveTabAndKeepsItsHistorySortAndSurvivingSelection() throws {
        try withExplorer { app, root in
            let a = root.appending(path: "A")
            let c = submitFilesFolder(under: root, in: app)
            assertCommittedPath(c, in: app)
            nameCell("1.txt", in: app).click()
            app.typeKey("t", modifierFlags: .command)
            submit(a, in: app)
            assertCommittedPath(a, in: app)
            submit(c, in: app)
            assertCommittedPath(c, in: app)
            nameHeader(in: app).click()
            XCTAssertEqual(names(in: app), Array(files.reversed()))
            nameCell("3.txt", in: app).click()
            XCUIElement.perform(withKeyModifiers: .command) { nameCell("2.txt", in: app).click() }
            XCTAssertEqual(selectedNames(in: app), ["2.txt", "3.txt"])

            let manager = FileManager.default
            try manager.removeItem(at: c.appending(path: "2.txt"))
            try manager.moveItem(at: c.appending(path: "5.txt"), to: c.appending(path: "6.txt"))
            try Data().write(to: c.appending(path: "7.txt"))
            app.typeKey("r", modifierFlags: .command)
            XCTAssertTrue(row("7.txt", in: app).waitForExistence(timeout: 5))
            assertCommittedPath(c, in: app)
            XCTAssertEqual(names(in: app), ["7.txt", "6.txt", "4.txt", "3.txt", "1.txt"])
            XCTAssertEqual(selectedNames(in: app), ["3.txt"])
            try manager.removeItem(at: c.appending(path: "7.txt"))
            app.buttons["Refresh"].click()
            XCTAssertTrue(row("7.txt", in: app).waitForNonExistence(timeout: 5))
            app.buttons["Back"].click()
            assertCommittedPath(a, in: app)
            app.buttons["Forward"].click()
            assertCommittedPath(c, in: app)

            app.buttons.matching(identifier: "browser-tab").element(boundBy: 0).click()
            assertCommittedPath(c, in: app)
            XCTAssertTrue(row("6.txt", in: app).waitForExistence(timeout: 5))
            XCTAssertEqual(names(in: app), ["1.txt", "3.txt", "4.txt", "6.txt"])
            XCTAssertEqual(selectedNames(in: app), ["1.txt"])
        }
    }

    func testOpenFoldersAutoRefreshAcrossDetailsIconGridAndTabs() throws {
        try withExplorer { app, root in
            let a = root.appending(path: "A")
            let c = submitFilesFolder(under: root, in: app)
            assertCommittedPath(c, in: app)
            nameCell("1.txt", in: app).click()
            XCTAssertEqual(selectedNames(in: app), ["1.txt"])

            app.typeKey("t", modifierFlags: .command)
            submit(a, in: app)
            assertCommittedPath(a, in: app)

            app.typeKey("t", modifierFlags: .command)
            submit(c, in: app)
            assertCommittedPath(c, in: app)
            nameHeader(in: app).click()
            XCTAssertEqual(names(in: app), Array(files.reversed()))
            nameCell("3.txt", in: app).click()

            let layoutMenu = app.descendants(matching: .any)["browse-layout"].firstMatch
            let grid = app.descendants(matching: .any)["folder-icon-grid"].firstMatch
            layoutMenu.click()
            layoutMenu.menuItems["Large Icons"].click()
            XCTAssertTrue(grid.descendants(matching: .any)["3.txt"].firstMatch.waitForExistence(timeout: 5))

            let manager = FileManager.default
            try manager.removeItem(at: c.appending(path: "2.txt"))
            try manager.moveItem(at: c.appending(path: "5.txt"), to: c.appending(path: "6.txt"))
            try Data("new".utf8).write(to: c.appending(path: "7.txt"))

            XCTAssertTrue(grid.descendants(matching: .any)["7.txt"].firstMatch.waitForExistence(timeout: 5))
            XCTAssertTrue(grid.descendants(matching: .any)["6.txt"].firstMatch.waitForExistence(timeout: 5))
            XCTAssertTrue(grid.descendants(matching: .any)["2.txt"].firstMatch.waitForNonExistence(timeout: 5))
            let selectedTile = grid.descendants(matching: .any)["3.txt"].firstMatch
            XCTAssertTrue(selectedTile.isSelected || selectedTile.value as? String == "Selected")

            app.buttons.matching(identifier: "browser-tab").element(boundBy: 0).click()
            assertCommittedPath(c, in: app)
            XCTAssertTrue(row("7.txt", in: app).waitForExistence(timeout: 5))
            XCTAssertEqual(names(in: app), ["1.txt", "3.txt", "4.txt", "6.txt", "7.txt"])
            XCTAssertEqual(selectedNames(in: app), ["1.txt"])

            app.buttons.matching(identifier: "browser-tab").element(boundBy: 1).click()
            assertCommittedPath(a, in: app)
            XCTAssertEqual(names(in: app), ["Nested"])
        }
    }

    func testNewFolderUsesTheShortcutFileMenuAndBlankSpaceInBothLayouts() throws {
        try withExplorer { app, root in
            let directory = root.appending(path: "B")
            submit(directory, in: app)
            assertCommittedPath(directory, in: app)
            let fileMenu = app.menuBars.menuBarItems["File"]
            let grid = app.descendants(matching: .any)["folder-icon-grid"].firstMatch
            for icons in [false, true] {
                if icons {
                    chooseLayout("Medium Icons", in: app)
                    XCTAssertTrue(grid.waitForExistence(timeout: 5))
                }
                @MainActor func create(_ source: String) throws {
                    let name = source + (icons ? " Grid" : " Details")
                    submitNewFolder(name, in: app)
                    let folder = icons ? grid.descendants(matching: .any)[name].firstMatch : row(name, in: app)
                    XCTAssertTrue(folder.waitForExistence(timeout: 5))
                    XCTAssertTrue(try directory.appending(path: name).resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
                }

                app.typeKey("n", modifierFlags: [.command, .shift])
                try create("Shortcut")
                fileMenu.click()
                fileMenu.menuItems["New Folder"].click()
                try create("Menu")
                app.buttons["New Folder"].click()
                try create("Toolbar")

                let pane = icons ? grid : app.outlines["folder-contents"]
                pane.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.85)).rightClick()
                for title in ["Open in Terminal", "Open in Code Editor"] {
                    XCTAssertTrue(app.menuItems.matching(identifier: title).allElementsBoundByIndex
                        .contains(where: { $0.isHittable && $0.isEnabled }), title)
                }
                let item = try XCTUnwrap(app.menuItems.matching(identifier: "New Folder")
                    .allElementsBoundByIndex.first(where: { $0.isHittable }))
                item.click()
                try create("Context")
            }
        }
    }

    func testNewFolderEscapeKeepsUniqueNamesAndClickAwayCommitsInBothLayouts() throws {
        try withExplorer { app, root in
            let editor = app.textFields["rename-editor"]
            let grid = app.descendants(matching: .any)["folder-icon-grid"].firstMatch
            for icons in [false, true] {
                let directory = root.appending(path: icons ? "Grid" : "Details")
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
                if icons { chooseLayout("Medium Icons", in: app) }
                submit(directory, in: app)
                assertCommittedPath(directory, in: app)
                for name in ["New folder", "New folder (2)"] {
                    app.typeKey("n", modifierFlags: [.command, .shift])
                    XCTAssertTrue(editor.waitForExistence(timeout: 5))
                    XCTAssertEqual(editor.value as? String, name)
                    XCTAssertTrue(try directory.appending(path: name).resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
                    app.typeText("Discard")
                    app.typeKey(.escape, modifierFlags: [])
                    XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
                    if icons {
                        assertGridSelected(name, in: grid)
                    } else {
                        assertDetailsRowSelected(name, in: app)
                    }
                }
                app.typeKey(icons ? .leftArrow : .upArrow, modifierFlags: [])
                if icons {
                    assertGridSelected("New folder", in: grid)
                } else {
                    assertDetailsRowSelected("New folder", in: app)
                }
                app.typeKey("n", modifierFlags: [.command, .shift])
                XCTAssertTrue(editor.waitForExistence(timeout: 5))
                XCTAssertEqual(editor.value as? String, "New folder (3)")
                app.typeText("Committed")
                let pane = icons ? grid : app.outlines["folder-contents"]
                pane.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.85)).click()
                XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
                let committed = icons ? grid.descendants(matching: .any)["Committed"].firstMatch : row("Committed", in: app)
                XCTAssertTrue(committed.waitForExistence(timeout: 5))
                XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)),
                               ["New folder", "New folder (2)", "Committed"])
            }
        }
    }

    func testNewFolderScrollsToInlineEditorAndReturnKeepsDefaultInBothLayouts() throws {
        try withExplorer { app, root in
            let editor = app.textFields["rename-editor"]
            for icons in [false, true] {
                let directory = root.appending(path: icons ? "Grid" : "Details")
                for index in 1...200 {
                    try FileManager.default.createDirectory(at: directory.appending(path: "Archive \(index)"), withIntermediateDirectories: true)
                }
                if icons { chooseLayout("Large Icons", in: app) }
                submit(directory, in: app)
                assertCommittedPath(directory, in: app)
                app.typeKey("n", modifierFlags: [.command, .shift])
                XCTAssertTrue(editor.waitForExistence(timeout: 5))
                XCTAssertTrue(editor.isHittable)
                app.typeKey(.return, modifierFlags: [])
                XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
                if icons {
                    assertGridSelected("New folder", in: app.descendants(matching: .any)["folder-icon-grid"].firstMatch)
                } else {
                    assertDetailsRowSelected("New folder", in: app)
                }
                XCTAssertTrue(try directory.appending(path: "New folder").resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
            }
        }
    }

    func testNewFolderConflictPreservesBothItemsAndRestoresEditing() throws {
        try withExplorer { app, root in
            let directory = root.appending(path: "B")
            let existing = directory.appending(path: "File with spaces.txt")
            let contents = Data("keep this file".utf8)
            try contents.write(to: existing)
            submit(directory, in: app)
            assertCommittedPath(directory, in: app)
            app.typeKey("n", modifierFlags: [.command, .shift])
            submitNewFolder(existing.lastPathComponent, in: app)
            let error = app.staticTexts["Couldn’t rename “New folder”."]
            XCTAssertTrue(error.waitForExistence(timeout: 5))
            assertAlertMessage("That name already exists in this folder.", in: app)
            XCTAssertEqual(try Data(contentsOf: existing), contents)
            XCTAssertTrue(try directory.appending(path: "New folder").resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
            app.buttons["OK"].click()
            XCTAssertTrue(error.waitForNonExistence(timeout: 5))
            app.typeKey("a", modifierFlags: .command)
            app.typeText("Corrected")
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(row("Corrected", in: app).waitForExistence(timeout: 5))
        }
    }

    func testTabsKeepHistorySortAndSelectionAndCloseOneAtATime() throws {
        try withExplorer { app, root in
            let a = root.appending(path: "A")
            let b = root.appending(path: "B")
            let c = root.appending(path: "C")
            let tabs = app.buttons.matching(identifier: "browser-tab")
            let fileMenu = app.menuBars.menuBarItems["File"]
            let window = app.windows.firstMatch

            assertCommittedPath(root, in: app)
            app.buttons["A"].click()
            assertCommittedPath(a, in: app)
            submit(b, in: app)
            assertCommittedPath(b, in: app)
            nameCell("File with spaces.txt", in: app).click()
            XCTAssertEqual(selectedNames(in: app), ["File with spaces.txt"])

            app.typeKey("l", modifierFlags: .command)
            app.typeText(root.appending(path: "Unsubmitted").path)
            app.typeKey("t", modifierFlags: .command)
            assertCommittedPath(b, in: app)
            XCTAssertEqual(tabs.count, 2)
            XCTAssertEqual(tabs.allElementsBoundByIndex.map(\.label), ["B", "B"])
            XCTAssertFalse(app.buttons["Back"].isEnabled)
            submit(c, in: app)
            assertCommittedPath(c, in: app)
            nameHeader(in: app).click()
            XCTAssertEqual(names(in: app), Array(files.reversed()))
            nameCell("4.txt", in: app).click()

            tabs.matching(NSPredicate(format: "label == %@", "B")).firstMatch.click()
            assertCommittedPath(b, in: app)
            XCTAssertEqual(selectedNames(in: app), ["File with spaces.txt"])
            app.typeKey(.leftArrow, modifierFlags: .option)
            assertCommittedPath(a, in: app)
            XCTAssertEqual(names(in: app), ["Nested"])

            tabs.matching(NSPredicate(format: "label == %@", "C")).firstMatch.click()
            assertCommittedPath(c, in: app)
            XCTAssertEqual(names(in: app), Array(files.reversed()))
            XCTAssertEqual(selectedNames(in: app), ["4.txt"])

            fileMenu.click()
            fileMenu.menuItems["New Tab"].click()
            XCTAssertEqual(tabs.count, 3)
            assertCommittedPath(c, in: app)
            XCTAssertEqual(names(in: app), files)
            fileMenu.click()
            fileMenu.menuItems["Close Tab"].click()
            XCTAssertEqual(tabs.count, 2)
            XCTAssertEqual(names(in: app), Array(files.reversed()))

            app.typeKey("l", modifierFlags: .command)
            app.typeKey("w", modifierFlags: .command)
            assertCommittedPath(a, in: app)
            XCTAssertEqual(tabs.count, 1)
            XCTAssertTrue(window.exists)
            app.typeKey("w", modifierFlags: .command)
            if !app.wait(for: .notRunning, timeout: 2) {
                XCTAssertTrue(window.waitForNonExistence(timeout: 5))
            }
        }
    }

    func testIconViewMaximizesOnTheDesktopAndDragRestoresTheWindowUnderThePointer() throws {
        try withExplorer { app, root in
            let directory = root.appending(path: "C")
            try writePreviewFixtures(image: directory.appending(path: "Cover.png"), pdf: directory.appending(path: "Brief.pdf"))
            submit(directory, in: app)
            assertCommittedPath(directory, in: app)
            let layout = app.descendants(matching: .any)["browse-layout"].firstMatch
            layout.click()
            layout.menuItems["Medium Icons"].click()
            let grid = app.descendants(matching: .any)["folder-icon-grid"].firstMatch
            let cover = grid.descendants(matching: .any)["Cover.png"].firstMatch
            XCTAssertTrue(cover.waitForExistence(timeout: 5))
            cover.click()

            let window = app.windows.firstMatch
            if window.frame.width > 900 { resize(window, to: 820) }
            let original = window.frame
            let titlebar = window.coordinate(withNormalizedOffset: CGVector(dx: 0.67, dy: 0))
                .withOffset(CGVector(dx: 0, dy: 22))
            let desktopTop = try XCTUnwrap(NSScreen.screens.first).frame.maxY
            let center = CGPoint(x: original.midX, y: desktopTop - original.midY)
            let visible = try XCTUnwrap(NSScreen.screens.first { $0.frame.contains(center) }).visibleFrame
            let filled = CGRect(x: visible.minX, y: desktopTop - visible.maxY, width: visible.width, height: visible.height)
            func doubleClickAndWait(for frame: CGRect) {
                titlebar.doubleClick()
                let predicate = NSPredicate { _, _ in window.frame == frame }
                let reachedFrame = XCTNSPredicateExpectation(predicate: predicate, object: nil)
                XCTAssertEqual(XCTWaiter.wait(for: [reachedFrame], timeout: 3), .completed, "Expected \(frame), got \(window.frame)")
            }

            XCTAssertGreaterThan(filled.width, original.width)
            doubleClickAndWait(for: filled)
            XCTAssertTrue(window.buttons["sidebar-toggle"].isHittable)
            doubleClickAndWait(for: original)
            doubleClickAndWait(for: filled)
            let delta = CGVector(dx: 76, dy: 128)
            titlebar.click(forDuration: 0.15, thenDragTo: titlebar.withOffset(delta))
            let restored = window.frame
            XCTAssertEqual(restored.width, original.width, accuracy: 2)
            XCTAssertEqual(restored.height, original.height, accuracy: 2)
            XCTAssertEqual(restored.minX + 0.67 * restored.width, filled.minX + 0.67 * filled.width + delta.dx, accuracy: 6)
            XCTAssertEqual(restored.minY, filled.minY + delta.dy, accuracy: 6)
            XCTAssertTrue(cover.isSelected || cover.value as? String == "Selected")
        }
    }

    func testDraggingActiveAndInactiveTabsPreservesFolderAndSelection() throws {
        try withExplorer { app, root in
            let window = app.windows.firstMatch
            assertCommittedPath(root, in: app)
            if window.frame.width < 960 { resize(window, to: 960) }
            for name in ["A", "B", "C"] {
                if name != "A" { app.typeKey("t", modifierFlags: .command) }
                let folder = root.appending(path: name)
                submit(folder, in: app)
                assertCommittedPath(folder, in: app)
            }
            nameCell("3.txt", in: app).click()
            let tabs = app.buttons.matching(identifier: "browser-tab")
            @MainActor func drag(_ source: Int, to destination: Int, expecting order: [String]) {
                let target = tabs.element(boundBy: destination).coordinate(
                    withNormalizedOffset: CGVector(dx: source < destination ? 0.7 : 0.3, dy: 0.5)
                )
                tabs.element(boundBy: source).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                    .click(forDuration: 0.15, thenDragTo: target)
                XCTAssertEqual(tabs.allElementsBoundByIndex.map(\.label), order)
                assertCommittedPath(root.appending(path: "C"), in: app)
                XCTAssertEqual(selectedNames(in: app), ["3.txt"])
            }
            let closeButtons = app.buttons.matching(identifier: "browser-tab-close")
            drag(0, to: 2, expecting: ["B", "C", "A"])
            XCTAssertEqual(Set(closeButtons.allElementsBoundByIndex.map(\.label)), ["Close A Tab", "Close C Tab"])
            drag(1, to: 0, expecting: ["C", "B", "A"])
            XCTAssertEqual(closeButtons.allElementsBoundByIndex.map(\.label), ["Close C Tab"])
            drag(0, to: 1, expecting: ["B", "C", "A"])
            tabs.element(boundBy: 2).hover()
            app.buttons.matching(identifier: "browser-tab-close")
                .matching(NSPredicate(format: "label == %@", "Close A Tab")).firstMatch.click()
            XCTAssertEqual(tabs.allElementsBoundByIndex.map(\.label), ["B", "C"])
            XCTAssertEqual(selectedNames(in: app), ["3.txt"])
            tabs.firstMatch.click()
            assertCommittedPath(root.appending(path: "B"), in: app)
            app.typeKey("w", modifierFlags: .command)
            assertCommittedPath(root.appending(path: "C"), in: app)
            XCTAssertEqual(selectedNames(in: app), ["3.txt"])
        }
    }

    func testDraggingTabAcrossOverflowUpdatesShowAllTabs() throws {
        try withExplorer { app, root in
            assertCommittedPath(root, in: app)
            resize(app.windows.firstMatch, to: 680)
            submit(root.appending(path: "A"), in: app)
            for _ in 0..<6 { app.typeKey("t", modifierFlags: .command) }
            let c = root.appending(path: "C")
            submit(c, in: app)
            assertCommittedPath(c, in: app)
            let strip = app.descendants(matching: .any)["browser-tabs"].firstMatch
            let tabs = strip.buttons.matching(identifier: "browser-tab")
            let edge = strip.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
                .withOffset(CGVector(dx: 6, dy: 0))
            tabs.element(boundBy: 6).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click(
                forDuration: 0.15, thenDragTo: edge, withVelocity: .slow, thenHoldForDuration: 2
            )
            assertCommittedPath(c, in: app)
            XCTAssertEqual(tabs.firstMatch.label, "C")
            XCTAssertTrue(tabs.firstMatch.isHittable)
            XCTAssertTrue(strip.buttons["New Tab"].isHittable)
            let overflow = strip.descendants(matching: .any)["tab-overflow"].firstMatch
            overflow.click()
            let cItem = app.menuItems["C"].firstMatch
            XCTAssertTrue(cItem.waitForExistence(timeout: 3))
            XCTAssertLessThan(cItem.frame.midY, app.menuItems["A (Tab 2)"].firstMatch.frame.midY)
            app.typeKey(.escape, modifierFlags: [])

            let rightEdge = overflow.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            tabs.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click(
                forDuration: 0.15, thenDragTo: rightEdge, withVelocity: .slow, thenHoldForDuration: 2
            )
            assertCommittedPath(c, in: app)
            XCTAssertEqual(tabs.element(boundBy: 6).label, "C")
            XCTAssertTrue(tabs.element(boundBy: 6).isHittable)
            XCTAssertTrue(strip.buttons["New Tab"].isHittable)
        }
    }

    func testTitlebarTabsKeepTheActiveTabAndActionsVisibleThroughResizeAndSidebarChanges() throws {
        try withExplorer { app, root in
            let window = app.windows.firstMatch
            let strip = window.descendants(matching: .any)["browser-tabs"].firstMatch
            let newTab = strip.buttons["New Tab"]
            let closeTab = strip.buttons.matching(identifier: "browser-tab-close")
                .matching(NSPredicate(format: "label == %@", "Close C Tab")).firstMatch
            let activeTab = strip.buttons.matching(identifier: "browser-tab")
                .matching(NSPredicate(format: "label == %@", "C")).firstMatch
            let sidebar = window.descendants(matching: .any)["explorer-sidebar"].firstMatch
            let sidebarToggle = window.buttons["sidebar-toggle"]
            let a = root.appending(path: "A")
            let c = root.appending(path: "C")

            assertCommittedPath(root, in: app)
            if !sidebar.exists { sidebarToggle.click() }
            XCTAssertTrue(sidebar.waitForExistence(timeout: 5))
            if window.frame.width < 960 { resize(window, to: 960) }
            let firstTab = strip.buttons.matching(identifier: "browser-tab").firstMatch
            XCTAssertGreaterThanOrEqual(newTab.frame.minX, firstTab.frame.maxX)
            XCTAssertLessThan(newTab.frame.minX - firstTab.frame.maxX, 16)
            newTab.click()
            submit(a, in: app)
            for _ in 0..<8 { app.typeKey("t", modifierFlags: .command) }
            submit(c, in: app)
            assertCommittedPath(c, in: app)
            XCTAssertTrue(activeTab.isHittable)
            let wideNewTabX = newTab.frame.midX - window.frame.minX
            let wideWidth = window.frame.width
            let wideTabWidth = activeTab.frame.width
            XCTAssertEqual(strip.frame.midY, window.buttons["_XCUI:CloseWindow"].frame.midY, accuracy: 8)
            XCTAssertLessThan(strip.frame.midY, sidebar.frame.minY)

            resize(window, to: 650)
            XCTAssertLessThanOrEqual(window.frame.width, 730)
            let narrowNewTabX = newTab.frame.midX - window.frame.minX
            XCTAssertEqual(wideNewTabX - narrowNewTabX, wideWidth - window.frame.width, accuracy: 4)
            XCTAssertTrue(activeTab.isHittable)
            XCTAssertLessThan(activeTab.frame.width, wideTabWidth)
            for tab in strip.buttons.matching(identifier: "browser-tab").allElementsBoundByIndex where tab.isHittable {
                XCTAssertEqual(tab.frame.width, activeTab.frame.width, accuracy: 1)
            }
            XCTAssertTrue(newTab.isHittable)
            XCTAssertTrue(strip.descendants(matching: .any)["tab-overflow"].firstMatch.isHittable)

            let toggleFrame = sidebarToggle.frame
            sidebarToggle.click()
            XCTAssertTrue(sidebar.waitForNonExistence(timeout: 5))
            XCTAssertEqual(sidebarToggle.frame, toggleFrame)
            XCTAssertTrue(activeTab.isHittable)
            XCTAssertTrue(newTab.isHittable)
            XCTAssertTrue(closeTab.isHittable)
            let activeFrame = activeTab.frame
            activeTab.hover()
            XCTAssertTrue(closeTab.waitForExistence(timeout: 5))
            XCTAssertEqual(activeTab.frame, activeFrame)
            XCTAssertGreaterThan(closeTab.frame.midX, activeFrame.midX)
            closeTab.click()
            assertCommittedPath(a, in: app)

            app.typeKey("b", modifierFlags: .command)
            XCTAssertTrue(sidebar.waitForExistence(timeout: 5))
            XCTAssertEqual(sidebarToggle.frame, toggleFrame)
            newTab.click()
            submit(c, in: app)
            assertCommittedPath(c, in: app)
            XCTAssertTrue(activeTab.isHittable)
        }
    }

    func testSearchStaysWithinTheFolderAndEachTabRestoresItsOwnQuery() throws {
        try withExplorer { app, root in
            let a = root.appending(path: "A")
            let nested = a.appending(path: "Nested")
            let b = root.appending(path: "B")
            for path in ["A/Report.txt", "A/Nested/report-draft.txt", "A/Nested/needle-1.txt", "A/Nested/needle-2.txt", "B/report.txt"] {
                try Data().write(to: root.appending(path: path))
            }
            let bulk = a.appending(path: "Bulk")
            try FileManager.default.createDirectory(at: bulk, withIntermediateDirectories: false)
            for index in 0..<10_000 {
                try Data().write(to: bulk.appending(path: "bulk-\(index).txt"))
            }

            let search = app.textFields["explorer-search"]
            let tabButtons = app.buttons.matching(identifier: "browser-tab")
            assertCommittedPath(root, in: app)
            app.buttons["A"].click()
            assertCommittedPath(a, in: app)
            nameCell("Report.txt", in: app).click()
            app.typeKey("l", modifierFlags: .command)
            app.typeKey("f", modifierFlags: .command)
            app.typeText("report")
            nameHeader(in: app).click()
            XCTAssertTrue(row("report-draft.txt", in: app).waitForExistence(timeout: 5))
            XCTAssertEqual(Set(names(in: app)), ["Report.txt", "report-draft.txt"])
            assertText(a.path, in: row("Report.txt", in: app).staticTexts["search-containing-folder"])
            assertText(nested.path, in: row("report-draft.txt", in: app).staticTexts["search-containing-folder"])

            search.click()
            app.typeKey("a", modifierFlags: .command)
            app.typeText("bulk")
            app.typeKey("a", modifierFlags: .command)
            app.typeText("needle")
            XCTAssertTrue(row("needle-1.txt", in: app).waitForExistence(timeout: 10))
            let status = app.staticTexts["search-status"].firstMatch
            let finished = NSPredicate(format: "label == %@ OR value == %@", "2 results", "2 results")
            let complete = XCTNSPredicateExpectation(predicate: finished, object: status)
            XCTAssertEqual(XCTWaiter.wait(for: [complete], timeout: 10), .completed)
            XCTAssertEqual(names(in: app), ["needle-2.txt", "needle-1.txt"])

            app.typeKey("t", modifierFlags: .command)
            assertCommittedPath(a, in: app)
            XCTAssertFalse(search.exists)
            submit(b, in: app)
            assertCommittedPath(b, in: app)
            app.typeKey("f", modifierFlags: .command)
            app.typeText("report")
            XCTAssertTrue(row("report.txt", in: app).waitForExistence(timeout: 5))
            XCTAssertEqual(names(in: app), ["report.txt"])

            tabButtons.matching(NSPredicate(format: "label == %@", "A")).firstMatch.click()
            assertText("needle", in: search)
            XCTAssertEqual(names(in: app), ["needle-2.txt", "needle-1.txt"])
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(search.waitForNonExistence(timeout: 5))
            XCTAssertEqual(names(in: app), ["Nested", "Bulk", "Report.txt"])
            XCTAssertEqual(selectedNames(in: app), ["Report.txt"])
            app.typeKey(.leftArrow, modifierFlags: .option)
            assertCommittedPath(root, in: app)
            app.typeKey(.rightArrow, modifierFlags: .option)
            assertCommittedPath(a, in: app)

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
            let error = app.staticTexts["Couldn’t rename “3.txt”."]
            XCTAssertTrue(editor.waitForExistence(timeout: 5))

            app.typeText("5")
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(error.waitForExistence(timeout: 5))
            assertAlertMessage("That name already exists in this folder.", in: app)
            XCTAssertEqual(try Data(contentsOf: source), original)
            XCTAssertEqual(try Data(contentsOf: sibling), siblingBytes)
            app.buttons["OK"].click()
            XCTAssertTrue(error.waitForNonExistence(timeout: 5))

            app.typeKey("a", modifierFlags: .command)
            app.typeText("bad/name")
            app.typeKey(.return, modifierFlags: [])
            XCTAssertTrue(error.waitForExistence(timeout: 5))
            assertAlertMessage("Names can’t contain a slash", in: app)
            XCTAssertEqual(try Data(contentsOf: source), original)
            app.buttons["OK"].click()
            XCTAssertTrue(error.waitForNonExistence(timeout: 5))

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

    func testMixedPasteRefreshesTheListAndShowsTheCollisionInAWindowSheet() throws {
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
            assertCommittedPath(a, in: app)
            nameCell(file, in: app).click()
            XCUIElement.perform(withKeyModifiers: .command) {
                nameCell(collision, in: app).click()
            }
            XCTAssertEqual(selectedNames(in: app), [file, collision])

            copyFiles([file, collision].map { a.appending(path: $0) }, in: app)
            let error = operationError(in: app)
            XCTAssertFalse(error.exists)

            submit(b, in: app)
            assertCommittedPath(b, in: app)
            let selected = "File with spaces.txt"
            nameCell(selected, in: app).click()
            let topOfContents = app.outlines["folder-contents"].frame.minY
            app.typeKey("v", modifierFlags: .command)

            XCTAssertTrue(error.waitForExistence(timeout: 5))
            XCTAssertTrue(row(file, in: app).waitForExistence(timeout: 5))
            assertAlertMessage("Skipped \(collision). That name already exists in B.", in: app)
            XCTAssertEqual(try Data(contentsOf: b.appending(path: file)), fileBytes)
            XCTAssertEqual(try Data(contentsOf: a.appending(path: file)), fileBytes)
            XCTAssertEqual(try Data(contentsOf: a.appending(path: collision)), sourceCollisionBytes)
            XCTAssertEqual(try Data(contentsOf: existingFile), destinationCollisionBytes)

            XCTAssertEqual(selectedNames(in: app), [selected])
            XCTAssertEqual(app.outlines["folder-contents"].frame.minY, topOfContents, accuracy: 1)
            app.buttons["OK"].click()
            XCTAssertTrue(error.waitForNonExistence(timeout: 5))
            app.typeKey(.downArrow, modifierFlags: [])
            XCTAssertEqual(selectedNames(in: app), ["Link"])
            app.typeKey(.leftArrow, modifierFlags: .option)
            assertCommittedPath(a, in: app)
            app.typeKey(.rightArrow, modifierFlags: .option)
            assertCommittedPath(b, in: app)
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
            assertCommittedPath(source, in: app)
            nameCell(names[0], in: app).click()
            XCUIElement.perform(withKeyModifiers: .command) {
                nameCell(names[1], in: app).click()
                nameCell(names[2], in: app).click()
            }
            copyFiles(names.map { source.appending(path: $0) }, in: app)
            submit(destination, in: app)
            assertCommittedPath(destination, in: app)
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
            XCTAssertFalse(operationError(in: app).exists)
            XCTAssertEqual(try Data(contentsOf: kept), original)
            XCTAssertEqual(try Data(contentsOf: replaced), original)
            app.buttons["Replace"].click()

            let published = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                (try? Data(contentsOf: replaced)) == copied
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [published], timeout: 5), .completed)
            XCTAssertTrue(second.waitForNonExistence(timeout: 5))
            XCTAssertFalse(operationError(in: app).exists)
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
            assertCommittedPath(folder, in: app)
            nameCell(file, in: app).click()
            let contentsTable = app.outlines["folder-contents"]
            let topOfContents = contentsTable.frame.minY
            let error = operationError(in: app)
            copyFiles([folder.appending(path: file)], in: app)
            XCTAssertFalse(error.exists)
            XCTAssertEqual(contentsTable.frame.minY, topOfContents, accuracy: 1)

            for name in duplicates {
                app.typeKey("v", modifierFlags: .command)
                XCTAssertTrue(row(name, in: app).waitForExistence(timeout: 5))
                XCTAssertEqual(try Data(contentsOf: folder.appending(path: name)), contents)
                XCTAssertEqual(selectedNames(in: app), [file])
                XCTAssertFalse(error.exists)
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
            assertCommittedPath(a, in: app)
            nameCell(file, in: app).click()
            XCUIElement.perform(withKeyModifiers: .command) {
                nameCell(collision, in: app).click()
            }
            XCTAssertEqual(selectedNames(in: app), [file, collision])
            app.typeKey("x", modifierFlags: .command)
            assertPendingMove(true, for: file, in: app)
            assertPendingMove(true, for: collision, in: app)

            submit(b, in: app)
            assertCommittedPath(b, in: app)
            app.typeKey("v", modifierFlags: .command)
            XCTAssertTrue(row(file, in: app).waitForExistence(timeout: 5))
            let error = operationError(in: app)
            XCTAssertTrue(error.waitForExistence(timeout: 5))
            assertAlertMessage("Skipped \(collision). That name already exists in B.", in: app)
            XCTAssertFalse(manager.fileExists(atPath: original.path))
            XCTAssertEqual(try Data(contentsOf: moved), fileBytes)
            XCTAssertEqual(try Data(contentsOf: blocked), blockedBytes)
            XCTAssertEqual(try Data(contentsOf: existing), existingBytes)
            app.buttons["OK"].click()
            XCTAssertTrue(error.waitForNonExistence(timeout: 5))

            app.buttons["A"].click()
            assertCommittedPath(a, in: app)
            XCTAssertFalse(row(file, in: app).exists)
            assertPendingMove(true, for: collision, in: app)
            try manager.removeItem(at: existing)

            submit(b, in: app)
            assertCommittedPath(b, in: app)
            app.typeKey("v", modifierFlags: .command)
            XCTAssertTrue(row(collision, in: app).waitForExistence(timeout: 5))
            XCTAssertFalse(operationError(in: app).exists)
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
            assertCommittedPath(destination, in: app)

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
            XCTAssertFalse(operationError(in: app).exists)
        }
    }

    func testPathEditorCopiesAndPastesTextWhileAFileIsSelected() throws {
        try withExplorer { app, root in
            let a = root.appending(path: "A")
            let b = root.appending(path: "B")
            submit(a, in: app)
            assertCommittedPath(a, in: app)
            XCTAssertEqual(selectedNames(in: app), ["Nested"])

            app.typeKey("l", modifierFlags: .command)
            app.typeKey("c", modifierFlags: .command)
            app.typeText(b.path)
            assertPathDraft(b.path, in: app)
            app.typeKey("a", modifierFlags: .command)
            app.typeKey("v", modifierFlags: .command)
            assertPathDraft(a.path, in: app)
            XCTAssertFalse(operationError(in: app).exists)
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
            assertCommittedPath(a, in: app)
            nameCell(source.lastPathComponent, in: app).click()
            app.typeKey("x", modifierFlags: .command)
            assertPendingMove(true, for: source.lastPathComponent, in: app)

            app.typeKey("l", modifierFlags: .command)
            app.typeKey("x", modifierFlags: .command)
            XCTAssertEqual(NSPasteboard.general.string(forType: .string), a.path)
            assertPendingMove(false, for: source.lastPathComponent, in: app)
            app.typeKey("v", modifierFlags: .command)
            assertPathDraft(a.path, in: app)
            XCTAssertEqual(try Data(contentsOf: source), bytes)
            XCTAssertFalse(operationError(in: app).exists)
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
            assertCommittedPath(directory, in: app)
            XCTAssertFalse(operationError(in: app).exists)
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
            XCTAssertFalse(operationError(in: app).exists)
        }
    }

    func testDeleteKeysBelongToTheActivePathAndRenameEditors() throws {
        try withExplorer { app, root in
            let directory = root.appending(path: "C")
            let source = directory.appending(path: "1.txt")
            let contents = try Data(contentsOf: source)
            submit(directory, in: app)
            XCTAssertTrue(row("1.txt", in: app).waitForExistence(timeout: 5))

            app.typeKey("l", modifierFlags: .command)
            app.typeText("draft")
            app.typeKey(.delete, modifierFlags: [])
            assertPathDraft("draf", in: app)
            app.typeKey(.delete, modifierFlags: .command)
            XCTAssertEqual(try Data(contentsOf: source), contents)
            XCTAssertEqual(selectedNames(in: app), ["1.txt"])
            app.typeKey(.escape, modifierFlags: [])
            assertCommittedPath(directory, in: app)

            app.typeKey(.F2, modifierFlags: [])
            let editor = app.textFields["rename-editor"]
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            app.typeKey(.delete, modifierFlags: .command)
            XCTAssertTrue(editor.exists)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(row("1.txt", in: app).waitForExistence(timeout: 5))
            XCTAssertEqual(try Data(contentsOf: source), contents)
            app.typeKey(.delete, modifierFlags: [])
            assertCommittedPath(root, in: app)
            XCTAssertFalse(operationError(in: app).exists)
        }
    }

    private let files = (1...5).map { "\($0).txt" }

    private func writePreviewFixtures(image: URL, pdf: URL) throws {
        try writePNG(width: 96, height: 64, to: image)

        var page = CGRect(x: 0, y: 0, width: 120, height: 160)
        let document = try XCTUnwrap(CGContext(pdf as CFURL, mediaBox: &page, nil))
        document.beginPDFPage(nil)
        document.setFillColor(red: 0.7, green: 0.1, blue: 0.2, alpha: 1)
        document.fill(page.insetBy(dx: 12, dy: 12))
        document.endPDFPage()
        document.closePDF()
    }

    private func withQuickLookFiles(_ test: (XCUIApplication, [String]) throws -> Void) throws {
        try withExplorer { app, root in
            let folder = root.appending(path: "Preview Fixtures", directoryHint: .isDirectory)
            let names = ["A Preview.png"] + (1...12).map { "B Preview \($0).pdf" }
            try FileManager.default.createDirectory(at: folder.appending(path: "Nested"), withIntermediateDirectories: true)
            let pdf = folder.appending(path: names[1])
            try writePreviewFixtures(image: folder.appending(path: names[0]), pdf: pdf)
            for name in names.dropFirst(2) {
                try FileManager.default.copyItem(at: pdf, to: folder.appending(path: name))
            }
            submit(folder, in: app)
            assertCommittedPath(folder, in: app)
            XCTAssertTrue(row(names[0], in: app).waitForExistence(timeout: 5))
            try test(app, names)
        }
    }

    private func openQuickLook(for filename: String, panel: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(panel.waitForExistence(timeout: 5), file: file, line: line)
        assertQuickLookTitle(filename, panel: panel, file: file, line: line)
    }

    private func assertQuickLookTitle(_ filename: String, panel: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let title = NSPredicate { _, _ in panel.label.contains(filename) || panel.staticTexts[filename].exists }
        let expectation = XCTNSPredicateExpectation(predicate: title, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed, panel.debugDescription, file: file, line: line)
    }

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
        app.launchEnvironment["FILE_EXPLORER_VOLUMES_ROOT"] = ""
        app.launchEnvironment["FILE_EXPLORER_INITIAL_DIRECTORY"] = root.path
        app.launchEnvironment["FILE_EXPLORER_SIDEBAR_DIRECTORY"] = root.appending(path: "A").path
        app.launchEnvironment["FILE_EXPLORER_PREFERENCES_SUITE"] = preferencesSuite
        app.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        if accessSetupAcknowledged { app.launchArguments += ["-hasAcknowledgedAccessSetup", "YES"] }
        continueAfterFailure = false
        app.launch()
        try test(app, root)
    }

    private func submitFilesFolder(under root: URL, in app: XCUIApplication) -> URL {
        let directory = root.appending(path: "C")
        submit(directory, in: app)
        return directory
    }

    private func submit(_ directory: URL, in app: XCUIApplication) {
        app.typeKey("l", modifierFlags: .command)
        app.typeText(directory.path)
        app.typeKey(.return, modifierFlags: [])
    }

    private func selectSettingsSection(_ title: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let tab = app.buttons["settings-section-\(title)"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 5), app.debugDescription, file: file, line: line)
        tab.hover()
        tab.click()
    }

    private func createMockApplication(named name: String, in root: URL) throws -> URL {
        let bundle = root.appending(path: "\(name).app", directoryHint: .isDirectory)
        let contents = bundle.appending(path: "Contents", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": "local.fileexplorer.\(name.lowercased())",
            "CFBundleName": name,
            "CFBundlePackageType": "APPL"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: contents.appending(path: "Info.plist"))
        return bundle
    }

    private func chooseApplication(_ bundle: URL, from button: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        button.click()
        let sheet = app.sheets.firstMatch
        let choose = sheet.buttons["Choose"]
        XCTAssertTrue(choose.waitForExistence(timeout: 5), file: file, line: line)
        app.typeKey("g", modifierFlags: [.command, .shift])
        let goField = sheet.textFields.firstMatch
        XCTAssertTrue(goField.waitForExistence(timeout: 5), file: file, line: line)
        app.typeText(bundle.path)
        app.typeKey(.return, modifierFlags: [])
        let enabled = NSPredicate(format: "isEnabled == true")
        let expectation = XCTNSPredicateExpectation(predicate: enabled, object: choose)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed, file: file, line: line)
        choose.click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), file: file, line: line)
    }

    private func submitNewFolder(_ name: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let editor = app.textFields["rename-editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertEqual(editor.value as? String, "New folder", file: file, line: line)
        app.typeText(name)
        app.typeKey(.return, modifierFlags: [])
    }

    private func committedAddress(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["explorer-address"].firstMatch
    }

    private func assertCommittedPath(_ directory: URL, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let address = committedAddress(in: app)
        let predicate = NSPredicate { _, _ in address.exists && address.label == "Address \(directory.path)" }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed, address.debugDescription, file: file, line: line)
        XCTAssertFalse(app.textFields["explorer-path"].exists, file: file, line: line)
    }

    private func assertPathDraft(_ expected: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        assertPathValue(expected, in: app.textFields["explorer-path"], file: file, line: line)
        XCTAssertFalse(committedAddress(in: app).exists, file: file, line: line)
    }

    private func assertPathValue(_ expected: String, in element: XCUIElement, file: StaticString, line: UInt) {
        let predicate = NSPredicate { _, _ in element.exists && element.value as? String == expected }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed, file: file, line: line)
        XCTAssertTrue(element.exists, file: file, line: line)
        XCTAssertEqual(element.value as? String, expected, file: file, line: line)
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
        assertClipboardURLs(urls, file: file, line: line)
    }

    private func assertClipboardURLs(_ urls: [URL], file: StaticString = #filePath, line: UInt = #line) {
        let items = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        let paths = items?.compactMap { ($0 as? NSURL)?.resolvingSymlinksInPath?.path }
        XCTAssertEqual(paths, urls.map { $0.resolvingSymlinksInPath().path }, file: file, line: line)
    }

    private func operationError(in app: XCUIApplication) -> XCUIElement {
        let titles = ["File Operation Failed", "File Operation Errors"]
        return app.staticTexts.matching(NSPredicate(format: "label IN %@ OR value IN %@", titles, titles)).firstMatch
    }

    private func assertAlertMessage(_ message: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let content = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", message, message)).firstMatch
        XCTAssertTrue(content.exists, app.debugDescription, file: file, line: line)
    }

    private func nameHeader(in app: XCUIApplication) -> XCUICoordinate {
        app.buttons["Name"].coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
    }

    private func names(in app: XCUIApplication) -> [String] {
        detailRows(in: app).allElementsBoundByIndex.map(name)
    }

    private func selectedNames(in app: XCUIApplication) -> Set<String> {
        Set(detailRows(in: app).allElementsBoundByIndex.filter(\.isSelected).map(name))
    }

    private func assertDetailsRowSelected(_ name: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let target = row(name, in: app)
        let predicate = NSPredicate { _, _ in target.exists && target.isSelected }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 3), .completed, target.debugDescription, file: file, line: line)
    }

    private func assertGridSelected(_ name: String, in grid: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let tile = grid.descendants(matching: .any)[name].firstMatch
        let predicate = NSPredicate { _, _ in tile.exists && (tile.isSelected || tile.value as? String == "Selected") }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 3), .completed, tile.debugDescription, file: file, line: line)
    }

    private func name(of row: XCUIElement) -> String {
        row.cells.firstMatch.descendants(matching: .any).allElementsBoundByIndex
            .first(where: { !$0.identifier.isEmpty })?.identifier ?? ""
    }
}
