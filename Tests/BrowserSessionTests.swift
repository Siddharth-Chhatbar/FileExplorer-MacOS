import AppKit
import os
import SwiftUI
import Testing
@testable import FileExplorer

@MainActor
struct BrowserSessionTests {
    @Test func replacingAFileAtTheSamePathInvalidatesItsIconAndPreview() async throws {
        try await withFixture { root in
            let (_, folder, _) = fixtureDirectories(in: root)
            let url = folder.appending(path: "image.png")
            try Data([1]).write(to: url)
            let original = try await DirectoryReader.read(folder)
            let before = FileEntryIcon.Keys(entry: try #require(original.first), size: 64, previewScale: 2)
            try Data([2]).write(to: url, options: .atomic)
            let modified = Date(timeIntervalSinceReferenceDate: 60)
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
            let replacement = try await DirectoryReader.read(folder)
            let after = FileEntryIcon.Keys(entry: try #require(replacement.first), size: 64, previewScale: 2)
            #expect(before.file != after.file)
            #expect(before.preview != after.preview)

            let timestamp = try #require(replacement.first?.modified)
            try Data([2, 3]).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.modificationDate: timestamp], ofItemAtPath: url.path)
            let resized = try await DirectoryReader.read(folder)
            let larger = FileEntryIcon.Keys(entry: try #require(resized.first), size: 64, previewScale: 2)
            #expect(after.file != larger.file)
            #expect(after.preview != larger.preview)
        }
    }

    @Test func gridSizeAndScaleInvalidateOnlyThePreviewAndDetailsSkipsIt() async throws {
        try await withFixture { root in
            let (_, folder, _) = fixtureDirectories(in: root)
            try Data().write(to: folder.appending(path: "image.png"))
            let entries = try await DirectoryReader.read(folder)
            let entry = try #require(entries.first)
            let details = FileEntryIcon.Keys(entry: entry, size: 16, previewScale: nil)
            let grid = FileEntryIcon.Keys(entry: entry, size: 64, previewScale: 2)
            let larger = FileEntryIcon.Keys(entry: entry, size: 96, previewScale: 2)
            let scaled = FileEntryIcon.Keys(entry: entry, size: 64, previewScale: 1)
            #expect(details.preview == nil)
            #expect(details.file == grid.file)
            #expect(grid.file == larger.file)
            #expect(grid.file == scaled.file)
            #expect(grid.preview != larger.preview)
            #expect(grid.preview != scaled.preview)
        }
    }

    @Test func dragPreservesOrderAndSkipsItemsAlreadyInTheDestination() async throws {
        try await withFixture { root in
            let (a, b, _) = fixtureDirectories(in: root)
            let first = b.appending(path: "z.txt")
            let second = a.appending(path: "middle.txt")
            let third = b.appending(path: "a.txt")
            for url in [first, second, third] { try Data().write(to: url) }
            var drag = FileDragSources([first, second, third])
            #expect(drag.hover(over: a) == [first, third])
            #expect(drag.hover(over: a) == [first, third])
            #expect(drag.hover(over: b) == [second])
            #expect(drag.eligible(for: a) == [first, third])
        }
    }

    @Test func draggingOntoASelectedFolderRejectsTheWholeGroupAndCancellationClearsTheDrag() async throws {
        try await withFixture { root in
            let (a, b, c) = fixtureDirectories(in: root)
            var drag = FileDragSources([a, b])
            #expect(drag.hover(over: root).isEmpty)
            #expect(drag.hover(over: a).isEmpty)
            #expect(drag.eligible(for: b).isEmpty)
            #expect(drag.hover(over: c) == [a, b])
            drag.end()
            #expect(drag.hover(over: c).isEmpty)
            #expect(drag.eligible(for: c).isEmpty)
        }
    }

    @Test func contextMenusGroupCommandsAndOfferSharingForFilesOnly() async throws {
        try await withFixture { root in
            let session = BrowserSession()
            defer { session.close() }
            try Data().write(to: root.appending(path: "note.txt"))
            try Data().write(to: root.appending(path: "second.txt"))
            let app = root.appending(path: "Reader.app", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: false)
            await session.visit(root).value
            let folder = try #require(session.rows.first { $0.name == "A" })
            let file = try #require(session.rows.first { $0.name == "note.txt" })

            @MainActor func menu(_ entries: [FileEntry], applications: [URL] = []) throws -> NSMenu {
                let context = CommandTargets(entries: entries, clickedURL: entries.first?.url)
                let actions = FileContextActions(context: context, applications: applications, available: {
                    session.canPerform($0, on: $1)
                }, perform: { _ in })
                return try #require(actions).menu
            }

            @MainActor func titles(_ menu: NSMenu) -> [String] {
                menu.items.map { $0.isSeparatorItem ? "|" : $0.title }
            }

            let tools = ["Open in Terminal", "Open in Code Editor", "|"]
            let transfers = ["Cut Files", "Copy Files", "Copy Path", "Move to Trash"]
            let properties = ["|", "Properties"]
            let fileCommands = ["Open", "Quick Look", "Rename", "|"] + tools + transfers
            #expect(try titles(menu([])) == ["New Folder", "|"] + tools + ["Copy Current Folder Path"] + properties)
            #expect(try titles(menu([folder])) == ["Open", "Rename", "Add to Favorites", "|"] + tools + transfers + properties)
            #expect(try titles(menu([file, folder])) == tools + transfers + properties)
            #expect(try titles(menu([file])) == fileCommands + ["|", "Share"] + properties)
            let second = try #require(session.rows.first { $0.name == "second.txt" })
            #expect(try titles(menu([file, second])) == tools + transfers + ["|", "Share"] + properties)
            let compatible = try menu([file], applications: [app])
            #expect(titles(compatible) == fileCommands + ["|", "Open With", "Share"] + properties)
            let submenu = try #require(compatible.item(withTitle: "Open With")?.submenu)
            #expect(titles(submenu) == ["Reader", "|", "Select Default App…"])
            #expect(submenu.items.first?.image != nil)
        }
    }

    @Test func sharingFromEitherSelectedFilePresentsOnePickerWithOnlyTheSelectedURLs() async throws {
        try await withFixture { root in
            for name in ["a.txt", "b.txt", "c.txt"] { try Data().write(to: root.appending(path: name)) }
            let session = BrowserSession()
            defer { session.close() }
            await session.visit(root).value
            let first = try #require(session.rows.first { $0.name == "a.txt" }?.url)
            let last = try #require(session.rows.first { $0.name == "c.txt" }?.url)
            let window = NSWindow()
            window.setContentSize(NSSize(width: 600, height: 400))
            let view = try #require(window.contentView)
            let click = NSPoint(x: 130, y: 280)
            for selection in [[first], [first, last]] {
                session.selection = Set(selection)
                for clicked in selection {
                    let context = CommandTargets(entries: session.commandTargets.entries, clickedURL: clicked)
                    var requests: [[URL]] = []
                    ExplorerView.share(context.forAction(.share), in: window, at: click) { urls, anchor, _, edge in
                        #expect(edge == .maxX)
                        #expect(!anchor.isEmpty)
                        #expect(anchor.contains(view.convert(click, from: nil)))
                        requests.append(urls)
                    }
                    #expect(requests == [selection])
                    #expect(session.selection == Set(selection))
                }
            }

            let menuLocation = NSPoint(x: 130, y: 24)
            let overhangClick = NSPoint(x: 180, y: -48)
            var fallbackAnchors: [NSRect] = []
            ExplorerView.share(
                session.commandTargets.forAction(.share),
                in: window,
                at: overhangClick,
                fallbackPoint: menuLocation
            ) { urls, anchor, _, edge in
                #expect(urls == [first, last])
                #expect(edge == .maxX)
                #expect(anchor.contains(view.convert(menuLocation, from: nil)))
                fallbackAnchors.append(anchor)
            }
            #expect(fallbackAnchors.count == 1)

            var centerAnchors: [NSRect] = []
            ExplorerView.share(
                session.commandTargets.forAction(.share),
                in: window,
                at: overhangClick,
                fallbackPoint: NSPoint(x: -20, y: -20)
            ) { _, anchor, _, edge in
                #expect(edge == .maxX)
                #expect(anchor.contains(NSPoint(x: view.bounds.midX, y: view.bounds.midY)))
                centerAnchors.append(anchor)
            }
            #expect(centerAnchors.count == 1)
        }
    }

    @Test func commandsUseTheSelectionUnlessTheActionTargetsTheClickedItem() async throws {
        try await withFixture { root in
            let session = BrowserSession()
            defer { session.close() }
            try Data().write(to: root.appending(path: "note.txt"))
            await session.visit(root).value
            let a = try #require(session.rows.first { $0.name == "A" }?.url)
            let b = try #require(session.rows.first { $0.name == "B" }?.url)
            let file = try #require(session.rows.first { $0.name == "note.txt" }?.url)
            session.selection = []
            #expect(!session.canPerform(.open, on: session.commandTargets))
            #expect(!session.canPerform(.copyFiles, on: session.commandTargets))
            #expect(session.canPerform(.copyPath, on: session.commandTargets))

            session.selection = [a]
            #expect(session.canPerform(.open, on: session.commandTargets))
            #expect(session.canPerform(.rename, on: session.commandTargets))
            #expect(!session.canPerform(.quickLook, on: session.commandTargets))

            session.selection = [file]
            #expect(session.canPerform(.quickLook, on: session.commandTargets))

            session.selection = [a, b]
            let group = session.commandTargets
            #expect(!session.canPerform(.open, on: group))
            #expect(!session.canPerform(.rename, on: group))
            #expect(session.canPerform(.trash, on: group))
            #expect(group.urls == [a, b])
            let context = CommandTargets(entries: group.entries, clickedURL: b)
            #expect(context.forAction(.copyPath).urls == [b])
            #expect(context.forAction(.openInTerminal).urls == [b])
            #expect(context.forAction(.copyFiles).urls == [a, b])
            #expect(context.forAction(.trash).urls == [a, b])
            #expect(CommandTargets(entries: []).forAction(.openInCodeEditor).urls.isEmpty)
        }
    }

    @Test func equalSearchNamesKeepDistinctTargetsAndExitRestoresFolderSelection() async throws {
        try await withFixture { root in
            try Data().write(to: root.appending(path: "A/report.txt"))
            try Data().write(to: root.appending(path: "B/report.txt"))
            let session = BrowserSession()
            defer { session.close() }
            await session.visit(root).value
            let folder = try #require(session.rows.last?.url)
            session.selection = [folder]
            session.beginSearch()
            await session.updateSearch("report")?.value
            #expect(session.rows.map(\.name) == ["report.txt", "report.txt"])
            let first = try #require(session.rows.first { $0.containingFolder.lastPathComponent == "A" }?.url)
            let second = try #require(session.rows.first { $0.containingFolder.lastPathComponent == "B" }?.url)
            session.selection = [second, first]
            #expect(session.selectedURLs == [first, second])
            session.selection = [second]
            #expect(session.selectedEntry?.url == second)
            session.endSearch()
            #expect(session.selectedURLs == [folder])
            #expect(session.listing.entries(matching: [folder, second]) == nil)
        }
    }

    @Test func reversedRangeIncludesBothEndpointsAndRefreshDropsOnlyMissingTargets() async throws {
        try await withFixture { root in
            let session = BrowserSession()
            defer { session.close() }
            await session.visit(root).value
            let urls = session.rows.map(\.url)
            try #require(urls.count == 3)
            session.selection = session.listing.urls(from: 2, through: 0)
            #expect(session.selectedURLs == urls)
            await session.applySort(EntrySort(order: .reverse))?.value
            #expect(session.selectedURLs == Array(urls.reversed()))
            try FileManager.default.removeItem(at: urls[1])
            try FileManager.default.createDirectory(at: root.appending(path: "D"), withIntermediateDirectories: false)
            await session.refreshCurrentFolder()?.value
            #expect(session.selectedURLs == [urls[2], urls[0]])
            #expect(session.listing.entries(matching: Set(urls)) == nil)
            #expect(session.listing.entries(matching: [urls[1]]) == nil)
        }
    }

    @Test func gridExtendsSelectionIntoAPartialRowAndBackFromTheLead() async throws {
        try await withFixture { root in
            let session = BrowserSession()
            defer { session.close() }
            await session.visit(root).value
            let urls = session.rows.map(\.url)
            try #require(urls.count == 3)
            let (a, b, c) = (urls[0], urls[1], urls[2])
            session.selection = [b]
            let down = try #require(session.listing.gridTarget(.down, lead: b, columns: 2))
            let anchor = try #require(session.listing.selectionIndex(preferred: b))
            session.selection = session.listing.urls(from: anchor, through: down)
            #expect(session.selectedURLs == [b, c])
            #expect(session.listing.gridTarget(.down, lead: c, columns: 2) == 2)
            let up = try #require(session.listing.gridTarget(.up, lead: c, columns: 2))
            session.selection = session.listing.urls(from: anchor, through: up)
            #expect(session.selectedURLs == [a, b])
            #expect(session.listing.gridTarget(.up, lead: b, columns: 2) == 1)
            #expect(session.listing.gridTarget(.right, lead: b, columns: 2) == 2)
            #expect(session.listing.gridTarget(.down, lead: b, columns: 1) == 2)
        }
    }

    @Test func previewSkipsFoldersWithoutWrappingOrClampingToAPartialRow() async throws {
        try await withFixture { root in
            try Data().write(to: root.appending(path: "one.txt"))
            try Data().write(to: root.appending(path: "two.txt"))
            let session = BrowserSession()
            defer { session.close() }
            await session.visit(root).value
            let one = try #require(session.rows.first { $0.name == "one.txt" })
            let two = try #require(session.rows.first { $0.name == "two.txt" })
            let folder = try #require(session.rows.first { $0.isFolder })
            let listing = FileListing(rows: [one, folder, two])
            #expect(listing.previewNeighbor(of: one.url, arrow: .right, columns: 3) == two.url)
            #expect(listing.previewNeighbor(of: one.url, arrow: .right, columns: 2) == nil)
            #expect(listing.previewNeighbor(of: one.url, arrow: .down, columns: 1) == two.url)
            #expect(listing.previewNeighbor(of: two.url, arrow: .up, columns: nil) == one.url)
            #expect(listing.previewNeighbor(of: one.url, arrow: .right, columns: nil) == nil)
            let partial = FileListing(rows: [folder, one, two])
            #expect(partial.previewNeighbor(of: one.url, arrow: .down, columns: 2) == nil)
        }
    }

    @Test func typeSelectMatchesPrefixesIgnoringCaseDiacriticsAndIncludingSpaces() {
        let base = URL(filePath: "/tmp/type-select-fixture", directoryHint: .isDirectory)
        let names = ["Alpha.txt", "Café menu.txt", "File alpha.txt", "File beta.txt", "Notes.txt"]
        let entries = names.map { name in
            FileEntry(url: base.appending(path: name), name: name, isFolder: false, isRegularFile: true, kind: "Plain Text", size: 1, modified: nil)
        }
        let listing = FileListing(rows: entries)

        #expect(listing.typeSelectTarget(for: "alpha", after: entries[4].url) == 0)
        #expect(listing.typeSelectTarget(for: "ALPHA", after: entries[4].url) == 0)
        #expect(listing.typeSelectTarget(for: "cafe", after: entries[0].url) == 1)
        #expect(listing.typeSelectTarget(for: "CAFÉ M", after: entries[0].url) == 1)
        #expect(listing.typeSelectTarget(for: "file ", after: entries[0].url) == 2)
        #expect(listing.typeSelectTarget(for: "file b", after: entries[2].url) == 3)
        #expect(listing.typeSelectTarget(for: "file a", after: entries[3].url) == 2)
        #expect(listing.typeSelectTarget(for: "file", after: entries[3].url) == 3)
        #expect(listing.typeSelectTarget(for: "missing", after: entries[0].url) == nil)
        #expect(listing.typeSelectTarget(for: "", after: entries[0].url) == nil)
    }

    @Test func typeSelectCyclesRepeatedCharactersAndWrapsAround() {
        let base = URL(filePath: "/tmp/type-select-cycle", directoryHint: .isDirectory)
        let names = ["Alpha.txt", "Apricot.txt", "Avocado.txt", "Beta.txt"]
        let entries = names.map { name in
            FileEntry(url: base.appending(path: name), name: name, isFolder: false, isRegularFile: true, kind: "Plain Text", size: 1, modified: nil)
        }
        let listing = FileListing(rows: entries)

        #expect(listing.typeSelectTarget(for: "a", after: nil) == 0)
        #expect(listing.typeSelectTarget(for: "a", after: entries[3].url) == 0)
        #expect(listing.typeSelectTarget(for: "aa", after: entries[0].url) == 1)
        #expect(listing.typeSelectTarget(for: "aA", after: entries[0].url) == 1)
        #expect(listing.typeSelectTarget(for: "aaa", after: entries[1].url) == 2)
        #expect(listing.typeSelectTarget(for: "aaaa", after: entries[2].url) == 0)
        #expect(listing.typeSelectTarget(for: "bb", after: entries[3].url) == 3)
        #expect(listing.typeSelectTarget(for: "zz", after: entries[0].url) == nil)
    }

    @Test func typeSelectMatchPreservesValidPrefixesFallsBackToFreshCharacterAndRejectsLeadingSpace() {
        let base = URL(filePath: "/tmp/type-select-match", directoryHint: .isDirectory)
        let names = [" Leading.txt", "Apple.txt", "Apricot.txt", "Banana.txt", "Berry.txt", "File alpha.txt", "File beta.txt"]
        let entries = names.map { name in
            FileEntry(url: base.appending(path: name), name: name, isFolder: false, isRegularFile: true, kind: "Plain Text", size: 1, modified: nil)
        }
        let listing = FileListing(rows: entries)

        #expect(listing.typeSelectMatch(appending: "a", to: nil, after: nil) == .init(index: 1, prefix: "a"))
        #expect(listing.typeSelectMatch(appending: "b", to: "a", after: entries[1].url) == .init(index: 3, prefix: "b"))
        #expect(listing.typeSelectMatch(appending: "e", to: "b", after: entries[3].url) == .init(index: 4, prefix: "be"))
        #expect(listing.typeSelectMatch(appending: "a", to: "a", after: entries[1].url) == .init(index: 2, prefix: "aa"))
        #expect(listing.typeSelectMatch(appending: "a", to: "aa", after: entries[2].url) == .init(index: 1, prefix: "aaa"))
        #expect(listing.typeSelectMatch(appending: "b", to: "aaa", after: entries[1].url) == .init(index: 3, prefix: "b"))
        #expect(listing.typeSelectMatch(appending: " ", to: "file", after: entries[5].url) == .init(index: 5, prefix: "file "))
        #expect(listing.typeSelectMatch(appending: "b", to: "file ", after: entries[5].url) == .init(index: 6, prefix: "file b"))
        #expect(listing.typeSelectMatch(appending: " ", to: nil, after: entries[1].url) == nil)
        #expect(listing.typeSelectMatch(appending: " ", to: "a", after: entries[1].url) == nil)
        #expect(listing.typeSelectMatch(appending: "z", to: "a", after: entries[1].url) == nil)
    }

    @Test func typeSelectBufferStartsFreshAfterTimeoutAndResets() {
        var buffer = TypeSelectBuffer()
        let start = ContinuousClock.now

        #expect(!buffer.isActive(at: start))
        #expect(buffer.activeText(at: start) == nil)
        buffer.update("f", at: start)
        #expect(buffer.activeText(at: start) == "f")
        #expect(buffer.isActive(at: start))

        let withinTimeout = start + .milliseconds(400)
        #expect(buffer.activeText(at: withinTimeout) == "f")
        buffer.update("fi", at: withinTimeout)
        #expect(buffer.activeText(at: withinTimeout) == "fi")
        #expect(buffer.isActive(at: withinTimeout))

        let afterTimeout = withinTimeout + TypeSelectBuffer.timeout
        #expect(!buffer.isActive(at: afterTimeout))
        #expect(buffer.activeText(at: afterTimeout) == nil)
        buffer.update("b", at: afterTimeout)
        #expect(buffer.activeText(at: afterTimeout) == "b")
        #expect(buffer.isActive(at: afterTimeout))

        buffer.update("", at: afterTimeout)
        #expect(buffer.text.isEmpty)
        #expect(!buffer.isActive(at: afterTimeout))

        buffer.update("c", at: afterTimeout)
        buffer.reset()
        #expect(buffer.text.isEmpty)
        #expect(!buffer.isActive(at: afterTimeout))
    }

    @Test func sessionTypeSelectPreservesSelectionOnMissHandlesSpaceAndResetsAcrossTransitions() async throws {
        try await withFixture { root in
            let folder = root.appending(path: "C")
            let files = ["Alpha.txt", "Apricot.txt", "Café.txt", "File alpha.txt", "File beta.txt"]
            for name in files {
                try Data().write(to: folder.appending(path: name))
            }
            let tabs = BrowserTabs()
            defer { tabs.closeAll() }
            let session = tabs.active
            await session.visit(folder).value

            let alpha = try #require(session.rows.first { $0.name == "Alpha.txt" }?.url)
            let apricot = try #require(session.rows.first { $0.name == "Apricot.txt" }?.url)
            let cafe = try #require(session.rows.first { $0.name == "Café.txt" }?.url)
            let fileAlpha = try #require(session.rows.first { $0.name == "File alpha.txt" }?.url)
            let fileBeta = try #require(session.rows.first { $0.name == "File beta.txt" }?.url)
            let t0 = ContinuousClock.now

            #expect(session.typeSelect(" ", at: t0) == nil)
            #expect(!session.isTypeSelectActive(at: t0))
            #expect(session.selection == [alpha])

            #expect(session.typeSelect("f", at: t0) == fileAlpha)
            #expect(session.selection == [fileAlpha])
            #expect(session.typeSelect("i", at: t0 + .milliseconds(100)) == fileAlpha)
            #expect(session.typeSelect("l", at: t0 + .milliseconds(200)) == fileAlpha)
            #expect(session.typeSelect("e", at: t0 + .milliseconds(300)) == fileAlpha)
            #expect(session.typeSelect(" ", at: t0 + .milliseconds(400)) == fileAlpha)
            #expect(session.typeSelect("b", at: t0 + .milliseconds(500)) == fileBeta)
            #expect(session.selection == [fileBeta])

            #expect(session.typeSelect("z", at: t0 + .milliseconds(600)) == nil)
            #expect(session.selection == [fileBeta])
            #expect(!session.isTypeSelectActive(at: t0 + .milliseconds(650)))
            #expect(!session.clearTypeSelect(at: t0 + .milliseconds(650)))

            let t1 = t0 + .seconds(2)
            #expect(session.typeSelect("c", at: t1) == cafe)
            #expect(session.typeSelect("a", at: t1 + .milliseconds(100)) == cafe)
            #expect(session.typeSelect("f", at: t1 + .milliseconds(200)) == cafe)
            #expect(session.typeSelect("e", at: t1 + .milliseconds(300)) == cafe)
            #expect(session.selection == [cafe])
            #expect(session.clearTypeSelect(at: t1 + .milliseconds(350)))
            #expect(!session.clearTypeSelect(at: t1 + .milliseconds(350)))

            let t2 = t1 + .seconds(2)
            #expect(session.typeSelect(" ", at: t2) == nil)
            #expect(session.typeSelect("a", at: t2) == alpha)
            #expect(session.typeSelect("a", at: t2 + .milliseconds(100)) == apricot)
            #expect(session.typeSelect("a", at: t2 + .milliseconds(200)) == alpha)

            session.selection = [alpha, apricot]
            let t3 = t2 + .seconds(2)
            #expect(session.typeSelect("a", preferredCurrent: apricot, at: t3) == apricot)
            #expect(session.selection == [apricot])

            session.selection = [cafe]
            #expect(!session.isTypeSelectActive(at: t3 + .milliseconds(100)))

            #expect(session.typeSelect("a", at: t3 + .milliseconds(200)) == alpha)
            #expect(session.isTypeSelectActive(at: t3 + .milliseconds(200)))
            session.browseLayout = .icons(.medium)
            #expect(!session.isTypeSelectActive(at: t3 + .milliseconds(200)))

            #expect(session.typeSelect("a", at: t3 + .milliseconds(300)) == alpha)
            await tabs.open(at: folder).value
            #expect(!session.isTypeSelectActive(at: t3 + .milliseconds(300)))
            tabs.select(session)
            #expect(!session.isTypeSelectActive(at: t3 + .milliseconds(300)))

            session.beginSearch()
            await session.updateSearch("file")?.value
            let t4 = t3 + .seconds(2)
            #expect(session.typeSelect("f", at: t4) == fileAlpha)
            #expect(session.typeSelect("i", at: t4 + .milliseconds(50)) == fileAlpha)
            #expect(session.typeSelect("l", at: t4 + .milliseconds(100)) == fileAlpha)
            #expect(session.typeSelect("e", at: t4 + .milliseconds(150)) == fileAlpha)
            #expect(session.typeSelect(" ", at: t4 + .milliseconds(200)) == fileAlpha)
            #expect(session.typeSelect("b", at: t4 + .milliseconds(250)) == fileBeta)
            #expect(session.selection == [fileBeta])
            session.endSearch()
            #expect(!session.isTypeSelectActive(at: t4 + .milliseconds(300)))
        }
    }

    @Test func sessionTypeSelectFallsBackToFreshPrefixWithoutEscapeAcrossFolderAndSearch() async throws {
        try await withFixture { root in
            let folder = root.appending(path: "C")
            for name in [" Leading.txt", "Apple.txt", "Apricot.txt", "Banana.txt", "Berry.txt"] {
                try Data().write(to: folder.appending(path: name))
            }
            let prefixFolder = root.appending(path: "Prefix", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: prefixFolder, withIntermediateDirectories: true)
            for name in ["Abacus.txt", "Apple.txt", "Banana.txt"] {
                try Data().write(to: prefixFolder.appending(path: name))
            }

            let session = BrowserSession()
            defer { session.close() }
            await session.visit(folder).value

            let apple = try #require(session.rows.first { $0.name == "Apple.txt" }?.url)
            let banana = try #require(session.rows.first { $0.name == "Banana.txt" }?.url)
            let berry = try #require(session.rows.first { $0.name == "Berry.txt" }?.url)
            let t0 = ContinuousClock.now

            #expect(session.typeSelect("a", at: t0) == apple)
            #expect(session.selection == [apple])
            #expect(session.typeSelect("b", at: t0 + .milliseconds(100)) == banana)
            #expect(session.selection == [banana])
            #expect(session.typeSelect("e", at: t0 + .milliseconds(200)) == berry)
            #expect(session.selection == [berry])
            #expect(session.typeSelect("b", at: t0 + .milliseconds(300)) == berry)
            #expect(session.typeSelect("b", at: t0 + .milliseconds(400)) == banana)
            #expect(session.selection == [banana])
            #expect(session.typeSelect("a", at: t0 + .milliseconds(500)) == apple)
            #expect(session.selection == [apple])

            #expect(session.typeSelect("z", at: t0 + .milliseconds(600)) == nil)
            #expect(session.selection == [apple])
            #expect(!session.isTypeSelectActive(at: t0 + .milliseconds(650)))

            #expect(session.typeSelect("a", at: t0 + .milliseconds(700)) == apple)
            #expect(session.typeSelect(" ", at: t0 + .milliseconds(800)) == nil)
            #expect(session.selection == [apple])
            #expect(!session.isTypeSelectActive(at: t0 + .milliseconds(850)))

            session.beginSearch()
            await session.updateSearch(".txt")?.value
            let t1 = t0 + .seconds(2)
            #expect(session.typeSelect("a", at: t1) == apple)
            #expect(session.typeSelect("b", at: t1 + .milliseconds(100)) == banana)
            #expect(session.typeSelect("e", at: t1 + .milliseconds(200)) == berry)
            #expect(session.selection == [berry])
            #expect(session.typeSelect("z", at: t1 + .milliseconds(300)) == nil)
            #expect(session.selection == [berry])
            #expect(!session.isTypeSelectActive(at: t1 + .milliseconds(350)))
            session.endSearch()

            await session.visit(prefixFolder).value
            let abacus = try #require(session.rows.first { $0.name == "Abacus.txt" }?.url)
            let prefixBanana = try #require(session.rows.first { $0.name == "Banana.txt" }?.url)
            let t2 = t1 + .seconds(2)
            #expect(session.typeSelect("a", at: t2) == abacus)
            #expect(session.typeSelect("b", at: t2 + .milliseconds(100)) == abacus)
            #expect(session.selection == [abacus])
            #expect(session.typeSelect("b", at: t2 + .milliseconds(200)) == prefixBanana)
            #expect(session.selection == [prefixBanana])
        }
    }

    @Test func lookupMatchesAnIndexRebuiltAfterSortingAndReplacingRows() async throws {
        try await withFixture { root in
            let session = BrowserSession()
            defer { session.close() }
            await session.visit(root).value
            let original = session.rows.map(\.url)

            func checkLookup(_ listing: FileListing) {
                let index = Dictionary(uniqueKeysWithValues: listing.rows.enumerated().map { ($0.element.url, $0.offset) })
                for url in original {
                    #expect(listing.index(of: url) == index[url])
                }
            }

            checkLookup(session.listing)
            await session.applySort(EntrySort(order: .reverse))?.value
            checkLookup(session.listing)
            await session.visit(root.appending(path: "A", directoryHint: .isDirectory)).value
            checkLookup(session.listing)
        }
    }

    @Test func aClosedTabRejectsFolderCreationTrashAndApplicationFailures() async throws {
        try await withFixture { root in
            let session = BrowserSession()
            await session.visit(root).value
            let entry = try #require(session.rows.first)
            session.close()

            let creation = session.createNewFolder()
            let trash = session.moveToTrash([entry]) { _ in [] }
            session.reportApplicationFailure(.open, file: entry.url, scope: session.itemScope, error: CocoaError(.fileReadUnknown))

            await creation?.value
            await trash?.value
            #expect(creation == nil)
            #expect(trash == nil)
            #expect(session.operationFailures.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: root.appending(path: "New folder").path))
        }
    }

    @Test func switchingTabsChangingItemsOrClosingTheWindowInvalidatesPendingCommands() async throws {
        try await withFixture { root in
            let tabs = BrowserTabs()
            defer { tabs.closeAll() }
            let first = tabs.active
            await first.visit(root).value
            let scope = tabs.commandScope
            await tabs.open(at: root).value
            #expect(tabs.commandScope != scope)
            tabs.select(first)
            #expect(tabs.commandScope != scope)
            let returned = tabs.commandScope
            first.beginSearch()
            #expect(tabs.commandScope != returned)
            first.endSearch()
            let beforeClose = tabs.commandScope
            tabs.closeAll()
            #expect(tabs.commandScope != beforeClose)
        }
    }

    @Test func onlySubmittedQueriesAndSuccessfullyOpenedTypedPathsPersist() async throws {
        try await withFixture { root in
            let suite = "local.fileexplorer.tests.\(UUID().uuidString)"
            let preferences = try #require(UserDefaults(suiteName: suite))
            defer { preferences.removePersistentDomain(forName: suite) }
            let history = RecentHistory(preferences: preferences)
            let session = BrowserSession(recentHistory: history)
            defer { session.close() }
            let (a, b, c) = fixtureDirectories(in: root)
            try Data().write(to: a.appending(path: "report.txt"))

            await session.visit(root).value
            await session.visit(c).value
            await session.visit(path: a.path)?.value
            await session.visit(path: b.path)?.value
            await session.visit(path: a.path)?.value
            await session.visit(path: root.appending(path: "Missing").path)?.value
            #expect(session.error != nil)
            #expect(history.locations == [a.path, b.path])

            session.beginSearch()
            session.submitSearch()
            await session.updateSearch("rep")?.value
            #expect(history.searches.isEmpty)
            await session.updateSearch("report")?.value
            session.submitSearch()
            #expect(session.selectedEntry?.name == "report.txt")
            await session.updateSearch("no matches")?.value
            session.submitSearch()
            session.endSearch()
            session.beginSearch()
            session.submitSearch(repeating: "report")
            #expect(session.search?.query == "report")

            let reloaded = RecentHistory(preferences: try #require(UserDefaults(suiteName: suite)))
            #expect(reloaded.locations == [a.path, b.path])
            #expect(reloaded.searches == ["report", "no matches"])

            history.clear()
            #expect(history.locations.isEmpty)
            #expect(history.searches.isEmpty)
            #expect(session.search?.query == "report")
            await session.back()?.value
            #expect(session.directory == b)
            await session.forward()?.value
            #expect(session.directory == a)
            let cleared = RecentHistory(preferences: try #require(UserDefaults(suiteName: suite)))
            #expect(cleared.locations.isEmpty)
            #expect(cleared.searches.isEmpty)
        }
    }

    @Test(arguments: [false, true])
    func aPendingTypedLocationStaysOutOfHistoryAfterClearOrCancellation(cancel: Bool) async throws {
        try await withFixture { root in
            let suite = "local.fileexplorer.tests.\(UUID().uuidString)"
            let preferences = try #require(UserDefaults(suiteName: suite))
            defer { preferences.removePersistentDomain(forName: suite) }
            let history = RecentHistory(preferences: preferences)
            let a = root.appending(path: "A", directoryHint: .isDirectory)
            let entries = try await DirectoryReader.read(a)
            let gate = AsyncValueGate<[FileEntry]>()
            let session = BrowserSession(readDirectory: { url in
                if url == a { return await gate.hold(entries) }
                return try await DirectoryReader.read(url)
            }, recentHistory: history)
            defer { session.close() }
            await session.visit(root).value

            let request = try #require(session.visit(path: a.path))
            await gate.waitUntilHeld()
            if cancel {
                session.cancelNavigation()
            } else {
                history.clear()
            }
            await gate.release()
            await request.value

            #expect(session.directory == (cancel ? root : a))
            #expect(history.locations.isEmpty)
        }
    }

    @Test func aReplacementSearchRejectsLateResultsAndEscapeRestoresTheDirectorySelectionAndHistory() async throws {
        try await withFixture { root in
            let a = root.appending(path: "A", directoryHint: .isDirectory)
            for name in ["old.txt", "new.txt"] {
                try Data().write(to: a.appending(path: name))
            }
            let gate = AsyncValueGate<[FileEntry]>()
            let session = BrowserSession(scanSearch: { directory, query, publish in
                let rows = (try? await DirectoryReader.read(directory))?.filter { $0.name == "\(query).txt" } ?? []
                if query == "old" {
                    await publish(SearchReader.Batch(rows: await gate.hold(rows)))
                } else {
                    await publish(SearchReader.Batch(rows: rows))
                }
            })
            defer { session.close() }
            await session.visit(root).value
            await session.visit(a).value
            session.selection = [try #require(session.rows.first { $0.name == "old.txt" }?.url)]

            session.beginSearch()
            let previous = try #require(session.updateSearch("old"))
            #expect(session.search?.isSearching == true)
            await gate.waitUntilHeld()
            await session.updateSearch("new")?.value
            await gate.release()
            await previous.value

            #expect(previous.isCancelled)
            #expect(session.rows.map(\.name) == ["new.txt"])
            session.submitSearch()
            #expect(session.selectedEntry?.name == "new.txt")
            session.endSearch()
            #expect(session.rows.map(\.name) == ["Nested", "new.txt", "old.txt"])
            #expect(session.selectedEntry?.name == "old.txt")
            await session.back()?.value
            #expect(session.directory == root)
            #expect(session.canGoForward)
        }
    }

    @Test(arguments: [false, true])
    func navigatingOrClosingATabDiscardsItsPendingSearch(closeTab: Bool) async throws {
        try await withFixture { root in
            let (a, b, _) = fixtureDirectories(in: root)
            try Data().write(to: a.appending(path: "old.txt"))
            try Data().write(to: b.appending(path: "new.txt"))
            let gate = AsyncValueGate<[FileEntry]>()
            let tabs = BrowserTabs {
                BrowserSession(scanSearch: { directory, query, publish in
                    let rows = (try? await DirectoryReader.read(directory))?.filter { $0.name == "\(query).txt" } ?? []
                    if query == "old" {
                        await publish(SearchReader.Batch(rows: await gate.hold(rows)))
                    } else {
                        await publish(SearchReader.Batch(rows: rows))
                    }
                })
            }
            defer { tabs.closeAll() }
            let first = tabs.active
            await first.visit(a).value
            first.beginSearch()
            let request = try #require(first.updateSearch("old"))
            await gate.waitUntilHeld()

            await tabs.open(at: root).value
            let second = tabs.active
            await second.visit(b).value
            second.beginSearch()
            await second.updateSearch("new")?.value
            tabs.select(first)
            if closeTab {
                #expect(tabs.closeActive())
            } else {
                await first.visit(b).value
            }

            await gate.release()
            await request.value
            #expect(request.isCancelled)
            #expect(first.search == nil)
            #expect(first.directory == (closeTab ? a : b))
            #expect(first.rows.map(\.name) == (closeTab ? ["Nested", "old.txt"] : ["new.txt"]))
            #expect(second.search?.query == "new")
            #expect(second.rows.map(\.name) == ["new.txt"])
        }
    }

    @Test func renamingANestedResultKeepsTheMatchingNewURLSelectedAndPasteUsesTheCommittedFolder() async throws {
        try await withFixture { root in
            let a = root.appending(path: "A", directoryHint: .isDirectory)
            let bytes = Data("report".utf8)
            try bytes.write(to: a.appending(path: "Nested/report.txt"))
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let clipboard = FileClipboard(pasteboard: board)
            let session = BrowserSession()
            defer { session.close() }
            await session.visit(a).value
            session.beginSearch()
            await session.updateSearch("report")?.value
            let source = try #require(session.rows.first?.url)
            let nested = source.deletingLastPathComponent()
            let destination = nested.appending(path: "report.md")
            session.selection = [source]

            session.beginRename()
            let draft = try #require(session.renameDraft)
            draft.edit("report.md")
            #expect(session.submitRename(draft) == nil)
            let confirmation = try #require(draft.extensionChange)
            await session.confirmExtensionChange(confirmation)?.value
            #expect(session.rows.map(\.url) == [destination])
            #expect(session.selectedURLs == [destination])
            #expect(!FileManager.default.fileExists(atPath: source.path))
            #expect(try Data(contentsOf: destination) == bytes)

            #expect(clipboard.write(session.selectedURLs, for: .copy))
            await session.paste(from: clipboard)?.value
            let pasted = nested.deletingLastPathComponent().appending(path: "report.md")
            #expect(Set(session.rows.map(\.url)) == [destination, pasted])
            #expect(session.selectedURLs == [destination])
            #expect(try Data(contentsOf: pasted) == bytes)

            session.beginRename()
            let nextDraft = try #require(session.renameDraft)
            nextDraft.edit("notes.md")
            await session.submitRename(nextDraft)?.value
            #expect(session.rows.map(\.url) == [pasted])
            #expect(session.selectedURLs.isEmpty)
        }
    }

    @Test func tabsKeepIndependentHistorySortAndSelection() async throws {
        try await withFixture { root in
            let (a, b, c) = fixtureDirectories(in: root)
            for name in ["B/one.txt", "B/two.txt", "C/one.txt", "C/two.txt"] {
                try Data().write(to: root.appending(path: name))
            }
            let tabs = BrowserTabs()
            defer { tabs.closeAll() }
            let first = tabs.active
            await first.visit(a).value
            await first.visit(b).value
            let selected = try #require(first.rows.last?.url)
            first.selection = [selected]

            await tabs.open(at: a).value
            let second = tabs.active
            #expect(second !== first)
            #expect(second.directory == b)
            #expect(!second.canGoBack)
            #expect(second.selectedEntry?.name == "one.txt")
            await second.visit(c).value
            await second.applySort(EntrySort(order: .reverse))?.value

            tabs.select(first)
            #expect(tabs.active === first)
            #expect(first.directory == b)
            #expect(first.selection == [selected])
            #expect(first.rows.map(\.name) == ["one.txt", "two.txt"])
            await first.back()?.value
            #expect(first.directory == a)
            #expect(first.canGoForward)
            #expect(second.directory == c)
            #expect(second.rows.map(\.name) == ["two.txt", "one.txt"])
            #expect(second.selectedEntry?.name == "one.txt")
            #expect(second.canGoBack)
            #expect(tabs.closeActive())
            #expect(tabs.active === second)
            #expect(tabs.sessions.count == 1)
            #expect(!tabs.closeActive())
        }
    }

    @Test func closingAnInactiveTabKeepsTheActiveTabAndSelection() async throws {
        try await withFixture { root in
            let directory = root.appending(path: "A", directoryHint: .isDirectory)
            try Data().write(to: directory.appending(path: "selected.txt"))
            let tabs = BrowserTabs()
            defer { tabs.closeAll() }
            let oldest = tabs.active
            await tabs.open(at: directory).value
            let active = tabs.active
            let selection = active.selection
            await tabs.open(at: directory).value
            let newest = tabs.active
            tabs.select(active)

            #expect(tabs.close(oldest))
            #expect(tabs.close(newest))
            #expect(tabs.active === active)
            #expect(tabs.active.selection == selection)
            #expect(tabs.sessions.count == 1)
            #expect(!tabs.close(active))
        }
    }

    @Test func reorderingTabsPreservesSessionIdentityActiveScopeHistoryAndSelection() async throws {
        try await withFixture { root in
            let (a, b, c) = fixtureDirectories(in: root)
            for name in ["B/one.txt", "B/two.txt", "C/alpha.txt", "C/beta.txt"] {
                try Data().write(to: root.appending(path: name))
            }
            let tabs = BrowserTabs()
            defer { tabs.closeAll() }
            let first = tabs.active
            await first.visit(a).value
            await first.visit(b).value
            let firstSelection = try #require(first.rows.last?.url)
            first.selection = [firstSelection]

            await tabs.open(at: a).value
            let second = tabs.active
            await second.visit(c).value
            let secondSelection = try #require(second.rows.last?.url)
            second.selection = [secondSelection]
            await second.applySort(EntrySort(order: .reverse))?.value

            await tabs.open(at: a).value
            let third = tabs.active
            await third.visit(a).value
            tabs.select(second)
            let scope = tabs.commandScope

            #expect(tabs.move(first, to: 2))
            #expect(tabs.sessions.elementsEqual([second, third, first], by: ===))
            #expect(tabs.active === second)
            #expect(tabs.commandScope == scope)
            #expect(first.canGoBack)
            #expect(first.selection == [firstSelection])
            #expect(second.selection == [secondSelection])
            #expect(second.rows.map(\.name) == ["beta.txt", "alpha.txt"])

            #expect(tabs.move(first, to: 0))
            #expect(tabs.sessions.elementsEqual([first, second, third], by: ===))
            #expect(tabs.active === second)
            #expect(tabs.commandScope == scope)

            #expect(tabs.move(second, to: 2))
            #expect(tabs.sessions.elementsEqual([first, third, second], by: ===))
            #expect(tabs.active === second)
            #expect(tabs.commandScope == scope)

            #expect(tabs.move(second, to: 0))
            #expect(tabs.sessions.elementsEqual([second, first, third], by: ===))
            #expect(tabs.active === second)
            #expect(tabs.commandScope == scope)
            #expect(second.directory == c)
            #expect(second.selection == [secondSelection])
            #expect(second.canGoBack)

            #expect(tabs.closeActive())
            #expect(tabs.active === first)
            #expect(tabs.sessions.elementsEqual([first, third], by: ===))
        }
    }

    @Test func reorderingTabsRejectsNoOpsOutOfBoundsAndForeignSessions() async throws {
        try await withFixture { root in
            let (a, b, _) = fixtureDirectories(in: root)
            let tabs = BrowserTabs()
            let foreign = BrowserSession()
            defer {
                tabs.closeAll()
                foreign.close()
            }
            let first = tabs.active
            await first.visit(a).value
            let singleScope = tabs.commandScope
            #expect(!tabs.move(first, to: 0))
            #expect(tabs.commandScope == singleScope)

            await tabs.open(at: b).value
            let second = tabs.active
            let scope = tabs.commandScope

            #expect(!tabs.move(first, to: 0))
            #expect(!tabs.move(first, to: -1))
            #expect(!tabs.move(first, to: 2))
            #expect(!tabs.move(foreign, to: 0))
            #expect(tabs.sessions.elementsEqual([first, second], by: ===))
            #expect(tabs.active === second)
            #expect(tabs.commandScope == scope)
        }
    }

    @Test func tabDragCalculationResolvesTargetsOffsetsAndOverflowEdgeScroll() {
        let id = BrowserSession().id
        let width: CGFloat = 156
        let stride: CGFloat = 160
        let viewport: CGFloat = 476
        var drag = TabDrag(id: id, sourceIndex: 0, grabOffset: 78, localPointerX: 78, targetIndex: 0)

        drag.localPointerX = -40
        #expect(drag.leadingX(viewportWidth: viewport, tabWidth: width) == 0)
        drag.localPointerX = viewport + 60
        #expect(drag.leadingX(viewportWidth: viewport, tabWidth: width) == viewport - width)

        drag.localPointerX = 420
        let forwardTarget = drag.resolvedTargetIndex(
            viewportWidth: viewport, tabWidth: width, stride: stride, scrollOffset: 0, count: 3
        )
        #expect(forwardTarget == 2)
        drag.targetIndex = forwardTarget
        #expect(drag.siblingOffset(for: 0, stride: stride) == 0)
        #expect(drag.siblingOffset(for: 1, stride: stride) == -stride)
        #expect(drag.siblingOffset(for: 2, stride: stride) == -stride)

        var backwardDrag = TabDrag(id: id, sourceIndex: 6, grabOffset: 78, localPointerX: 6, targetIndex: 6)
        #expect(backwardDrag.scrollDirection(viewportWidth: viewport, scrollOffset: 640, maxScrollOffset: 640) == .leading)
        #expect(backwardDrag.scrollDirection(viewportWidth: viewport, scrollOffset: 0, maxScrollOffset: 640) == nil)
        #expect(backwardDrag.scrollDirection(viewportWidth: viewport, scrollOffset: 0, maxScrollOffset: 0) == nil)
        #expect(backwardDrag.resolvedTargetIndex(
            viewportWidth: viewport, tabWidth: width, stride: stride, scrollOffset: 640, count: 7
        ) == 4)
        #expect(backwardDrag.resolvedTargetIndex(
            viewportWidth: viewport, tabWidth: width, stride: stride, scrollOffset: 0, count: 7
        ) == 0)
        backwardDrag.targetIndex = 2
        #expect(backwardDrag.siblingOffset(for: 1, stride: stride) == 0)
        #expect(backwardDrag.siblingOffset(for: 2, stride: stride) == stride)
        #expect(backwardDrag.siblingOffset(for: 5, stride: stride) == stride)
        #expect(backwardDrag.siblingOffset(for: 6, stride: stride) == 0)

        backwardDrag.localPointerX = viewport - 10
        #expect(backwardDrag.scrollDirection(viewportWidth: viewport, scrollOffset: 0, maxScrollOffset: 640) == .trailing)
        #expect(backwardDrag.scrollDirection(viewportWidth: viewport, scrollOffset: 640, maxScrollOffset: 640) == nil)
        backwardDrag.localPointerX = viewport / 2
        #expect(backwardDrag.scrollDirection(viewportWidth: viewport, scrollOffset: 320, maxScrollOffset: 640) == nil)
    }

    @Test func anInactiveTabCompletesItsReadWithoutChangingTheActiveTab() async throws {
        try await withFixture { root in
            let (a, b, c) = fixtureDirectories(in: root)
            try Data().write(to: b.appending(path: "background.txt"))
            try Data().write(to: c.appending(path: "active.txt"))
            let gate = AsyncValueGate<[FileEntry]>()
            var isFirstSession = true
            let tabs = BrowserTabs {
                defer { isFirstSession = false }
                guard isFirstSession else { return BrowserSession() }
                return BrowserSession { url in
                    let entries = try await DirectoryReader.read(url)
                    if url == b { return await gate.hold(entries) }
                    return entries
                }
            }
            defer { tabs.closeAll() }
            let first = tabs.active
            await first.visit(a).value
            let pending = first.visit(b)
            await gate.waitUntilHeld()

            await tabs.open(at: c).value
            let second = tabs.active
            #expect(second.directory == a)
            await second.visit(c).value
            await gate.release()
            await pending.value

            #expect(first.directory == b)
            #expect(first.selectedEntry?.name == "background.txt")
            #expect(tabs.active === second)
            #expect(second.directory == c)
            #expect(second.selectedEntry?.name == "active.txt")
        }
    }

    @Test func closingATabDiscardsItsPendingDirectoryRead() async throws {
        try await withFixture { root in
            let (a, b, _) = fixtureDirectories(in: root)
            let gate = AsyncValueGate<[FileEntry]>()
            let tabs = BrowserTabs {
                BrowserSession { url in
                    let entries = try await DirectoryReader.read(url)
                    if url == b { return await gate.hold(entries) }
                    return entries
                }
            }
            defer { tabs.closeAll() }
            let first = tabs.active
            await first.visit(a).value
            await tabs.open(at: a).value
            let second = tabs.active
            let pending = second.visit(b)
            await gate.waitUntilHeld()

            #expect(tabs.closeActive())
            await gate.release()
            await pending.value

            #expect(pending.isCancelled)
            #expect(second.directory == a)
            #expect(!second.canGoBack)
            #expect(tabs.active === first)
            #expect(first.directory == a)
            #expect(first.selectedEntry?.name == "Nested")
        }
    }

    @Test func aRenameRefreshesAnInactiveTabAfterTheOriginatingTabCloses() async throws {
        try await withFixture { root in
            let b = root.appending(path: "B", directoryHint: .isDirectory)
            let c = root.appending(path: "C", directoryHint: .isDirectory)
            let source = b.appending(path: "before.txt")
            let renamed = b.appending(path: "after.txt")
            let bytes = Data("fixture".utf8)
            try bytes.write(to: source)
            try Data().write(to: b.appending(path: "sibling.txt"))
            try Data().write(to: c.appending(path: "unrelated.txt"))
            let tabs = BrowserTabs()
            defer { tabs.closeAll() }
            let origin = tabs.active
            await origin.visit(b).value
            await tabs.open(at: b).value
            let affected = tabs.active
            let selection = try #require(affected.rows.last?.url)
            affected.selection = [selection]
            await affected.applySort(EntrySort(order: .reverse))?.value
            await tabs.open(at: b).value
            let unrelated = tabs.active
            await unrelated.visit(c).value
            tabs.select(origin)

            origin.beginRename()
            let draft = try #require(origin.renameDraft)
            draft.edit("after.txt")
            let rename = try #require(origin.submitRename(draft))
            #expect(tabs.closeActive())
            tabs.select(unrelated)
            await rename.value

            #expect(affected.rows.map(\.name) == ["sibling.txt", "after.txt"])
            #expect(affected.selection == [selection])
            #expect(tabs.active === unrelated)
            #expect(unrelated.rows.map(\.name) == ["unrelated.txt"])
            #expect(try Data(contentsOf: renamed) == bytes)
        }
    }

    @Test func aMoveKeepsItsCapturedDestinationAndRefreshesBothInactiveTabs() async throws {
        try await withFixture { root in
            let (a, b, c) = fixtureDirectories(in: root)
            let sourceFile = a.appending(path: "moved.txt")
            let bytes = Data("fixture".utf8)
            try bytes.write(to: sourceFile)
            let tabs = BrowserTabs()
            defer { tabs.closeAll() }
            let source = tabs.active
            await source.visit(a).value
            await tabs.open(at: a).value
            let destination = tabs.active
            await destination.visit(b).value
            await tabs.open(at: b).value
            let unrelated = tabs.active
            await unrelated.visit(c).value
            tabs.select(destination)

            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let clipboard = FileClipboard(pasteboard: board)
            try #require(clipboard.write([sourceFile], for: .move))
            let move = try #require(tabs.active.paste(from: clipboard))
            tabs.select(unrelated)
            await move.value

            #expect(source.rows.map(\.name) == ["Nested"])
            #expect(destination.rows.map(\.name) == ["moved.txt"])
            #expect(tabs.active === unrelated)
            #expect(unrelated.rows.isEmpty)
            #expect(clipboard.pendingURLs.isEmpty)
            #expect(try Data(contentsOf: b.appending(path: "moved.txt")) == bytes)
        }
    }

    @Test func cancelingAnEditedRenameKeepsTheOriginalFileAndSelection() async throws {
        try await withFixture { root in
            let directory = root.appending(path: "C", directoryHint: .isDirectory)
            let source = directory.appending(path: "report.txt")
            let sibling = directory.appending(path: "notes.txt")
            let bytes = Data("report".utf8)
            try bytes.write(to: source)
            try Data().write(to: sibling)
            let session = BrowserSession()
            await session.visit(directory).value

            session.selection = Set(session.rows.map(\.url))
            session.beginRename()
            #expect(session.renameDraft == nil)
            let sourceURL = try #require(session.rows.first { $0.name == "report.txt" }?.url)
            session.selection = [sourceURL]
            session.beginRename()
            let draft = try #require(session.renameDraft)
            #expect(draft.text == "report.txt")
            #expect(draft.initialSelection == NSRange(location: 0, length: 6))
            draft.edit("draft.txt")
            session.cancelRename()

            #expect(session.renameDraft == nil)
            #expect(session.selection == [sourceURL])
            #expect(session.rows.map(\.name) == ["notes.txt", "report.txt"])
            #expect(try Data(contentsOf: source) == bytes)
            #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "draft.txt").path))
        }
    }

    @Test func aDottedFolderSelectsItsWholeNameAndRenamesWithoutConfirmation() async throws {
        try await withFixture { root in
            let directory = root.appending(path: "C", directoryHint: .isDirectory)
            let folder = directory.appending(path: "Folder.v1", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let session = BrowserSession()
            await session.visit(directory).value

            session.beginRename()
            let draft = try #require(session.renameDraft)

            #expect(draft.source == session.selectedEntry?.url)
            #expect(draft.text == "Folder.v1")
            #expect(draft.initialSelection == NSRange(location: 0, length: 9))

            draft.edit("Folder.v2")
            let rename = try #require(session.submitRename(draft))
            await rename.value

            #expect(session.rows.map(\.name) == ["Folder.v2"])
            #expect(!FileManager.default.fileExists(atPath: folder.path))
        }
    }

    @Test(arguments: ["draft.md", "draft", "draft.TXT"])
    func changingOrRemovingAFileExtensionWaitsForConfirmation(_ name: String) async throws {
        try await withFixture { root in
            let directory = root.appending(path: "C", directoryHint: .isDirectory)
            let source = directory.appending(path: "report.txt")
            let destination = directory.appending(path: name)
            let bytes = Data("report".utf8)
            try bytes.write(to: source)
            let session = BrowserSession()
            await session.visit(directory).value
            session.beginRename()
            let draft = try #require(session.renameDraft)
            draft.edit(name)

            #expect(session.submitRename(draft) == nil)
            let canceled = try #require(draft.extensionChange)
            #expect(canceled.name == name)
            #expect(!draft.isSubmitting)
            #expect(try Data(contentsOf: source) == bytes)
            #expect(!FileManager.default.fileExists(atPath: destination.path))

            session.cancelExtensionChange(canceled)
            #expect(session.renameDraft === draft)
            #expect(draft.isEditing)
            #expect(draft.text == name)
            #expect(draft.extensionChange == nil)
            #expect(session.confirmExtensionChange(canceled) == nil)
            #expect(try Data(contentsOf: source) == bytes)

            #expect(session.submitRename(draft) == nil)
            let change = try #require(draft.extensionChange)
            #expect(session.confirmExtensionChange(canceled) == nil)
            let rename = try #require(session.confirmExtensionChange(change))
            await rename.value

            #expect(session.renameDraft == nil)
            #expect(session.selectedEntry?.name == name)
            #expect(try Data(contentsOf: destination) == bytes)
            #expect(!FileManager.default.fileExists(atPath: source.path))
        }
    }

    @Test func anExtensionAdditionNeedsItsOwnConfirmationAfterNavigation() async throws {
        try await withFixture { root in
            let first = root.appending(path: "B", directoryHint: .isDirectory)
            let second = root.appending(path: "C", directoryHint: .isDirectory)
            let source = first.appending(path: "report")
            let secondSource = second.appending(path: "report")
            let bytes = Data("report".utf8)
            try bytes.write(to: source)
            try bytes.write(to: secondSource)
            let session = BrowserSession()
            await session.visit(first).value
            session.beginRename()
            let draft = try #require(session.renameDraft)
            draft.edit("report.txt")
            #expect(session.submitRename(draft) == nil)
            let staleChange = try #require(draft.extensionChange)

            await session.visit(second).value
            #expect(session.renameDraft == nil)
            session.beginRename()
            let secondDraft = try #require(session.renameDraft)
            secondDraft.edit("report.txt")
            #expect(session.submitRename(secondDraft) == nil)
            let change = try #require(secondDraft.extensionChange)
            #expect(session.confirmExtensionChange(staleChange) == nil)
            #expect(try Data(contentsOf: source) == bytes)
            #expect(try Data(contentsOf: secondSource) == bytes)
            #expect(!FileManager.default.fileExists(atPath: first.appending(path: "report.txt").path))
            let destination = second.appending(path: "report.txt")
            #expect(!FileManager.default.fileExists(atPath: destination.path))

            let rename = try #require(session.confirmExtensionChange(change))
            await rename.value

            #expect(session.selectedEntry?.name == "report.txt")
            #expect(try Data(contentsOf: destination) == bytes)
            #expect(!FileManager.default.fileExists(atPath: secondSource.path))
            #expect(try Data(contentsOf: source) == bytes)
        }
    }

    @Test func aFailedRenameCanBeCorrectedAndRefreshesTheSortedSelectionOnSuccess() async throws {
        try await withFixture { root in
            let directory = root.appending(path: "C", directoryHint: .isDirectory)
            let source = directory.appending(path: "report.txt")
            let sibling = directory.appending(path: "notes.txt")
            try Data().write(to: source)
            try Data().write(to: sibling)
            let session = BrowserSession()
            await session.visit(directory).value
            await session.applySort(EntrySort(order: .reverse))?.value
            let sourceURL = try #require(session.rows.first { $0.name == "report.txt" }?.url)
            session.selection = [sourceURL]
            session.beginRename()
            let draft = try #require(session.renameDraft)

            draft.edit("notes.txt")
            await session.submitRename(draft)?.value

            #expect(session.renameDraft === draft)
            #expect(draft.failure == .nameCollision)
            #expect(session.selection == [sourceURL])
            #expect(session.rows.map(\.name) == ["report.txt", "notes.txt"])

            draft.edit("draft.txt")
            await session.submitRename(draft)?.value

            #expect(session.renameDraft == nil)
            #expect(session.rows.map(\.name) == ["notes.txt", "draft.txt"])
            let renamedURL = try #require(session.rows.first { $0.name == "draft.txt" }?.url)
            #expect(session.selection == [renamedURL])
        }
    }

    @Test func aLateRenameRefreshKeepsNewerNavigationAndSelection() async throws {
        try await withFixture { root in
            let directory = root.appending(path: "C", directoryHint: .isDirectory)
            let newerDirectory = root.appending(path: "B", directoryHint: .isDirectory)
            let source = directory.appending(path: "report.txt")
            let renamed = directory.appending(path: "draft.txt")
            let newerSelection = newerDirectory.appending(path: "newer.txt")
            let bytes = Data("report".utf8)
            try bytes.write(to: source)
            try Data().write(to: newerSelection)
            let gate = AsyncValueGate<[FileEntry]>()
            let session = BrowserSession { url in
                let entries = try await DirectoryReader.read(url)
                if url == directory.standardizedFileURL, entries.contains(where: { $0.name == renamed.lastPathComponent }) {
                    return await gate.hold(entries)
                }
                return entries
            }
            await session.visit(directory).value
            session.beginRename()
            let draft = try #require(session.renameDraft)
            draft.edit("draft.txt")
            let rename = try #require(session.submitRename(draft))
            await gate.waitUntilHeld()

            await session.visit(newerDirectory).value
            await gate.release()
            await rename.value

            #expect(session.renameDraft == nil)
            #expect(session.directory == newerDirectory.standardizedFileURL)
            #expect(session.rows.map(\.name) == ["newer.txt"])
            let selectedURL = try #require(session.rows.first?.url)
            #expect(session.selection == [selectedURL])
            #expect(try Data(contentsOf: renamed) == bytes)
        }
    }

    @Test func aNewVisitAfterBackClearsForwardHistory() async throws {
        try await withFixture { root in
            let (a, b, c) = fixtureDirectories(in: root)
            let session = BrowserSession()

            await session.visit(a).value
            await session.visit(b).value
            await session.visit(c).value
            await session.back()?.value
            #expect(session.directory == b)
            #expect(session.canGoForward)

            await session.visit(a).value
            #expect(session.directory == a)
            #expect(!session.canGoForward)
            await session.back()?.value
            #expect(session.directory == b)
        }
    }

    @Test func rejectedDirectoryKeepsThePathRowsSelectionAndHistory() async throws {
        try await withFixture { root in
            let (a, _, c) = fixtureDirectories(in: root)
            let session = BrowserSession()
            await session.visit(a).value
            await session.visit(c).value
            await session.back()?.value

            let selection = session.selection
            #expect(selection.map(\.lastPathComponent) == ["Nested"])

            await session.visit(root.appending(path: "missing", directoryHint: .isDirectory)).value
            #expect(session.error != nil)
            #expect(session.directory == a)
            #expect(session.rows.map(\.name) == ["Nested"])
            #expect(session.selection == selection)
            #expect(!session.canGoBack)
            #expect(session.canGoForward)
            await session.forward()?.value
            #expect(session.directory == c)
            #expect(session.error == nil)
        }
    }

    @Test(arguments: [CocoaError(.fileReadNoPermission) as any Error, POSIXError(.EACCES), POSIXError(.EPERM)])
    func deniedDirectoryOffersAccessGuidanceAndKeepsBrowsingUsable(_ denial: any Error) async throws {
        try await withFixture { root in
            let (a, b, c) = fixtureDirectories(in: root)
            let session = BrowserSession { url in
                if url == b { throw denial }
                return try await DirectoryReader.read(url)
            }
            await session.visit(a).value
            await session.visit(c).value
            await session.back()?.value
            let selection = session.selection

            await session.visit(b).value
            #expect(session.error == .accessDenied(b))
            #expect(session.directory == a)
            #expect(session.rows.map(\.name) == ["Nested"])
            #expect(session.selection == selection)
            #expect(!session.canGoBack)
            #expect(session.canGoForward)

            await session.forward()?.value
            #expect(session.directory == c)
            #expect(session.error == nil)
        }
    }

    @Test func aLateDirectoryReadCannotReplaceANewerVisit() async throws {
        try await withFixture { root in
            let (a, b, _) = fixtureDirectories(in: root)
            let gate = AsyncValueGate<[FileEntry]>()
            let entries = try await DirectoryReader.read(a)
            let session = BrowserSession { url in
                if url == a { return await gate.hold(entries) }
                return try await DirectoryReader.read(url)
            }

            let firstVisit = session.visit(a)
            await gate.waitUntilHeld()
            await session.visit(b).value
            await gate.release()
            await firstVisit.value

            #expect(session.directory == b)
            #expect(session.rows.isEmpty)
            #expect(!session.canGoBack)
            #expect(session.error == nil)
        }
    }

    @Test(arguments: [false, true])
    func anObsoleteHeaderSortCannotReplaceANewerOrderOrPublishAfterTabClosure(close: Bool) async throws {
        try await withFixture { root in
            try Data(count: 2).write(to: root.appending(path: "first.txt"))
            try Data(count: 1).write(to: root.appending(path: "last.txt"))
            let gate = AsyncValueGate<[FileEntry]>()
            let tabs = BrowserTabs {
                BrowserSession(sortRows: { rows, sort in
                    let ordered = rows.sorted(using: sort)
                    if sort == EntrySort(order: .reverse) { return await gate.hold(ordered) }
                    return ordered
                })
            }
            defer { tabs.closeAll() }
            await tabs.open(at: root).value
            let session = tabs.active
            let selected = try #require(session.rows.last?.url)
            let sorting = try #require(session.applySort(EntrySort(order: .reverse)))
            await gate.waitUntilHeld()
            session.selection = [selected]
            if close {
                #expect(tabs.close(session))
            } else {
                session.applySort(EntrySort(column: .size))
            }
            await gate.release()
            await sorting.value
            let files = close ? ["first.txt", "last.txt"] : ["last.txt", "first.txt"]
            #expect(session.rows.map(\.name) == ["A", "B", "C"] + files)
            #expect(session.selectedEntry?.url == selected)
        }
    }

    @Test func aPendingNavigationUsesTheLastHeaderAndSelectsItsFirstRow() async throws {
        try await withFixture { root in
            let gate = AsyncValueGate<[FileEntry]>()
            let session = BrowserSession { url in
                await gate.hold(try await DirectoryReader.read(url))
            }
            defer { session.close() }
            let visit = session.visit(root)
            await gate.waitUntilHeld()
            session.applySort(EntrySort(column: .size))
            session.applySort(EntrySort(order: .reverse))
            await gate.release()
            await visit.value
            #expect(session.rows.map(\.name) == ["C", "B", "A"])
            #expect(session.selectedEntry?.name == "C")
        }
    }

    @Test func aLateRefreshUsesTheLatestOrderAndSelection() async throws {
        try await withFixture { root in
            let gate = AsyncValueGate<[FileEntry]>()
            let session = BrowserSession { url in
                let rows = try await DirectoryReader.read(url)
                if rows.count == 4 { return await gate.hold(rows) }
                return rows
            }
            defer { session.close() }
            await session.visit(root).value
            let selected = try #require(session.rows.last?.url)
            try FileManager.default.createDirectory(at: root.appending(path: "D"), withIntermediateDirectories: false)
            let refresh = try #require(session.refreshCurrentFolder())
            await gate.waitUntilHeld()
            let sorting = session.applySort(EntrySort(order: .reverse))
            session.selection = [selected]
            await sorting?.value
            #expect(session.selectedEntry?.url == selected)
            await gate.release()
            await refresh.value
            #expect(session.rows.map(\.name) == ["D", "C", "B", "A"])
            #expect(session.selectedEntry?.url == selected)
        }
    }

    @Test(arguments: [false, true])
    func refreshedSearchRestoresLateMatchesUnlessSelectionChanges(changeSelection: Bool) async throws {
        try await withFixture { root in
            let (_, folder, _) = fixtureDirectories(in: root)
            for name in ["first.txt", "last.txt", "other.txt"] {
                try Data().write(to: folder.appending(path: name))
            }
            let rows = try await DirectoryReader.read(folder).sorted(using: EntrySort())
            let gate = AsyncValueGate<[FileEntry]>()
            let session = BrowserSession(scanSearch: { _, _, publish in
                await publish(SearchReader.Batch(rows: Array(rows.prefix(2))))
                await publish(SearchReader.Batch(rows: await gate.hold(Array(rows.suffix(1)))))
            })
            defer { session.close() }
            await session.visit(folder).value
            session.beginSearch()
            let scan = try #require(session.updateSearch("txt"))
            await gate.waitUntilHeld()
            await gate.release()
            await scan.value
            let original: Set<URL> = [rows[0].url, rows[2].url]
            session.selection = original
            let refresh = try #require(session.refreshCurrentFolder())
            await gate.waitUntilHeld()
            #expect(session.selection == [rows[0].url])
            if changeSelection { session.selection = [rows[1].url] }
            await session.applySort(EntrySort(order: .reverse))?.value
            await gate.release()
            await refresh.value
            #expect(session.rows.map(\.name) == ["other.txt", "last.txt", "first.txt"])
            #expect(session.selection == (changeSelection ? [rows[1].url] : original))
        }
    }

    @Test func aSearchBatchDuringSortingKeepsURLTiesAndEscapeRestoresTheSortedFolder() async throws {
        try await withFixture { root in
            let (a, b, _) = fixtureDirectories(in: root)
            for folder in [a, b] {
                try Data().write(to: folder.appending(path: "report.txt"))
            }
            try Data().write(to: b.appending(path: "z.txt"))
            let gate = AsyncValueGate<[FileEntry]>()
            let sortGate = AsyncValueGate<[FileEntry]>()
            let session = BrowserSession(scanSearch: { _, _, publish in
                let first = (try? await DirectoryReader.read(b)) ?? []
                let last = (try? await DirectoryReader.read(a)) ?? []
                await publish(SearchReader.Batch(rows: first))
                await publish(SearchReader.Batch(rows: await gate.hold(last)))
            }, sortRows: { rows, sort in
                let ordered = rows.sorted(using: sort)
                if rows.count == 2 { return await sortGate.hold(ordered) }
                return ordered
            })
            defer { session.close() }
            await session.visit(root).value
            let selected = try #require(session.rows.first { $0.name == "B" }?.url)
            session.selection = [selected]
            session.beginSearch()
            let scan = try #require(session.updateSearch("report"))
            await gate.waitUntilHeld()
            let sorting = session.applySort(EntrySort(order: .reverse))
            await sortGate.waitUntilHeld()
            await gate.release()
            await sortGate.release()
            await scan.value
            await sorting?.value
            #expect(session.rows.map(\.name) == ["Nested", "z.txt", "report.txt", "report.txt"])
            #expect(session.rows.suffix(2).map { $0.containingFolder.lastPathComponent } == ["A", "B"])
            await session.endSearch()?.value
            #expect(session.rows.map(\.name) == ["C", "B", "A"])
            #expect(session.selection == [selected])
        }
    }

    @Test func escapingSearchReusesAnInFlightUtilityFolderSortWithoutRestartingIt() async throws {
        try await withFixture { root in
            let (a, b, _) = fixtureDirectories(in: root)
            try Data().write(to: a.appending(path: "match-a.txt"))
            try Data().write(to: b.appending(path: "match-b.txt"))
            let priorities = OSAllocatedUnfairLock(initialState: [TaskPriority]())
            let session = BrowserSession(sortRows: { rows, sort in
                if rows.count == 3, sort == EntrySort(order: .reverse) {
                    priorities.withLock { $0.append(Task.currentPriority) }
                    let deadline = ContinuousClock.now + .seconds(2)
                    while Task.currentPriority < .userInitiated, ContinuousClock.now < deadline, !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(5))
                    }
                    priorities.withLock { $0.append(Task.currentPriority) }
                }
                return rows.sorted(using: sort)
            })
            defer { session.close() }

            func waitForSamples(_ count: Int) async throws -> [TaskPriority] {
                let deadline = ContinuousClock.now + .seconds(3)
                while priorities.withLock({ $0.count }) < count, ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(5))
                }
                return priorities.withLock { $0 }
            }

            await session.visit(root).value
            let selected = try #require(session.rows.first { $0.name == "B" }?.url)
            session.selection = [selected]
            session.beginSearch()
            await session.updateSearch("match")?.value
            #expect(session.rows.map(\.name) == ["match-a.txt", "match-b.txt"])

            await session.applySort(EntrySort(order: .reverse))?.value
            let initial = try await waitForSamples(1)
            try #require(initial == [.utility])
            #expect(session.rows.map(\.name) == ["match-b.txt", "match-a.txt"])

            let pendingFolderSort = try #require(session.endSearch())
            #expect(session.search == nil)
            let observed = try await waitForSamples(2)
            let promoted = try #require(observed.last)
            #expect(promoted >= .userInitiated)
            await pendingFolderSort.value
            #expect(priorities.withLock { $0.count } == 2)
            #expect(session.rows.map(\.name) == ["C", "B", "A"])
            #expect(session.selection == [selected])
        }
    }

    @Test func sizeSortKeepsFoldersFirstNameTiesStableAndSelectionOnTheSameURLs() async throws {
        try await withFixture { root in
            let c = root.appending(path: "C", directoryHint: .isDirectory)
            let one = c.appending(path: "1.txt")
            let two = c.appending(path: "2.txt")
            let three = c.appending(path: "3.txt")
            try FileManager.default.createDirectory(at: c.appending(path: "Nested"), withIntermediateDirectories: false)
            try Data(count: 12).write(to: one)
            try Data(count: 2).write(to: two)
            try Data(count: 2).write(to: three)
            let session = BrowserSession()
            await session.visit(c).value
            session.selection = [one, two]

            await session.applySort(EntrySort(column: .size, order: .forward))?.value
            #expect(session.rows.map(\.name) == ["Nested", "2.txt", "3.txt", "1.txt"])
            #expect(session.rows.first?.size == nil)
            #expect(session.selection == [one, two])

            await session.applySort(EntrySort(column: .size, order: .reverse))?.value
            #expect(session.rows.map(\.name) == ["Nested", "1.txt", "2.txt", "3.txt"])
            #expect(session.selection == [one, two])
        }
    }

    @Test func directoryRowsOmitHiddenFilesAndTreatPackagesAndLinksAsFiles() async throws {
        try await withFixture { root in
            let c = root.appending(path: "C", directoryHint: .isDirectory)
            let package = c.appending(path: "Sample.app", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
            try FileManager.default.createSymbolicLink(
                at: c.appending(path: "Link"),
                withDestinationURL: root.appending(path: "A")
            )
            try Data().write(to: c.appending(path: ".hidden"))
            try Data().write(to: c.appending(path: "File with spaces.txt"))

            let entries = try await DirectoryReader.read(c)
            #expect(Set(entries.map(\.name)) == ["Sample.app", "Link", "File with spaces.txt"])
            #expect(entries.allSatisfy { !$0.isFolder })
        }
    }

    @Test func aLargeDirectorySortShowsTheFirstAndLastFileInBothDirections() async throws {
        try await withFixture { root in
            let a = root.appending(path: "A", directoryHint: .isDirectory)
            for index in 1...10_000 {
                let name = String(format: "%05d.txt", index)
                try Data().write(to: a.appending(path: name))
            }

            let session = BrowserSession()
            await session.visit(a).value
            #expect(session.rows.count == 10_001)
            #expect(session.rows.prefix(2).map(\.name) == ["Nested", "00001.txt"])
            #expect(session.rows.last?.name == "10000.txt")

            await session.applySort(EntrySort(column: .name, order: .reverse))?.value
            #expect(session.rows.prefix(2).map(\.name) == ["Nested", "10000.txt"])
            #expect(session.rows.last?.name == "00001.txt")
        }
    }

    @Test func externalFileChangesAutoRefreshWhilePreservingSortHistoryAndSurvivingSelection() async throws {
        try await withFixture { root in
            let (a, _, c) = fixtureDirectories(in: root)
            let one = c.appending(path: "one.txt")
            let two = c.appending(path: "two.txt")
            let three = c.appending(path: "three.txt")
            try Data("a".utf8).write(to: one)
            try Data("b".utf8).write(to: two)
            try Data("c".utf8).write(to: three)

            let session = BrowserSession()
            defer { session.close() }
            await session.visit(a).value
            await session.visit(c).value
            await session.applySort(EntrySort(order: .reverse))?.value
            let oneURL = try #require(session.rows.first { $0.name == "one.txt" }?.url)
            let twoURL = try #require(session.rows.first { $0.name == "two.txt" }?.url)
            session.selection = [oneURL, twoURL]
            #expect(session.canGoBack)

            let four = c.appending(path: "four.txt")
            try Data("d".utf8).write(to: four)
            try await waitUntil {
                session.rows.map(\.name) == ["two.txt", "three.txt", "one.txt", "four.txt"]
            }
            #expect(session.selection == [oneURL, twoURL])
            #expect(session.canGoBack)

            let updatedBytes = Data(repeating: 7, count: 64)
            let updatedDate = Date(timeIntervalSince1970: 1_700_000_000)
            try updatedBytes.write(to: one)
            try FileManager.default.setAttributes([.modificationDate: updatedDate], ofItemAtPath: one.path)
            try await waitUntil {
                guard let entry = session.rows.first(where: { $0.name == "one.txt" }) else { return false }
                return entry.size == updatedBytes.count && entry.modified == updatedDate
            }
            #expect(session.selection == [oneURL, twoURL])

            let five = c.appending(path: "five.txt")
            try FileManager.default.moveItem(at: three, to: five)
            try await waitUntil {
                session.rows.map(\.name) == ["two.txt", "one.txt", "four.txt", "five.txt"]
            }
            #expect(session.selection == [oneURL, twoURL])

            try FileManager.default.removeItem(at: two)
            try await waitUntil {
                session.rows.map(\.name) == ["one.txt", "four.txt", "five.txt"]
            }
            #expect(session.selection == [oneURL])
            #expect(session.canGoBack)
        }
    }

    @Test func burstOfExternalWritesProducesBoundedReloadsAndCoalescesInFlightRefreshes() async throws {
        try await withFixture { root in
            let (_, b, c) = fixtureDirectories(in: root)
            let burstReads = OSAllocatedUnfairLock(initialState: 0)
            let burstSession = BrowserSession { url in
                if url.standardizedFileURL == b.standardizedFileURL {
                    burstReads.withLock { $0 += 1 }
                }
                return try await DirectoryReader.read(url)
            }
            defer { burstSession.close() }
            await burstSession.visit(b).value
            burstReads.withLock { $0 = 0 }

            for index in 1...30 {
                let name = String(format: "%02d.txt", index)
                try Data().write(to: b.appending(path: name))
            }
            try await waitUntil { burstSession.rows.count == 30 }
            let totalBurstReads = burstReads.withLock { $0 }
            #expect(totalBurstReads >= 1)
            #expect(totalBurstReads <= 5)

            let gate = AsyncValueGate<[FileEntry]>()
            let coalesceReads = OSAllocatedUnfairLock(initialState: 0)
            let coalesceSession = BrowserSession { url in
                let count = coalesceReads.withLock { value -> Int in
                    value += 1
                    return value
                }
                let entries = try await DirectoryReader.read(url)
                if count == 2 { return await gate.hold(entries) }
                return entries
            }
            defer { coalesceSession.close() }
            await coalesceSession.visit(c).value
            #expect(coalesceReads.withLock { $0 } == 1)

            coalesceSession.refreshCurrentFolder()
            await gate.waitUntilHeld()
            for _ in 0..<5 {
                coalesceSession.refreshCurrentFolder()
            }
            try Data().write(to: c.appending(path: "after.txt"))
            await gate.release()
            try await waitUntil { coalesceSession.rows.map(\.name) == ["after.txt"] }
            #expect(coalesceReads.withLock { $0 } <= 3)
        }
    }

    @Test func externalChangesDeferDuringInlineRenameAndApplyWhenRenameEnds() async throws {
        try await withFixture { root in
            let (_, b, _) = fixtureDirectories(in: root)
            let report = b.appending(path: "report.txt")
            try Data("report".utf8).write(to: report)

            let session = BrowserSession()
            let witness = BrowserSession()
            defer {
                session.close()
                witness.close()
            }
            await session.visit(b).value
            await witness.visit(b).value

            session.beginRename()
            let cancelledDraft = try #require(session.renameDraft)
            cancelledDraft.edit("draft.txt")

            try Data().write(to: b.appending(path: "external.txt"))
            try await waitUntil { witness.rows.map(\.name) == ["external.txt", "report.txt"] }
            #expect(session.renameDraft === cancelledDraft)
            #expect(session.renameDraft?.text == "draft.txt")
            #expect(session.rows.map(\.name) == ["report.txt"])

            session.cancelRename()
            try await waitUntil { session.rows.map(\.name) == ["external.txt", "report.txt"] }
            #expect(session.renameDraft == nil)

            let reportURL = try #require(session.rows.first { $0.name == "report.txt" }?.url)
            session.selection = [reportURL]
            session.beginRename()
            let submittedDraft = try #require(session.renameDraft)
            submittedDraft.edit("renamed.txt")

            try Data().write(to: b.appending(path: "external-two.txt"))
            try await waitUntil { witness.rows.map(\.name) == ["external-two.txt", "external.txt", "report.txt"] }
            #expect(session.renameDraft === submittedDraft)
            #expect(session.renameDraft?.text == "renamed.txt")

            await session.submitRename(submittedDraft)?.value
            try await waitUntil {
                session.rows.map(\.name) == ["external-two.txt", "external.txt", "renamed.txt"]
            }
            #expect(session.renameDraft == nil)
            #expect(session.selectedEntry?.name == "renamed.txt")
        }
    }

    @Test func externalChangesDuringSearchDoNotDisturbResultsAndApplyOnSearchExit() async throws {
        try await withFixture { root in
            let session = BrowserSession()
            let witness = BrowserSession()
            defer {
                session.close()
                witness.close()
            }
            await session.visit(root).value
            await witness.visit(root).value

            session.beginSearch()
            await session.updateSearch("Nested")?.value
            #expect(session.rows.map(\.name) == ["Nested"])

            try Data().write(to: root.appending(path: "added.txt"))
            try await waitUntil { witness.rows.contains { $0.name == "added.txt" } }
            #expect(session.search != nil)
            #expect(session.rows.map(\.name) == ["Nested"])

            await session.endSearch()?.value
            try await waitUntil { session.rows.contains { $0.name == "added.txt" } }
            #expect(session.search == nil)
        }
    }

    @Test func navigatingAwayAndClosingTabsStopUpdatesAndDiscardStaleReloads() async throws {
        try await withFixture { root in
            let (a, b, _) = fixtureDirectories(in: root)
            try Data().write(to: b.appending(path: "stay.txt"))
            let gate = AsyncValueGate<[FileEntry]>()
            let aReads = OSAllocatedUnfairLock(initialState: 0)
            let session = BrowserSession { url in
                let isA = url.standardizedFileURL == a.standardizedFileURL
                let count = isA ? aReads.withLock { value -> Int in
                    value += 1
                    return value
                } : 0
                let entries = try await DirectoryReader.read(url)
                if isA && count == 2 { return await gate.hold(entries) }
                return entries
            }
            let witness = BrowserSession()
            defer {
                session.close()
                witness.close()
            }

            await session.visit(a).value
            await witness.visit(a).value
            #expect(aReads.withLock { $0 } == 1)

            try Data().write(to: a.appending(path: "late.txt"))
            await gate.waitUntilHeld()

            await session.visit(b).value
            #expect(session.directory == b.standardizedFileURL)
            #expect(session.rows.map(\.name) == ["stay.txt"])

            await gate.release()
            await Task.yield()
            #expect(session.directory == b.standardizedFileURL)
            #expect(session.rows.map(\.name) == ["stay.txt"])

            let readsAfterLeaving = aReads.withLock { $0 }
            try Data().write(to: a.appending(path: "after-leave.txt"))
            try await waitUntil { witness.rows.contains { $0.name == "after-leave.txt" } }
            #expect(aReads.withLock { $0 } == readsAfterLeaving)

            let closedTabReads = OSAllocatedUnfairLock(initialState: 0)
            let unrelatedTabReads = OSAllocatedUnfairLock(initialState: 0)
            var tabIndex = 0
            let tabs = BrowserTabs {
                defer { tabIndex += 1 }
                switch tabIndex {
                case 1:
                    return BrowserSession { url in
                        closedTabReads.withLock { $0 += 1 }
                        return try await DirectoryReader.read(url)
                    }
                case 2:
                    return BrowserSession { url in
                        unrelatedTabReads.withLock { $0 += 1 }
                        return try await DirectoryReader.read(url)
                    }
                default:
                    return BrowserSession()
                }
            }
            defer { tabs.closeAll() }
            let activeA = tabs.active
            await activeA.visit(a).value
            await tabs.open(at: a).value
            let secondA = tabs.active
            await tabs.open(at: a).value
            let tabB = tabs.active
            await tabB.visit(b).value
            let bSentinel = b.appending(path: "ready.txt")
            try Data().write(to: bSentinel)
            try await waitUntil { tabB.rows.contains { $0.name == "ready.txt" } }
            unrelatedTabReads.withLock { $0 = 0 }

            try Data().write(to: a.appending(path: "shared.txt"))
            try await waitUntil {
                activeA.rows.contains { $0.name == "shared.txt" }
                    && secondA.rows.contains { $0.name == "shared.txt" }
            }
            #expect(unrelatedTabReads.withLock { $0 } == 0)
            #expect(tabB.rows.map(\.name) == ["ready.txt", "stay.txt"])

            #expect(tabs.close(secondA))
            let readsBeforeCloseWrite = closedTabReads.withLock { $0 }
            try Data().write(to: a.appending(path: "after-close.txt"))
            try await waitUntil { activeA.rows.contains { $0.name == "after-close.txt" } }
            #expect(closedTabReads.withLock { $0 } == readsBeforeCloseWrite)
            #expect(!secondA.rows.contains { $0.name == "after-close.txt" })
        }
    }

    @Test func deepNestedExternalChangesDoNotReloadParentFolder() async throws {
        try await withFixture { root in
            let nested = root.appending(path: "A/Nested", directoryHint: .isDirectory)
            let rootReads = OSAllocatedUnfairLock(initialState: 0)
            let session = BrowserSession { url in
                if url.standardizedFileURL == root.standardizedFileURL {
                    rootReads.withLock { $0 += 1 }
                }
                return try await DirectoryReader.read(url)
            }
            let witness = BrowserSession()
            defer {
                session.close()
                witness.close()
            }
            await session.visit(root).value
            await witness.visit(nested).value
            try Data().write(to: root.appending(path: "ready.txt"))
            try await waitUntil { session.rows.contains { $0.name == "ready.txt" } }
            let readsBeforeDeepWrite = rootReads.withLock { $0 }

            try Data().write(to: nested.appending(path: "deep.txt"))
            try await waitUntil { witness.rows.map(\.name) == ["deep.txt"] }
            #expect(rootReads.withLock { $0 } == readsBeforeDeepWrite)
        }
    }

    @Test func externalWritesBetweenEnumerationAndNavigationCompletionTriggerReloadAndRespectCancellation() async throws {
        try await withFixture { root in
            let (a, b, c) = fixtureDirectories(in: root)
            try Data("initial".utf8).write(to: b.appending(path: "initial.txt"))
            try Data("stay".utf8).write(to: c.appending(path: "stay.txt"))

            let firstReadGate = AsyncValueGate<[FileEntry]>()
            let bReads = OSAllocatedUnfairLock(initialState: 0)
            let session = BrowserSession { url in
                let isB = url.standardizedFileURL == b.standardizedFileURL
                let count = isB ? bReads.withLock { value -> Int in
                    value += 1
                    return value
                } : 0
                let entries = try await DirectoryReader.read(url)
                if isB && count == 1 { return await firstReadGate.hold(entries) }
                return entries
            }
            defer { session.close() }

            let navigation = session.visit(b)
            await firstReadGate.waitUntilHeld()
            try Data("late".utf8).write(to: b.appending(path: "during-load.txt"))
            await firstReadGate.release()
            await navigation.value

            try await waitUntil {
                session.rows.map(\.name) == ["during-load.txt", "initial.txt"]
            }
            #expect(bReads.withLock { $0 } >= 2)

            let cancelledReadGate = AsyncValueGate<[FileEntry]>()
            let aReads = OSAllocatedUnfairLock(initialState: 0)
            let cancelledSession = BrowserSession { url in
                let isA = url.standardizedFileURL == a.standardizedFileURL
                let count = isA ? aReads.withLock { value -> Int in
                    value += 1
                    return value
                } : 0
                let entries = try await DirectoryReader.read(url)
                if isA && count == 1 { return await cancelledReadGate.hold(entries) }
                return entries
            }
            let witness = BrowserSession()
            defer {
                cancelledSession.close()
                witness.close()
            }

            await witness.visit(a).value
            let staleNavigation = cancelledSession.visit(a)
            await cancelledReadGate.waitUntilHeld()
            try Data("ignored".utf8).write(to: a.appending(path: "during-cancelled-load.txt"))

            await cancelledSession.visit(c).value
            await cancelledReadGate.release()
            await staleNavigation.value
            #expect(cancelledSession.directory == c.standardizedFileURL)
            #expect(cancelledSession.rows.map(\.name) == ["stay.txt"])

            try Data("after".utf8).write(to: a.appending(path: "after-cancelled-load.txt"))
            try await waitUntil { witness.rows.contains { $0.name == "after-cancelled-load.txt" } }
            #expect(aReads.withLock { $0 } == 1)
            #expect(cancelledSession.directory == c.standardizedFileURL)
            #expect(cancelledSession.rows.map(\.name) == ["stay.txt"])
        }
    }

    @Test func folderWatcherSetsUpOffMainWithoutMissingWritesOrLeakingCancelledWatchers() async throws {
        try await withFixture { root in
            let (_, b, c) = fixtureDirectories(in: root)
            let resolveStarted = OSAllocatedUnfairLock(initialState: false)
            let allowResolve = DispatchSemaphore(value: 0)
            let resolvedOnMainThread = OSAllocatedUnfairLock<Bool?>(initialState: nil)
            let observedChanges = OSAllocatedUnfairLock(initialState: 0)

            let watcher = FolderWatcher(
                directory: b,
                latency: 0.05,
                resolvePath: { url in
                    resolvedOnMainThread.withLock { $0 = Thread.isMainThread }
                    resolveStarted.withLock { $0 = true }
                    allowResolve.wait()
                    return FolderWatcher.canonicalPath(for: url)
                }
            ) {
                observedChanges.withLock { $0 += 1 }
            }
            defer { watcher.cancel() }

            try await waitUntil { resolveStarted.withLock { $0 } }
            #expect(resolvedOnMainThread.withLock { $0 } == false)

            try Data("early".utf8).write(to: b.appending(path: "written-during-setup.txt"))
            allowResolve.signal()

            try await waitUntil { observedChanges.withLock { $0 } >= 1 }

            let cancelledResolveStarted = OSAllocatedUnfairLock(initialState: false)
            let allowCancelledResolve = DispatchSemaphore(value: 0)
            let cancelledChanges = OSAllocatedUnfairLock(initialState: 0)

            let cancelledWatcher = FolderWatcher(
                directory: c,
                latency: 0.05,
                resolvePath: { url in
                    cancelledResolveStarted.withLock { $0 = true }
                    allowCancelledResolve.wait()
                    return FolderWatcher.canonicalPath(for: url)
                }
            ) {
                cancelledChanges.withLock { $0 += 1 }
            }

            try await waitUntil { cancelledResolveStarted.withLock { $0 } }
            cancelledWatcher.cancel()
            allowCancelledResolve.signal()

            let witness = BrowserSession()
            defer { witness.close() }
            await witness.visit(c).value
            try Data("after".utf8).write(to: c.appending(path: "after-cancel.txt"))
            try await waitUntil { witness.rows.contains { $0.name == "after-cancel.txt" } }
            #expect(cancelledChanges.withLock { $0 } == 0)
        }
    }

    @Test func sustainedExternalWritesDoNotStarveNavigationAndPreserveInternalOperationReloads() async throws {
        try await withFixture { root in
            let (a, b, _) = fixtureDirectories(in: root)
            try Data("initial".utf8).write(to: b.appending(path: "initial.txt"))

            let reads = OSAllocatedUnfairLock(initialState: 0)
            let session = BrowserSession { url in
                let rows = try await DirectoryReader.read(url)
                reads.withLock { $0 += 1 }
                try await Task.sleep(for: .milliseconds(250))
                return rows
            }
            defer { session.close() }

            let navigation = session.visit(b)
            try await waitUntil { reads.withLock { $0 } > 0 }
            var publishedDuringWrites = false
            for index in 1...25 {
                try Data([UInt8(index)]).write(to: b.appending(path: "download.tmp"))
                if session.directory == b.standardizedFileURL {
                    publishedDuringWrites = true
                }
                try await Task.sleep(for: .milliseconds(40))
            }
            try Data("done".utf8).write(to: b.appending(path: "final.txt"))

            #expect(publishedDuringWrites)
            await navigation.value
            #expect(session.directory == b.standardizedFileURL)
            try await waitUntil {
                session.rows.map(\.name) == ["download.tmp", "final.txt", "initial.txt"]
            }
            #expect(reads.withLock { $0 } < 15)

            let internalGate = AsyncValueGate<[FileEntry]>()
            let aReads = OSAllocatedUnfairLock(initialState: 0)
            let navigatingSession = BrowserSession { url in
                let isA = url.standardizedFileURL == a.standardizedFileURL
                let count = isA ? aReads.withLock { value -> Int in
                    value += 1
                    return value
                } : 0
                let rows = try await DirectoryReader.read(url)
                if isA && count == 1 { return await internalGate.hold(rows) }
                return rows
            }
            let editorSession = BrowserSession()
            defer {
                navigatingSession.close()
                editorSession.close()
            }
            await editorSession.visit(a).value
            let gatedNavigation = navigatingSession.visit(a)
            await internalGate.waitUntilHeld()
            await editorSession.createNewFolder()?.value
            await internalGate.release()
            await gatedNavigation.value
            #expect(navigatingSession.directory == a.standardizedFileURL)
            #expect(navigatingSession.rows.contains { $0.name == "New folder" })
            #expect(aReads.withLock { $0 } >= 2)
        }
    }

    @Test func cancellingSlowNavigationAfterDeferredSearchWriteFlushesRefreshWithoutExtraReadsOnReplaceOrClose() async throws {
        try await withFixture { root in
            let (_, b, c) = fixtureDirectories(in: root)
            let witness = BrowserSession()
            defer { witness.close() }
            await witness.visit(root).value

            let cancelGate = AsyncValueGate<[FileEntry]>()
            let cancelSession = BrowserSession { url in
                let rows = try await DirectoryReader.read(url)
                if url.standardizedFileURL == b.standardizedFileURL { return await cancelGate.hold(rows) }
                return rows
            }
            defer { cancelSession.close() }
            await cancelSession.visit(root).value
            cancelSession.beginSearch()
            await cancelSession.updateSearch("Nested")?.value
            try Data("added".utf8).write(to: root.appending(path: "added.txt"))
            try await waitUntil { witness.rows.contains { $0.name == "added.txt" } }
            try await Task.sleep(for: .milliseconds(300))

            let slowRequest = cancelSession.visit(path: b.path)
            await cancelGate.waitUntilHeld()
            cancelSession.cancelNavigation()
            await cancelGate.release()
            await slowRequest?.value
            #expect(cancelSession.search == nil)
            #expect(cancelSession.directory == root.standardizedFileURL)
            try await waitUntil { cancelSession.rows.contains { $0.name == "added.txt" } }

            let replaceGate = AsyncValueGate<[FileEntry]>()
            let replaceRootReads = OSAllocatedUnfairLock(initialState: 0)
            let replaceSession = BrowserSession { url in
                if url.standardizedFileURL == root.standardizedFileURL {
                    replaceRootReads.withLock { $0 += 1 }
                }
                let rows = try await DirectoryReader.read(url)
                if url.standardizedFileURL == b.standardizedFileURL { return await replaceGate.hold(rows) }
                return rows
            }
            defer { replaceSession.close() }
            await replaceSession.visit(root).value
            replaceSession.beginSearch()
            await replaceSession.updateSearch("Nested")?.value
            try Data("replace".utf8).write(to: root.appending(path: "added-replace.txt"))
            try await waitUntil { witness.rows.contains { $0.name == "added-replace.txt" } }
            try await Task.sleep(for: .milliseconds(300))
            let readsBeforeReplace = replaceRootReads.withLock { $0 }

            let replacedRequest = replaceSession.visit(path: b.path)
            await replaceGate.waitUntilHeld()
            await replaceSession.visit(c).value
            await replaceGate.release()
            await replacedRequest?.value
            try await Task.sleep(for: .milliseconds(250))
            #expect(replaceSession.directory == c.standardizedFileURL)
            #expect(replaceRootReads.withLock { $0 } == readsBeforeReplace)

            let closeGate = AsyncValueGate<[FileEntry]>()
            let closeRootReads = OSAllocatedUnfairLock(initialState: 0)
            let closeSession = BrowserSession { url in
                if url.standardizedFileURL == root.standardizedFileURL {
                    closeRootReads.withLock { $0 += 1 }
                }
                let rows = try await DirectoryReader.read(url)
                if url.standardizedFileURL == b.standardizedFileURL { return await closeGate.hold(rows) }
                return rows
            }
            await closeSession.visit(root).value
            closeSession.beginSearch()
            await closeSession.updateSearch("Nested")?.value
            try Data("close".utf8).write(to: root.appending(path: "added-close.txt"))
            try await waitUntil { witness.rows.contains { $0.name == "added-close.txt" } }
            try await Task.sleep(for: .milliseconds(300))
            let readsBeforeClose = closeRootReads.withLock { $0 }

            let closingRequest = closeSession.visit(path: b.path)
            await closeGate.waitUntilHeld()
            closeSession.close()
            await closeGate.release()
            await closingRequest?.value
            try await Task.sleep(for: .milliseconds(250))
            #expect(closeRootReads.withLock { $0 } == readsBeforeClose)
        }
    }

    @Test func selectionChangesDoNotInvalidateDirectoryRowsOrSearchObservers() async throws {
        try await withFixture { root in
            let folder = root.appending(path: "C", directoryHint: .isDirectory)
            try Data("a".utf8).write(to: folder.appending(path: "alpha.txt"))
            try Data("b".utf8).write(to: folder.appending(path: "beta.txt"))
            try Data("c".utf8).write(to: folder.appending(path: "gamma.txt"))

            let session = BrowserSession()
            defer { session.close() }
            await session.visit(folder).value
            let urls = session.rows.map(\.url)
            try #require(urls.count == 3)

            let nonSelectionInvalidations = OSAllocatedUnfairLock(initialState: 0)
            let selectionInvalidations = OSAllocatedUnfairLock(initialState: 0)
            for next in [[urls[1]], [urls[0], urls[2]], [], [urls[2]]] as [Set<URL>] {
                withObservationTracking {
                    _ = session.directory
                    _ = session.rows
                    _ = session.search != nil
                    _ = session.canPerform(.back, on: CommandTargets(entries: []))
                } onChange: {
                    nonSelectionInvalidations.withLock { $0 += 1 }
                }
                withObservationTracking {
                    _ = session.selection
                    _ = session.selectedEntry
                } onChange: {
                    selectionInvalidations.withLock { $0 += 1 }
                }
                session.selection = next
            }
            #expect(nonSelectionInvalidations.withLock { $0 } == 0)
            #expect(selectionInvalidations.withLock { $0 } == 4)

            session.beginSearch()
            await session.updateSearch("txt")?.value
            let searchURLs = session.rows.map(\.url)
            try #require(searchURLs.count == 3)

            let searchNonSelectionInvalidations = OSAllocatedUnfairLock(initialState: 0)
            for next in [[searchURLs[0]], [searchURLs[1], searchURLs[2]], []] as [Set<URL>] {
                withObservationTracking {
                    _ = session.directory
                    _ = session.rows
                    _ = session.search != nil
                } onChange: {
                    searchNonSelectionInvalidations.withLock { $0 += 1 }
                }
                session.selection = next
            }
            #expect(searchNonSelectionInvalidations.withLock { $0 } == 0)
            #expect(!ExplorerAction.back.usesTargets)
            #expect(!ExplorerAction.newFolder.usesTargets)
            #expect(ExplorerAction.rename.usesTargets)
            #expect(ExplorerAction.trash.usesTargets)
        }
    }

    @Test func detailsColumnAutoFitDeduplicatesIdenticalLabelsWithoutMissingOffscreenValues() throws {
        let root = URL(filePath: "/tmp/autofit-fixture", directoryHint: .isDirectory)
        let commonFolder = root.appending(path: "Short", directoryHint: .isDirectory)
        let deepFolder = root.appending(path: "Very/Deeply/Nested/Containing/Directory", directoryHint: .isDirectory)
        let baseDate = Date(timeIntervalSinceReferenceDate: 700_000_000)
        let laterDate = Date(timeIntervalSinceReferenceDate: 700_086_400)

        var rows: [FileEntry] = []
        for index in 0..<199 {
            rows.append(FileEntry(
                url: commonFolder.appending(path: "shared.txt"),
                name: "shared.txt",
                isFolder: false,
                isRegularFile: true,
                kind: "Plain Text",
                size: 1_024,
                modified: baseDate.addingTimeInterval(Double(index % 40) * 0.5)
            ))
        }
        rows.append(FileEntry(
            url: deepFolder.appending(path: "an-offscreen-significantly-wider-filename.txt"),
            name: "an-offscreen-significantly-wider-filename.txt",
            isFolder: false,
            isRegularFile: true,
            kind: "Portable Document Format Document",
            size: 987_654_321,
            modified: laterDate
        ))

        func measureCase(index: Int, columnCount: Int, isSearch: Bool) throws -> (width: CGFloat, calls: Int) {
            var calls = 0
            let width = try #require(DetailsTable.fittedColumnWidth(
                index,
                columnCount: columnCount,
                rows: rows,
                isSearch: isSearch,
                root: root,
                size: .standard,
                compact: false,
                measure: { text in
                    calls += 1
                    return CGFloat(text.count) * 7
                }
            ))
            return (width, calls)
        }

        let searchName = try measureCase(index: 0, columnCount: 5, isSearch: true)
        #expect(searchName.calls == 2)
        #expect(searchName.width == ceil(CGFloat("an-offscreen-significantly-wider-filename.txt".count) * 7 + DetailsSize.standard.iconSize + 6 + 16))

        let folderName = try measureCase(index: 0, columnCount: 4, isSearch: false)
        #expect(folderName.width == searchName.width)

        let containing = try measureCase(index: 1, columnCount: 5, isSearch: true)
        #expect(containing.calls == 2)
        let expectedContaining = "autofit-fixture › Very › Deeply › Nested › Containing › Directory"
        #expect(containing.width == ceil(CGFloat(expectedContaining.count) * 7 + 16))

        let modified = try measureCase(index: 1, columnCount: 4, isSearch: false)
        #expect(modified.calls <= 3)

        let type = try measureCase(index: 2, columnCount: 4, isSearch: false)
        #expect(type.calls == 2)
        #expect(type.width == ceil(CGFloat("Portable Document Format Document".count) * 7 + 16))

        let size = try measureCase(index: 3, columnCount: 4, isSearch: false)
        #expect(size.calls == 2)
        let expectedSize = Int64(987_654_321).formatted(.byteCount(style: .file))
        #expect(size.width == ceil(CGFloat(expectedSize.count) * 7 + 16))
    }

    @Test func refreshComparisonDistinguishesUnchangedMetadataEditAndMembershipChangeWhilePreservingRenameAndMetadataGuards() async throws {
        try await withFixture { root in
            let folder = root.appending(path: "C", directoryHint: .isDirectory)
            let alphaURL = folder.appending(path: "alpha.txt")
            let betaURL = folder.appending(path: "beta.txt")
            try Data("hello".utf8).write(to: alphaURL)
            try Data("world".utf8).write(to: betaURL)

            let session = BrowserSession()
            defer { session.close() }
            await session.visit(folder).value
            let alpha = try #require(session.rows.first { $0.name == "alpha.txt" })
            session.selection = [alpha.url]

            let folderGenBeforeUnchanged = session.folderMetadataGeneration
            let metaGenBeforeUnchanged = session.metadataGeneration
            session.refreshCurrentFolder()
            try await waitUntil { session.metadataGeneration > metaGenBeforeUnchanged }
            #expect(session.folderMetadataGeneration > folderGenBeforeUnchanged)
            #expect(session.selection == [alpha.url])

            let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
            try FileManager.default.setAttributes([.modificationDate: fixedDate], ofItemAtPath: folder.path)
            let syncGen = session.metadataGeneration
            session.refreshCurrentFolder()
            try await waitUntil { session.metadataGeneration > syncGen }

            let folderGenBeforeEdit = session.folderMetadataGeneration
            try Data("hello updated".utf8).write(to: alphaURL)
            try await waitUntil { session.rows.first { $0.name == "alpha.txt" }?.size == 13 }
            #expect(session.selection == [alpha.url])
            #expect(session.folderMetadataGeneration == folderGenBeforeEdit)

            session.beginRename()
            let draft = try #require(session.renameDraft)
            try Data("gamma".utf8).write(to: folder.appending(path: "gamma.txt"))
            try await Task.sleep(for: .milliseconds(300))
            #expect(session.renameDraft === draft)
            #expect(!session.rows.contains { $0.name == "gamma.txt" })

            let folderGenBeforeCancel = session.folderMetadataGeneration
            session.cancelRename()
            try await waitUntil {
                session.rows.contains { $0.name == "gamma.txt" }
                    && session.folderMetadataGeneration > folderGenBeforeCancel
            }
            #expect(session.selection == [alpha.url])
        }
    }

    @Test func creatingNewFolderSelectsItAndStartsInlineRenameWithWholeDefaultName() async throws {
        try await withFixture { root in
            let directory = root.appending(path: "C", directoryHint: .isDirectory)
            let session = BrowserSession()
            defer { session.close() }
            await session.visit(directory).value

            let firstTask = try #require(session.createNewFolder())
            await firstTask.value

            let firstDraft = try #require(session.renameDraft)
            #expect(firstDraft.text == "New folder")
            #expect(firstDraft.initialSelection == NSRange(location: 0, length: "New folder".utf16.count))
            #expect(firstDraft.commitsOnFocusLoss)
            #expect(session.selectedEntry?.url == firstDraft.source)
            #expect(session.selection == [firstDraft.source])
            #expect(!session.canPerform(.newFolder, on: session.commandTargets))
            #expect(try firstDraft.source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)

            firstDraft.edit("Discard")
            session.cancelRename()
            #expect(session.renameDraft == nil)
            #expect(session.selectedEntry?.name == "New folder")
            #expect(session.canPerform(.newFolder, on: session.commandTargets))
            #expect(FileManager.default.fileExists(atPath: directory.appending(path: "New folder").path))
            #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "Discard").path))

            let secondTask = try #require(session.createNewFolder())
            await secondTask.value
            let secondDraft = try #require(session.renameDraft)
            #expect(secondDraft.text == "New folder (2)")
            #expect(secondDraft.initialSelection == NSRange(location: 0, length: "New folder (2)".utf16.count))
            #expect(secondDraft.commitsOnFocusLoss)
            #expect(session.selectedEntry?.url == secondDraft.source)

            await session.submitRename(secondDraft)?.value
            #expect(session.renameDraft == nil)
            #expect(session.selectedEntry?.name == "New folder (2)")
            #expect(FileManager.default.fileExists(atPath: directory.appending(path: "New folder (2)").path))

            let thirdTask = try #require(session.createNewFolder())
            await thirdTask.value
            let thirdDraft = try #require(session.renameDraft)
            #expect(thirdDraft.text == "New folder (3)")
            thirdDraft.edit("Project.v1")
            await session.submitRename(thirdDraft)?.value
            #expect(session.renameDraft == nil)
            #expect(session.selectedEntry?.name == "Project.v1")
            #expect(Set(session.rows.map(\.name)) == ["New folder", "New folder (2)", "Project.v1"])
        }
    }

    @Test func newFolderInlineRenamePreservesValidationAndConflictProtection() async throws {
        try await withFixture { root in
            let directory = root.appending(path: "C", directoryHint: .isDirectory)
            let existing = directory.appending(path: "existing.txt")
            let bytes = Data("keep me".utf8)
            try bytes.write(to: existing)
            let session = BrowserSession()
            defer { session.close() }
            await session.visit(directory).value

            await session.createNewFolder()?.value
            let draft = try #require(session.renameDraft)

            for (name, expected) in [("", FileNameFailure.emptyName), ("bad/name", .invalidCharacter), (".", .reservedName), ("..", .reservedName)] {
                draft.edit(name)
                #expect(session.submitRename(draft) == nil)
                #expect(draft.failure == expected)
                #expect(session.renameDraft === draft)
                session.dismissRenameFailure(draft, id: draft.failureID)
                #expect(draft.failure == nil)
            }

            draft.edit("existing.txt")
            await session.submitRename(draft)?.value
            #expect(draft.failure == .nameCollision)
            #expect(session.renameDraft === draft)
            #expect(try Data(contentsOf: existing) == bytes)
            #expect(FileManager.default.fileExists(atPath: directory.appending(path: "New folder").path))

            session.dismissRenameFailure(draft, id: draft.failureID)
            draft.edit("Corrected")
            await session.submitRename(draft)?.value
            #expect(session.renameDraft == nil)
            #expect(session.selectedEntry?.name == "Corrected")
            #expect(try Data(contentsOf: existing) == bytes)
            #expect(FileManager.default.fileExists(atPath: directory.appending(path: "Corrected").path))
            #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "New folder").path))
        }
    }

    @Test func newFolderGuardsMissingDirectoryActiveRenameAndPendingCreation() async throws {
        try await withFixture { root in
            let directory = root.appending(path: "C", directoryHint: .isDirectory)
            try Data("note".utf8).write(to: directory.appending(path: "note.txt"))
            let session = BrowserSession()
            defer { session.close() }

            #expect(!session.canPerform(.newFolder, on: session.commandTargets))
            #expect(session.createNewFolder() == nil)

            await session.visit(directory).value
            session.beginRename()
            #expect(session.renameDraft != nil)
            #expect(session.renameDraft?.commitsOnFocusLoss == false)
            #expect(!session.canPerform(.newFolder, on: session.commandTargets))
            #expect(session.createNewFolder() == nil)
            session.cancelRename()

            let gate = AsyncValueGate<Result<URL, FileNameFailure>>()
            let creation = try #require(session.createNewFolder { target in
                let result = await FileOperations.createNewFolder(in: target)
                return await gate.hold(result)
            })
            await gate.waitUntilHeld()
            #expect(session.isCreatingFolder)
            #expect(!session.canPerform(.newFolder, on: session.commandTargets))
            #expect(session.createNewFolder() == nil)

            await gate.release()
            await creation.value
            #expect(!session.isCreatingFolder)
            #expect(session.renameDraft?.text == "New folder")
            #expect(session.selectedEntry?.name == "New folder")
        }
    }

    @Test func staleNavigationOrCloseDuringNewFolderCreationDoesNotHijackSession() async throws {
        try await withFixture { root in
            let (a, b, _) = fixtureDirectories(in: root)
            try Data("b".utf8).write(to: b.appending(path: "stay.txt"))

            let sibling = BrowserSession()
            let session = BrowserSession()
            defer {
                sibling.close()
                session.close()
            }
            await sibling.visit(a).value
            await session.visit(a).value
            let siblingSelection = sibling.selection

            let navGate = AsyncValueGate<Result<URL, FileNameFailure>>()
            let navCreation = try #require(session.createNewFolder { target in
                let result = await FileOperations.createNewFolder(in: target)
                return await navGate.hold(result)
            })
            await navGate.waitUntilHeld()
            await session.visit(b).value
            #expect(!session.isCreatingFolder)
            await navGate.release()
            await navCreation.value

            #expect(session.directory == b.standardizedFileURL)
            #expect(session.renameDraft == nil)
            #expect(session.selectedEntry?.name == "stay.txt")
            #expect(session.operationFailures.isEmpty)
            #expect(sibling.rows.contains { $0.name == "New folder" })
            #expect(sibling.selection == siblingSelection)
            #expect(sibling.renameDraft == nil)

            let closing = BrowserSession()
            await closing.visit(a).value
            let closeGate = AsyncValueGate<Result<URL, FileNameFailure>>()
            let closeCreation = try #require(closing.createNewFolder { target in
                let result = await FileOperations.createNewFolder(in: target)
                return await closeGate.hold(result)
            })
            await closeGate.waitUntilHeld()
            closing.close()
            await closeGate.release()
            await closeCreation.value

            #expect(closing.renameDraft == nil)
            #expect(closing.operationFailures.isEmpty)
            #expect(sibling.rows.contains { $0.name == "New folder (2)" })
        }
    }

    @Test func newFolderCreationFailureReportsErrorAndDropsStaleFailureAfterNavigation() async throws {
        try await withFixture { root in
            let (a, b, _) = fixtureDirectories(in: root)
            let session = BrowserSession()
            defer { session.close() }
            await session.visit(a).value

            let denied = FileNameFailure.filesystem("Permission denied.")
            let failing = try #require(session.createNewFolder { _ in .failure(denied) })
            await failing.value
            #expect(!session.isCreatingFolder)
            #expect(session.renameDraft == nil)
            #expect(session.operationFailures.count == 1)
            #expect(session.operationFailures.first?.source == a.standardizedFileURL)
            #expect(session.operationFailures.first?.kind == .createFolder(name: "New folder", reason: denied))

            session.dismissOperationFailures(Set(session.operationFailures.map(\.id)))
            let gate = AsyncValueGate<Result<URL, FileNameFailure>>()
            let stale = try #require(session.createNewFolder { _ in
                await gate.hold(.failure(denied))
            })
            await gate.waitUntilHeld()
            await session.visit(b).value
            await gate.release()
            await stale.value
            #expect(session.operationFailures.isEmpty)
            #expect(session.renameDraft == nil)
        }
    }

    @Test func creatingNewFolderDuringSearchExitsSearchAndStartsInlineRename() async throws {
        try await withFixture { root in
            let session = BrowserSession()
            defer { session.close() }
            await session.visit(root).value
            session.beginSearch()
            await session.updateSearch("Nested")?.value
            #expect(session.search != nil)

            let creation = try #require(session.createNewFolder())
            await creation.value

            #expect(session.search == nil)
            #expect(session.selectedEntry?.name == "New folder")
            #expect(session.renameDraft?.text == "New folder")
            #expect(session.renameDraft?.commitsOnFocusLoss == true)
        }
    }

    private func fixtureDirectories(in root: URL) -> (URL, URL, URL) {
        (
            root.appending(path: "A", directoryHint: .isDirectory),
            root.appending(path: "B", directoryHint: .isDirectory),
            root.appending(path: "C", directoryHint: .isDirectory)
        )
    }

    private func withFixture(_ test: (URL) async throws -> Void) async throws {
        try await withTemporaryDirectory(subdirectories: ["A/Nested", "B", "C"], test)
    }
}

@MainActor
struct BrowserInputTests {
    @Test func sideButtonReleasesRequestBackAndForwardForTheirWindow() throws {
        let frame = NSRect(x: 0, y: 0, width: 240, height: 180)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        let otherWindow = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        otherWindow.isReleasedWhenClosed = false
        defer {
            window.close()
            otherWindow.close()
        }

        var actions: [ExplorerAction] = []
        window.contentView = NSHostingView(rootView: BrowserInputAliases { action, _ in
            actions.append(action)
            return true
        })
        window.contentView?.layoutSubtreeIfNeeded()

        try sendMouseRelease(button: 3, to: window)
        try sendMouseRelease(button: 4, to: window)
        try sendMouseRelease(button: 2, to: window)
        try sendMouseRelease(button: 3, to: otherWindow)

        #expect(actions == [.back, .forward])
    }

    @Test func typeSelectCharactersFiltersModifiersAndNonPrintableKeys() throws {
        func keyEvent(_ characters: String, modifiers: NSEvent.ModifierFlags = [], keyCode: UInt16 = 0) throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: 0,
                context: nil,
                characters: characters,
                charactersIgnoringModifiers: characters,
                isARepeat: false,
                keyCode: keyCode
            ))
        }

        #expect(try keyEvent("a").typeSelectCharacters() == "a")
        #expect(try keyEvent("A", modifiers: .shift).typeSelectCharacters() == "A")
        #expect(try keyEvent("é").typeSelectCharacters() == "é")
        #expect(try keyEvent(" ").typeSelectCharacters(acceptingSpace: true) == " ")
        #expect(try keyEvent(" ").typeSelectCharacters(acceptingSpace: false) == nil)
        #expect(try keyEvent("a", modifiers: .command).typeSelectCharacters() == nil)
        #expect(try keyEvent("a", modifiers: .control).typeSelectCharacters() == nil)
        #expect(try keyEvent("a", modifiers: .option).typeSelectCharacters() == nil)
        #expect(try keyEvent("\r").typeSelectCharacters() == nil)
        #expect(try keyEvent("\u{1B}").typeSelectCharacters() == nil)
        #expect(try keyEvent("\u{7F}").typeSelectCharacters() == nil)
        #expect(try keyEvent("\t").typeSelectCharacters() == nil)
        #expect(try keyEvent("").typeSelectCharacters() == nil)
        let upArrow = String(UnicodeScalar(NSUpArrowFunctionKey)!)
        let f2 = String(UnicodeScalar(NSF2FunctionKey)!)
        #expect(try keyEvent(upArrow, modifiers: .function).typeSelectCharacters() == nil)
        #expect(try keyEvent(f2, modifiers: .function).typeSelectCharacters() == nil)
    }

    @Test func spaceJoinsActiveTypeSelectAndFallsBackToQuickLookWhenBufferIsEmpty() throws {
        let frame = NSRect(x: 0, y: 0, width: 240, height: 180)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }

        var bufferActive = true
        var spaceJoins = 0
        var actions: [ExplorerAction] = []
        window.contentView = NSHostingView(rootView: BrowserInputAliases(
            handleSpace: {
                guard bufferActive else { return false }
                spaceJoins += 1
                return true
            },
            handle: { action, _ in
                actions.append(action)
                return true
            }
        ))
        window.contentView?.layoutSubtreeIfNeeded()

        let space = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            characters: " ",
            charactersIgnoringModifiers: " ",
            isARepeat: false,
            keyCode: 49
        ))

        NSApp.sendEvent(space)
        #expect(spaceJoins == 1)
        #expect(actions.isEmpty)

        bufferActive = false
        NSApp.sendEvent(space)
        #expect(spaceJoins == 1)
        #expect(actions == [.quickLook])
    }

    @Test func keyActionMapsShortcutsAndRespectsTextEditorAndRepeatGuards() throws {
        func keyEvent(
            _ characters: String,
            ignoringModifiers: String? = nil,
            modifiers: NSEvent.ModifierFlags = [],
            keyCode: UInt16 = 0,
            isRepeat: Bool = false
        ) throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: 0,
                context: nil,
                characters: characters,
                charactersIgnoringModifiers: ignoringModifiers ?? characters,
                isARepeat: isRepeat,
                keyCode: keyCode
            ))
        }

        #expect(try BrowserInputAliases.keyAction(for: keyEvent("t", modifiers: .command), inTextEditor: true) == .newTab)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent("w", modifiers: .command), inTextEditor: true) == .closeTab)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent("f", modifiers: .command), inTextEditor: true) == .find)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent("l", modifiers: .command), inTextEditor: true) == .editPath)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent("\u{1B}", keyCode: 53), inTextEditor: true) == .clearSearch)

        #expect(try BrowserInputAliases.keyAction(for: keyEvent("d", modifiers: .option), inTextEditor: true) == nil)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent("d", modifiers: .option), inTextEditor: false) == .editPath)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent(" ", keyCode: 49), inTextEditor: false) == .quickLook)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent(" ", keyCode: 49, isRepeat: true), inTextEditor: false) == nil)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent("", keyCode: 120), inTextEditor: false) == .rename)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent("\u{7F}", keyCode: 51), inTextEditor: false) == .back)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent("\u{7F}", modifiers: .command, keyCode: 51), inTextEditor: false) == .trash)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent("c", modifiers: .command), inTextEditor: false) == .copyFiles)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent("c", modifiers: [.command, .shift]), inTextEditor: false) == .copyPath)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent("n", modifiers: [.command, .shift]), inTextEditor: false) == .newFolder)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent("n", modifiers: [.command, .shift], isRepeat: true), inTextEditor: false) == nil)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent("x", modifiers: .command), inTextEditor: false) == .cutFiles)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent("v", modifiers: .command), inTextEditor: false) == .pasteFiles)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent("-", modifiers: .command), inTextEditor: false) == .decreaseDetailsSize)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent("=", modifiers: .command), inTextEditor: false) == .increaseDetailsSize)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent("+", ignoringModifiers: "=", modifiers: [.command, .shift]), inTextEditor: false) == .increaseDetailsSize)
        #expect(try BrowserInputAliases.keyAction(for: keyEvent("c", modifiers: .command), inTextEditor: true) == nil)

        #expect(URL(filePath: "/Applications/TextEdit.app").applicationDisplayName == "TextEdit")
    }

    private func sendMouseRelease(button: Int64, to window: NSWindow) throws {
        let release = try #require(NSEvent.mouseEvent(
            with: .otherMouseUp,
            location: NSPoint(x: 20, y: 20),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 0
        ))
        let mouseEvent = try #require(release.cgEvent)
        mouseEvent.setIntegerValueField(.mouseEventButtonNumber, value: button)
        mouseEvent.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
        mouseEvent.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
        let appEvent = try #require(NSEvent(cgEvent: mouseEvent))
        NSApp.sendEvent(appEvent)
    }
}
