import AppKit
import Darwin
import Foundation
import os
import SwiftUI
import Testing
@testable import FileExplorer

@MainActor
struct DetailsPaneTests {
    @Test func subjectDerivationCoversEmptySingleAndMultipleSelections() async throws {
        try await withTempFolder { root in
            let subfolder = root.appending(path: "Subfolder", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: false)
            try Data("hello".utf8).write(to: root.appending(path: "alpha.txt"))
            try Data("world!".utf8).write(to: root.appending(path: "beta.txt"))

            let rows = try await DirectoryReader.read(root).sorted(using: EntrySort())
            var listing = FileListing(rows: rows)
            let folderEntry = try #require(rows.first { $0.name == "Subfolder" })
            let alphaEntry = try #require(rows.first { $0.name == "alpha.txt" })
            let betaEntry = try #require(rows.first { $0.name == "beta.txt" })

            #expect(DetailsPaneSubject(directory: root, targets: CommandTargets(listing: listing)) == .single(folderEntry))

            listing.select([])
            #expect(DetailsPaneSubject(directory: root, targets: CommandTargets(listing: listing)) == .folder(root))
            #expect(DetailsPaneSubject(directory: nil, targets: CommandTargets(listing: listing)) == nil)

            listing.select([alphaEntry.url])
            #expect(DetailsPaneSubject(directory: root, targets: CommandTargets(listing: listing)) == .single(alphaEntry))

            listing.select([alphaEntry.url, betaEntry.url])
            #expect(DetailsPaneSubject(directory: root, targets: CommandTargets(listing: listing)) == .multiple([alphaEntry, betaEntry]))

            listing.select([root.appending(path: "missing.txt")])
            #expect(DetailsPaneSubject(directory: root, targets: CommandTargets(listing: listing)) == .folder(root))

            #expect(DetailsPaneSubject(directory: root, targets: CommandTargets(entries: [])) == .folder(root))
            #expect(DetailsPaneSubject(directory: nil, targets: CommandTargets(entries: [])) == nil)
            #expect(DetailsPaneSubject(directory: root, targets: CommandTargets(entries: [alphaEntry])) == .single(alphaEntry))
            #expect(DetailsPaneSubject(directory: root, targets: CommandTargets(entries: [alphaEntry, betaEntry])) == .multiple([alphaEntry, betaEntry]))
        }
    }

    @Test func itemPropertiesLoadsFileSizePermissionsDefaultAppImageDimensionsAndFolderItemCount() async throws {
        try await withTempFolder { root in
            let imageURL = root.appending(path: "sample.png")
            try writePNG(width: 120, height: 80, to: imageURL)

            let textURL = root.appending(path: "notes.txt")
            let payload = Data(repeating: 65, count: 42)
            try payload.write(to: textURL)
            try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: textURL.path)

            let subfolder = root.appending(path: "Docs", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: false)
            try Data("one".utf8).write(to: subfolder.appending(path: "a.txt"))
            try Data("two".utf8).write(to: subfolder.appending(path: "b.txt"))
            try Data("hidden".utf8).write(to: subfolder.appending(path: ".hidden"))

            let rows = try await DirectoryReader.read(root)
            let imageEntry = try #require(rows.first { $0.name == "sample.png" })
            let textEntry = try #require(rows.first { $0.name == "notes.txt" })
            let folderEntry = try #require(rows.first { $0.name == "Docs" })

            let imageProperties = await ItemProperties.load(for: .single(imageEntry))
            #expect(imageProperties.name == "sample.png")
            #expect(imageProperties.fullPath == imageEntry.url.path)
            #expect(imageProperties.location == imageEntry.containingFolder.path)
            #expect((imageProperties.size ?? 0) > 0)
            #expect(imageProperties.folderItemCount == nil)
            #expect(imageProperties.selectionCount == nil)
            #expect(imageProperties.created != nil)
            #expect(imageProperties.modified != nil)
            #expect(imageProperties.permissions != nil)
            #expect(imageProperties.defaultApplication != nil)
            #expect(imageProperties.imageDimensions == ItemProperties.PixelDimensions(width: 120, height: 80))

            let textProperties = await ItemProperties.load(for: .single(textEntry))
            #expect(textProperties.name == "notes.txt")
            #expect(textProperties.size == 42)
            #expect(textProperties.permissions == "rw-r----- (640)")
            #expect(textProperties.imageDimensions == nil)
            #expect(textProperties.defaultApplication != nil)

            let folderProperties = await ItemProperties.load(for: .single(folderEntry))
            #expect(folderProperties.name == "Docs")
            #expect(folderProperties.kind == "Folder")
            #expect(folderProperties.fullPath == folderEntry.url.path)
            #expect(folderProperties.size == nil)
            #expect(folderProperties.folderItemCount == 2)
            #expect(folderProperties.defaultApplication == nil)
            #expect(folderProperties.imageDimensions == nil)

            let currentFolderProperties = await ItemProperties.load(for: .folder(subfolder))
            #expect(currentFolderProperties.folderItemCount == 2)
            #expect(currentFolderProperties.kind == "Folder")
            #expect(currentFolderProperties.fullPath == subfolder.path)
        }
    }

    @Test func itemPropertiesSummarizesMultipleSelectionCountsCombinedSizeAndLocations() async throws {
        try await withTempFolder { root in
            let firstFolder = root.appending(path: "First", directoryHint: .isDirectory)
            let secondFolder = root.appending(path: "Second", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: firstFolder, withIntermediateDirectories: false)
            try FileManager.default.createDirectory(at: secondFolder, withIntermediateDirectories: false)
            try Data(count: 150).write(to: firstFolder.appending(path: "a.txt"))
            try Data(count: 250).write(to: firstFolder.appending(path: "b.txt"))
            try Data(count: 100).write(to: secondFolder.appending(path: "c.txt"))

            let firstRows = try await DirectoryReader.read(firstFolder)
            let secondRows = try await DirectoryReader.read(secondFolder)
            let expectedParent = try #require(firstRows.first?.containingFolder.path)
            let sameFolderSummary = await ItemProperties.load(for: .multiple(firstRows))
            #expect(sameFolderSummary.selectionCount == 2)
            #expect(sameFolderSummary.size == 400)
            #expect(sameFolderSummary.fullPath == expectedParent)
            #expect(sameFolderSummary.location == expectedParent)

            let mixedSummary = await ItemProperties.load(for: .multiple(firstRows + secondRows))
            #expect(mixedSummary.selectionCount == 3)
            #expect(mixedSummary.size == 500)
            #expect(mixedSummary.fullPath == nil)
            #expect(mixedSummary.location == "Multiple Locations")
        }
    }

    @Test func itemPropertiesMultipleSelectionIncludesFolderFilesSkipsSymlinksAndAvoidsPartialTotals() async throws {
        try await withTempFolder { root in
            let outside = root.appending(path: "Outside", directoryHint: .isDirectory)
            let workspace = root.appending(path: "Workspace", directoryHint: .isDirectory)
            let folder = workspace.appending(path: "Folder", directoryHint: .isDirectory)
            let nested = folder.appending(path: "Nested", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)

            let outsideFile = outside.appending(path: "huge.bin")
            try Data(count: 4_096).write(to: outsideFile)
            try Data(count: 120).write(to: workspace.appending(path: "top.txt"))
            try Data(count: 300).write(to: folder.appending(path: "direct.txt"))
            try Data(count: 80).write(to: nested.appending(path: "deep.txt"))
            try Data(count: 50).write(to: folder.appending(path: ".hidden"))
            try FileManager.default.createSymbolicLink(
                at: folder.appending(path: "link-file"),
                withDestinationURL: outsideFile
            )
            try FileManager.default.createSymbolicLink(
                at: folder.appending(path: "link-parent"),
                withDestinationURL: workspace
            )
            try FileManager.default.createSymbolicLink(
                at: workspace.appending(path: "link-outside"),
                withDestinationURL: outside
            )

            let workspaceRows = try await DirectoryReader.read(workspace)
            let topEntry = try #require(workspaceRows.first { $0.name == "top.txt" })
            let folderEntry = try #require(workspaceRows.first { $0.name == "Folder" })
            let symlinkEntry = try #require(workspaceRows.first { $0.name == "link-outside" })

            let mixed = await ItemProperties.load(for: .multiple([topEntry, folderEntry]))
            #expect(mixed.selectionCount == 2)
            #expect(mixed.size == 550)

            let fileAndSymlink = await ItemProperties.load(for: .multiple([topEntry, symlinkEntry]))
            #expect(fileAndSymlink.selectionCount == 2)
            #expect(fileAndSymlink.size == 120)

            let protectedFolder = workspace.appending(path: "Protected", directoryHint: .isDirectory)
            let deniedSubfolder = protectedFolder.appending(path: "Denied", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: deniedSubfolder, withIntermediateDirectories: true)
            try Data(count: 64).write(to: deniedSubfolder.appending(path: "secret.txt"))
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: deniedSubfolder.path)
            defer {
                try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: deniedSubfolder.path)
            }

            let updatedRows = try await DirectoryReader.read(workspace)
            let protectedEntry = try #require(updatedRows.first { $0.name == "Protected" })
            let unreadable = await ItemProperties.load(for: .multiple([topEntry, protectedEntry]))
            #expect(unreadable.selectionCount == 2)
            #expect(unreadable.size == nil)

            let cancelledTask = Task {
                await ItemProperties.load(for: .multiple([topEntry, folderEntry]))
            }
            cancelledTask.cancel()
            let cancelled = await cancelledTask.value
            #expect(cancelled.size == nil)
        }
    }

    @Test func propertiesSheetReloadsFolderTotalsAndRevalidatesRegularFileDefaultApp() async throws {
        try await withTempFolder { root in
            let folder = root.appending(path: "Folder", directoryHint: .isDirectory)
            let nested = folder.appending(path: "Nested", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
            try Data(count: 120).write(to: root.appending(path: "top.txt"))
            try Data(count: 80).write(to: nested.appending(path: "deep.txt"))

            let session = BrowserSession()
            defer { session.close() }
            await session.visit(root).value
            let topEntry = try #require(session.rows.first { $0.name == "top.txt" })
            let folderEntry = try #require(session.rows.first { $0.name == "Folder" })

            session.selection = [topEntry.url, folderEntry.url]
            let multipleSubject = try #require(DetailsPaneSubject(directory: session.directory, targets: session.commandTargets))
            let multipleRequest = DetailsPaneRequest(session: session, subject: multipleSubject)
            let paneLoader = ItemPropertiesLoader()
            await paneLoader.update(for: multipleRequest)?.value
            let cachedMultiple = try #require(paneLoader.properties)
            #expect(cachedMultiple.size == 200)
            #expect(multipleSubject.reusableSheetProperties(from: cachedMultiple) == nil)

            try Data(count: 300).write(to: nested.appending(path: "added.txt"))
            let multipleSheetLoader = ItemPropertiesLoader.forPropertiesSheet(
                request: multipleRequest,
                cachedProperties: cachedMultiple
            )
            #expect(multipleSheetLoader.properties == nil)
            await multipleSheetLoader.update(for: multipleRequest)?.value
            #expect(multipleSheetLoader.properties?.size == 500)

            let singleFolderSubject = DetailsPaneSubject.single(folderEntry)
            let singleFolderRequest = DetailsPaneRequest(session: session, subject: singleFolderSubject)
            let cachedFolder = await ItemProperties.load(for: singleFolderSubject)
            #expect(cachedFolder.folderItemCount == 1)
            #expect(singleFolderSubject.reusableSheetProperties(from: cachedFolder) == nil)

            try Data(count: 10).write(to: folder.appending(path: "direct.txt"))
            let folderSheetLoader = ItemPropertiesLoader.forPropertiesSheet(
                request: singleFolderRequest,
                cachedProperties: cachedFolder
            )
            #expect(folderSheetLoader.properties == nil)
            await folderSheetLoader.update(for: singleFolderRequest)?.value
            #expect(folderSheetLoader.properties?.folderItemCount == 2)

            let currentFolderSubject = DetailsPaneSubject.folder(root)
            let cachedCurrentFolder = await ItemProperties.load(for: currentFolderSubject)
            #expect(currentFolderSubject.reusableSheetProperties(from: cachedCurrentFolder) == nil)

            let singleFileSubject = DetailsPaneSubject.single(topEntry)
            let singleFileRequest = DetailsPaneRequest(session: session, subject: singleFileSubject)
            let cachedFile = stubProperties(name: "top.txt", size: 120, defaultApplication: "InitialApp")
            let refreshedFile = stubProperties(name: "top.txt", size: 120, defaultApplication: "UpdatedApp")
            #expect(singleFileSubject.reusableSheetProperties(from: cachedFile) == cachedFile)
            let loadCalls = OSAllocatedUnfairLock(initialState: 0)
            let gate = AsyncValueGate<ItemProperties>()
            let fileSheetLoader = ItemPropertiesLoader.forPropertiesSheet(
                request: singleFileRequest,
                cachedProperties: cachedFile
            ) { _ in
                loadCalls.withLock { $0 += 1 }
                return await gate.hold(refreshedFile)
            }
            #expect(fileSheetLoader.properties == cachedFile)
            let revalidation = fileSheetLoader.update(for: singleFileRequest)
            await gate.waitUntilHeld()
            #expect(fileSheetLoader.isLoading)
            #expect(fileSheetLoader.properties == cachedFile)
            await gate.release()
            await revalidation?.value
            #expect(loadCalls.withLock { $0 } == 1)
            #expect(fileSheetLoader.properties?.defaultApplication == "UpdatedApp")
            #expect(!fileSheetLoader.isLoading)

            let generationBefore = session.metadataGeneration
            let folderGenerationBefore = session.folderMetadataGeneration
            let scopeBefore = session.itemScope
            session.invalidateSelectionMetadata()
            #expect(session.metadataGeneration == generationBefore + 1)
            #expect(session.folderMetadataGeneration == folderGenerationBefore)
            #expect(session.itemScope == scopeBefore)
            #expect(DetailsPaneRequest(session: session, subject: singleFileSubject) != singleFileRequest)

            let sheetLoadCalls = OSAllocatedUnfairLock(initialState: 0)
            let prompt = BrowserSheetPrompt.properties(
                id: UUID(),
                request: singleFileRequest,
                initialProperties: cachedFile,
                loadProperties: { _ in
                    sheetLoadCalls.withLock { $0 += 1 }
                    return refreshedFile
                }
            ) {}
            let hostView = OperationSheet(session: session, windowPrompt: prompt) {}
                .frame(width: 720, height: 480)
            let parentWindow = NSWindow(
                contentRect: NSRect(x: 120, y: 120, width: 720, height: 480),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            parentWindow.isReleasedWhenClosed = false
            parentWindow.contentViewController = NSHostingController(rootView: hostView)
            parentWindow.orderFront(nil)
            defer {
                if let sheet = parentWindow.attachedSheet {
                    parentWindow.endSheet(sheet)
                }
                parentWindow.orderOut(nil)
                parentWindow.contentViewController = nil
            }
            try await waitUntil { parentWindow.attachedSheet != nil }
            let sheetWindow = try #require(parentWindow.attachedSheet)
            try await waitUntil {
                guard let contentView = sheetWindow.contentView else { return false }
                contentView.layoutSubtreeIfNeeded()
                guard let element = accessibilityElement(identifier: "properties-default-app", in: contentView) else {
                    return false
                }
                return accessibilityText(of: element) == "UpdatedApp"
            }
            #expect(sheetLoadCalls.withLock { $0 } == 1)
        }
    }

    @Test func unrelatedRefreshDoesNotRestartSelectedTotalsOrClearMetadataWhileRelevantChangesReload() async throws {
        try await withTempFolder { root in
            let subfolder = root.appending(path: "Subfolder", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: false)
            let alphaURL = root.appending(path: "alpha.txt")
            let deepURL = subfolder.appending(path: "deep.txt")
            let unrelatedURL = root.appending(path: "unrelated.txt")
            try Data(count: 100).write(to: alphaURL)
            try Data(count: 200).write(to: deepURL)
            try Data(count: 50).write(to: unrelatedURL)

            let session = BrowserSession()
            defer { session.close() }
            await session.visit(root).value
            let alphaEntry = try #require(session.rows.first { $0.name == "alpha.txt" })
            let subfolderEntry = try #require(session.rows.first { $0.name == "Subfolder" })
            session.selection = [alphaEntry.url, subfolderEntry.url]

            let initialSubject = try #require(DetailsPaneSubject(directory: session.directory, targets: session.commandTargets))
            let initialRequest = DetailsPaneRequest(session: session, subject: initialSubject)

            let loadCount = OSAllocatedUnfairLock(initialState: 0)
            let firstGate = AsyncValueGate<ItemProperties>()
            let secondGate = AsyncValueGate<ItemProperties>()
            let thirdGate = AsyncValueGate<ItemProperties>()
            let loader = ItemPropertiesLoader { subject in
                let call = loadCount.withLock { value -> Int in
                    value += 1
                    return value
                }
                let result = await ItemProperties.load(for: subject)
                switch call {
                case 1: return await firstGate.hold(result)
                case 2: return await secondGate.hold(result)
                case 3: return await thirdGate.hold(result)
                default: return result
                }
            }

            let firstTask = loader.update(for: initialRequest)
            await firstGate.waitUntilHeld()
            #expect(loadCount.withLock { $0 } == 1)

            try Data("sibling".utf8).write(to: root.appending(path: "other.txt"))
            try await waitUntil { session.rows.contains { $0.name == "other.txt" } }
            let afterExternalUnrelated = DetailsPaneRequest(
                session: session,
                subject: try #require(DetailsPaneSubject(directory: session.directory, targets: session.commandTargets))
            )
            #expect(afterExternalUnrelated == initialRequest)
            loader.update(for: afterExternalUnrelated)
            #expect(loadCount.withLock { $0 } == 1)

            let otherSession = BrowserSession()
            defer { otherSession.close() }
            await otherSession.visit(root).value
            await otherSession.createNewFolder()?.value
            #expect(session.rows.contains { $0.name == "New folder" })
            let afterInternalUnrelated = DetailsPaneRequest(
                session: session,
                subject: try #require(DetailsPaneSubject(directory: session.directory, targets: session.commandTargets))
            )
            #expect(afterInternalUnrelated == initialRequest)
            loader.update(for: afterInternalUnrelated)
            #expect(loadCount.withLock { $0 } == 1)

            await firstGate.release()
            await firstTask?.value
            #expect(loader.properties?.size == 300)
            #expect(!loader.isLoading)

            try Data("more".utf8).write(to: root.appending(path: "other-two.txt"))
            try await waitUntil { session.rows.contains { $0.name == "other-two.txt" } }
            let afterLoadedUnrelated = DetailsPaneRequest(
                session: session,
                subject: try #require(DetailsPaneSubject(directory: session.directory, targets: session.commandTargets))
            )
            #expect(afterLoadedUnrelated == initialRequest)
            loader.update(for: afterLoadedUnrelated)
            #expect(loadCount.withLock { $0 } == 1)
            #expect(loader.properties?.size == 300)
            #expect(!loader.isLoading)

            try Data(count: 150).write(to: alphaURL)
            try await waitUntil { session.rows.first { $0.name == "alpha.txt" }?.size == 150 }
            let afterSelectedEdit = DetailsPaneRequest(
                session: session,
                subject: try #require(DetailsPaneSubject(directory: session.directory, targets: session.commandTargets))
            )
            #expect(afterSelectedEdit != initialRequest)
            let secondTask = loader.update(for: afterSelectedEdit)
            await secondGate.waitUntilHeld()
            #expect(loader.isLoading)
            #expect(loader.properties?.size == 300)
            await secondGate.release()
            await secondTask?.value
            #expect(loadCount.withLock { $0 } == 2)
            #expect(loader.properties?.size == 350)
            #expect(!loader.isLoading)

            try Data(count: 250).write(to: deepURL)
            let manualBefore = session.metadataGeneration
            session.refreshCurrentFolder()
            try await waitUntil { session.metadataGeneration > manualBefore }
            let afterManualRefresh = DetailsPaneRequest(
                session: session,
                subject: try #require(DetailsPaneSubject(directory: session.directory, targets: session.commandTargets))
            )
            #expect(afterManualRefresh != afterSelectedEdit)
            let thirdTask = loader.update(for: afterManualRefresh)
            await thirdGate.waitUntilHeld()
            #expect(loader.isLoading)
            #expect(loader.properties?.size == 350)
            await thirdGate.release()
            await thirdTask?.value
            #expect(loadCount.withLock { $0 } == 3)
            #expect(loader.properties?.size == 400)
            #expect(!loader.isLoading)

            let unrelatedEntry = try #require(session.rows.first { $0.name == "unrelated.txt" })
            session.selection = [unrelatedEntry.url]
            let differentSubjectRequest = DetailsPaneRequest(
                session: session,
                subject: try #require(DetailsPaneSubject(directory: session.directory, targets: session.commandTargets))
            )
            let switchGate = AsyncValueGate<ItemProperties>()
            let switchLoader = ItemPropertiesLoader(
                initialRequest: afterManualRefresh,
                initialProperties: loader.properties
            ) { subject in
                await switchGate.hold(await ItemProperties.load(for: subject))
            }
            let switchTask = switchLoader.update(for: differentSubjectRequest)
            await switchGate.waitUntilHeld()
            #expect(switchLoader.properties == nil)
            await switchGate.release()
            await switchTask?.value
            #expect(switchLoader.properties?.name == "unrelated.txt")
        }
    }

    @Test func externalCurrentFolderChangeRefreshesFolderModifiedDateWhileKeepingPreviousMetadataVisible() async throws {
        try await withTempFolder { root in
            let initialDate = Date(timeIntervalSince1970: 1_700_000_000)
            let updatedDate = Date(timeIntervalSince1970: 1_700_007_200)
            try FileManager.default.setAttributes([.modificationDate: initialDate], ofItemAtPath: root.path)

            let session = BrowserSession()
            defer { session.close() }
            await session.visit(root).value
            session.selection = []

            let initialRequest = DetailsPaneRequest(session: session, subject: .folder(root))
            let refreshGate = AsyncValueGate<ItemProperties>()
            let callCount = OSAllocatedUnfairLock(initialState: 0)
            let loader = ItemPropertiesLoader { subject in
                let call = callCount.withLock { value -> Int in
                    value += 1
                    return value
                }
                let loaded = await ItemProperties.load(for: subject)
                if call == 2 { return await refreshGate.hold(loaded) }
                return loaded
            }

            await loader.update(for: initialRequest)?.value
            #expect(loader.properties?.modified == initialDate)

            let folderGenerationBefore = session.folderMetadataGeneration
            let selectionGenerationBefore = session.metadataGeneration
            try Data("hello".utf8).write(to: root.appending(path: "external.txt"))
            try FileManager.default.setAttributes([.modificationDate: updatedDate], ofItemAtPath: root.path)
            try await waitUntil {
                session.rows.map(\.name) == ["external.txt"] && session.folderMetadataGeneration > folderGenerationBefore
            }
            #expect(session.metadataGeneration == selectionGenerationBefore)

            session.selection = []
            let refreshedRequest = DetailsPaneRequest(session: session, subject: .folder(root))
            #expect(refreshedRequest != initialRequest)
            let reloadTask = loader.update(for: refreshedRequest)
            await refreshGate.waitUntilHeld()
            #expect(loader.isLoading)
            #expect(loader.properties?.modified == initialDate)
            await refreshGate.release()
            await reloadTask?.value
            #expect(loader.properties?.modified == updatedDate)
            #expect(!loader.isLoading)
        }
    }

    @Test func detailsPaneDisablesAndGuardsPropertiesAndShareDuringRenameAndTextEditing() async throws {
        try await withTempFolder { root in
            let folder = root.appending(path: "Subfolder", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let fileURL = root.appending(path: "note.txt")
            try Data("hello".utf8).write(to: fileURL)

            let session = BrowserSession()
            defer { session.close() }
            #expect(!ExplorerView.isActionAvailable(.properties, session: session, targets: session.commandTargets, isEditingText: false, browserIsFocused: true))
            #expect(!ExplorerView.isActionAvailable(.share, session: session, targets: session.commandTargets, isEditingText: false, browserIsFocused: true))

            await session.visit(root).value
            let fileEntry = try #require(session.rows.first { $0.name == "note.txt" })
            let folderEntry = try #require(session.rows.first { $0.name == "Subfolder" })

            session.selection = [folderEntry.url]
            #expect(ExplorerView.isActionAvailable(.properties, session: session, targets: session.commandTargets, isEditingText: false, browserIsFocused: true))
            #expect(!ExplorerView.isActionAvailable(.share, session: session, targets: session.commandTargets, isEditingText: false, browserIsFocused: true))

            session.selection = [fileEntry.url]
            #expect(ExplorerView.isActionAvailable(.properties, session: session, targets: session.commandTargets, isEditingText: false, browserIsFocused: true))
            #expect(ExplorerView.isActionAvailable(.share, session: session, targets: session.commandTargets, isEditingText: false, browserIsFocused: true))

            #expect(!ExplorerView.isActionAvailable(.properties, session: session, targets: session.commandTargets, isEditingText: true, browserIsFocused: false))
            #expect(!ExplorerView.isActionAvailable(.share, session: session, targets: session.commandTargets, isEditingText: true, browserIsFocused: false))

            session.beginRename()
            #expect(!ExplorerView.isActionAvailable(.properties, session: session, targets: session.commandTargets, isEditingText: false, browserIsFocused: false))
            #expect(!ExplorerView.isActionAvailable(.share, session: session, targets: session.commandTargets, isEditingText: false, browserIsFocused: false))
            session.cancelRename()

            var isEditingText = false
            var sharedURLs: [[URL]] = []
            var propertiesCalls: [(DetailsPaneSubject, ItemProperties?)] = []

            let window = NSWindow(
                contentRect: NSRect(x: 100, y: 100, width: 280, height: 500),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            defer {
                window.orderOut(nil)
                window.contentViewController = nil
            }

            @MainActor func makePane() -> DetailsPane {
                DetailsPane(
                    session: session,
                    width: 260,
                    canPerform: { action in
                        ExplorerView.isActionAvailable(
                            action,
                            session: session,
                            targets: session.commandTargets,
                            isEditingText: isEditingText,
                            browserIsFocused: !isEditingText
                        )
                    },
                    onShare: { sharedURLs.append($0) },
                    onProperties: { propertiesCalls.append(($0, $1)) }
                )
            }

            let hosting = NSHostingController(rootView: makePane())
            window.contentViewController = hosting
            window.orderFront(nil)

            try await waitUntil {
                guard let contentView = window.contentView else { return false }
                contentView.layoutSubtreeIfNeeded()
                return accessibilityElement(identifier: "details-pane-share", in: contentView) != nil
                    && accessibilityElement(identifier: "details-pane-properties", in: contentView) != nil
                    && accessibilityElement(identifier: "details-pane-created", in: contentView) != nil
            }
            let contentView = try #require(window.contentView)
            let shareButton = try #require(accessibilityElement(identifier: "details-pane-share", in: contentView))
            let propertiesButton = try #require(accessibilityElement(identifier: "details-pane-properties", in: contentView))
            #expect(isAccessibilityEnabled(shareButton))
            #expect(isAccessibilityEnabled(propertiesButton))

            performAccessibilityPress(on: shareButton)
            performAccessibilityPress(on: propertiesButton)
            #expect(sharedURLs == [[fileEntry.url]])
            #expect(propertiesCalls.count == 1)
            #expect(propertiesCalls.first?.0 == .single(fileEntry))
            #expect(propertiesCalls.first?.1?.name == "note.txt")

            session.beginRename()
            hosting.rootView = makePane()
            try await waitUntil {
                contentView.layoutSubtreeIfNeeded()
                guard let share = accessibilityElement(identifier: "details-pane-share", in: contentView),
                      let properties = accessibilityElement(identifier: "details-pane-properties", in: contentView) else {
                    return false
                }
                return !isAccessibilityEnabled(share) && !isAccessibilityEnabled(properties)
            }
            performAccessibilityPress(on: try #require(accessibilityElement(identifier: "details-pane-share", in: contentView)))
            performAccessibilityPress(on: try #require(accessibilityElement(identifier: "details-pane-properties", in: contentView)))
            #expect(sharedURLs.count == 1)
            #expect(propertiesCalls.count == 1)

            session.cancelRename()
            isEditingText = true
            hosting.rootView = makePane()
            try await waitUntil {
                contentView.layoutSubtreeIfNeeded()
                guard let share = accessibilityElement(identifier: "details-pane-share", in: contentView),
                      let properties = accessibilityElement(identifier: "details-pane-properties", in: contentView) else {
                    return false
                }
                return !isAccessibilityEnabled(share) && !isAccessibilityEnabled(properties)
            }
            performAccessibilityPress(on: try #require(accessibilityElement(identifier: "details-pane-share", in: contentView)))
            performAccessibilityPress(on: try #require(accessibilityElement(identifier: "details-pane-properties", in: contentView)))
            #expect(sharedURLs.count == 1)
            #expect(propertiesCalls.count == 1)
        }
    }

    @Test func shareShortcutsShowOnlyInstalledAppsAndRequireEveryFileToBeCompatible() async throws {
        try await withTempFolder { root in
            let app = root.appending(path: "Mock.app")
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: false)
            let available = ShareDestination.available { $0 == "net.whatsapp.WhatsApp" ? app : nil }
            #expect(!available.contains { $0.id == "Blip" || $0.id == "LocalSend" })
            let whatsApp = try #require(available.first { $0.id == "WhatsApp" })
            let images = ["first.png", "second.png"].map { root.appending(path: $0) }
            for url in images { try writePNG(width: 32, height: 32, to: url) }
            let text = root.appending(path: "report.txt")
            try Data().write(to: text)
            #expect(whatsApp.accepts(images))
            #expect(!whatsApp.accepts(images + [text]))
            #expect(!ShareDestination.available { _ in nil }.contains { $0.id == "WhatsApp" })
        }
    }

    @Test func shareDoesNotHandOffFilesAfterTheFolderBecomesUnavailable() async throws {
        try await withTempFolder { root in
            let file = root.appending(path: "image.png")
            try writePNG(width: 32, height: 32, to: file)
            let session = BrowserSession()
            defer { session.close() }
            await session.visit(root).value
            let scope = session.itemScope
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480),
                                  styleMask: .titled, backing: .buffered, defer: false)
            defer { window.orderOut(nil) }
            var performed = false
            let service = NSSharingService(title: "Mock Share", image: NSImage(), alternateImage: nil) {
                performed = true
            }
            let prompt = ShareDialog.prompt(id: UUID(), files: [file], services: [service], window: window) {
                session.itemScope == scope
            }
            guard case let .sheet(_, makeView, dismiss) = prompt.content else {
                Issue.record("Expected a Share sheet")
                return
            }
            var closing = false
            let host = NSHostingView(rootView: makeView(480) { closing = true })
            window.contentView = host
            window.orderFront(nil)
            host.layoutSubtreeIfNeeded()
            performAccessibilityPress(on: try #require(accessibilityElement(identifier: "Mock Share", in: host)))
            try await waitUntil { closing }
            let volumePath = try #require(session.canonicalDirectoryPath)
            session.markUnavailableIfAffected(volumeURL: root, volumeName: "Mock Disk", canonicalVolumePath: volumePath)
            #expect(session.itemScope != scope)
            dismiss()
            #expect(!performed)
        }
    }

    @Test func installedShareAppsReceiveBothSelectedFilesInOneRequest() async throws {
        try await withTempFolder { root in
            let files = ["first file.txt", "second.txt"].map { root.appending(path: $0) }
            for file in files { try Data().write(to: file) }
            let preferences = try #require(UserDefaults(suiteName: UUID().uuidString))
            let available = ShareDestination.available { root.appending(path: "\($0).app") }
            var requests: [(URL, [URL])] = []
            let services = ShareDialog.destinations(for: files, preferences: preferences, available: available) {
                requests.append(($0, $1))
            }
            #expect(!services.contains { $0.title == "WhatsApp" })
            for (name, id) in [("LocalSend", "org.localsend.localsendApp"), ("Blip", "net.blip.macos")] {
                let shortcut = try #require(services.first { $0.title == name })
                requests.removeAll()
                shortcut.perform(withItems: files)
                #expect(requests.count == 1)
                #expect(requests.first?.0 == root.appending(path: "\(id).app"))
                #expect(requests.first?.1 == files)
            }
        }
    }

    @Test func detailsPaneOffersShareForMultipleFilesOnlyAndPassesAllSelectedURLs() async throws {
        try await withTempFolder { root in
            let folder = root.appending(path: "Subfolder", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try Data("first".utf8).write(to: root.appending(path: "a.txt"))
            try Data("second".utf8).write(to: root.appending(path: "b.txt"))

            let session = BrowserSession()
            defer { session.close() }
            await session.visit(root).value
            let folderEntry = try #require(session.rows.first { $0.name == "Subfolder" })
            let first = try #require(session.rows.first { $0.name == "a.txt" })
            let second = try #require(session.rows.first { $0.name == "b.txt" })

            #expect(DetailsPaneSubject.folder(root).shareableURLs.isEmpty)
            #expect(DetailsPaneSubject.single(folderEntry).shareableURLs.isEmpty)
            #expect(DetailsPaneSubject.single(first).shareableURLs == [first.url])
            #expect(DetailsPaneSubject.multiple([first, second]).shareableURLs == [first.url, second.url])
            #expect(DetailsPaneSubject.multiple([first, folderEntry]).shareableURLs.isEmpty)

            var sharedRequests: [[URL]] = []
            let window = NSWindow(
                contentRect: NSRect(x: 100, y: 100, width: 280, height: 500),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            defer {
                window.orderOut(nil)
                window.contentViewController = nil
            }

            session.selection = [first.url, second.url]
            let hosting = NSHostingController(rootView: DetailsPane(
                session: session,
                width: 260,
                canPerform: { action in
                    ExplorerView.isActionAvailable(
                        action,
                        session: session,
                        targets: session.commandTargets,
                        isEditingText: false,
                        browserIsFocused: true
                    )
                },
                onShare: { sharedRequests.append($0) },
                onProperties: { _, _ in }
            ))
            window.contentViewController = hosting
            window.orderFront(nil)

            try await waitUntil {
                guard let contentView = window.contentView else { return false }
                contentView.layoutSubtreeIfNeeded()
                return accessibilityElement(identifier: "details-pane-share", in: contentView) != nil
            }
            let contentView = try #require(window.contentView)
            let shareButton = try #require(accessibilityElement(identifier: "details-pane-share", in: contentView))
            #expect(isAccessibilityEnabled(shareButton))
            performAccessibilityPress(on: shareButton)
            #expect(sharedRequests == [[first.url, second.url]])

            session.selection = [first.url, folderEntry.url]
            try await waitUntil {
                contentView.layoutSubtreeIfNeeded()
                return accessibilityElement(identifier: "details-pane-share", in: contentView) == nil
            }
        }
    }

    @Test func hiddenOnlyFolderDisplaysNoVisibleItemsInDetailsPaneAndProperties() async throws {
        try await withTempFolder { root in
            let hiddenOnly = root.appending(path: "HiddenOnly", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: hiddenOnly, withIntermediateDirectories: false)
            try Data("secret".utf8).write(to: hiddenOnly.appending(path: ".hidden"))

            #expect(ItemProperties.itemCountLabel(0) == "No visible items")
            #expect(ItemProperties.itemCountLabel(1) == "1 item")
            #expect(ItemProperties.itemCountLabel(2) == "2 items")

            let session = BrowserSession()
            defer { session.close() }
            await session.visit(root).value
            let hiddenFolderEntry = try #require(session.rows.first { $0.name == "HiddenOnly" })
            let entryProperties = await ItemProperties.load(for: .single(hiddenFolderEntry))
            #expect(entryProperties.folderItemCount == 0)

            await session.visit(hiddenOnly).value
            session.selection = []
            let folderProperties = await ItemProperties.load(for: .folder(hiddenOnly))
            #expect(folderProperties.folderItemCount == 0)

            let paneWindow = NSWindow(
                contentRect: NSRect(x: 100, y: 100, width: 280, height: 500),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            paneWindow.isReleasedWhenClosed = false
            paneWindow.contentViewController = NSHostingController(rootView: DetailsPane(
                session: session,
                width: 260,
                canPerform: { _ in true },
                onShare: { _ in },
                onProperties: { _, _ in }
            ))
            paneWindow.orderFront(nil)
            defer {
                paneWindow.orderOut(nil)
                paneWindow.contentViewController = nil
            }
            try await waitUntil {
                guard let contentView = paneWindow.contentView else { return false }
                contentView.layoutSubtreeIfNeeded()
                guard let element = accessibilityElement(identifier: "details-pane-items", in: contentView) else {
                    return false
                }
                return accessibilityText(of: element) == "No visible items"
            }

            let request = DetailsPaneRequest(session: session, subject: .folder(hiddenOnly))
            let prompt = BrowserSheetPrompt.properties(id: UUID(), request: request, initialProperties: nil) {}
            let sheetParent = NSWindow(
                contentRect: NSRect(x: 140, y: 140, width: 720, height: 480),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            sheetParent.isReleasedWhenClosed = false
            sheetParent.contentViewController = NSHostingController(
                rootView: OperationSheet(session: session, windowPrompt: prompt) {}.frame(width: 720, height: 480)
            )
            sheetParent.orderFront(nil)
            defer {
                if let sheet = sheetParent.attachedSheet {
                    sheetParent.endSheet(sheet)
                }
                sheetParent.orderOut(nil)
                sheetParent.contentViewController = nil
            }
            try await waitUntil { sheetParent.attachedSheet != nil }
            let sheetWindow = try #require(sheetParent.attachedSheet)
            try await waitUntil {
                guard let contentView = sheetWindow.contentView else { return false }
                contentView.layoutSubtreeIfNeeded()
                guard let element = accessibilityElement(identifier: "properties-items", in: contentView) else {
                    return false
                }
                return accessibilityText(of: element) == "No visible items"
            }
        }
    }

    @Test func currentFolderRefreshInvalidatesDetailsPaneMetadataWithoutChangingItemScope() async throws {
        try await withTempFolder { root in
            let initialDate = Date(timeIntervalSince1970: 1_700_000_000)
            let updatedDate = Date(timeIntervalSince1970: 1_700_003_600)
            try FileManager.default.setAttributes([.modificationDate: initialDate], ofItemAtPath: root.path)

            let session = BrowserSession()
            defer { session.close() }
            await session.visit(root).value
            session.selection = []

            let scopeBefore = session.itemScope
            let generationBefore = session.metadataGeneration
            let subjectBefore = try #require(DetailsPaneSubject(directory: session.directory, targets: session.commandTargets))
            #expect(subjectBefore == .folder(root))
            let requestBefore = DetailsPaneRequest(session: session, subject: subjectBefore)

            let loader = ItemPropertiesLoader()
            await loader.update(for: requestBefore)?.value
            #expect(loader.properties?.modified == initialDate)

            try Data("hello".utf8).write(to: root.appending(path: "added.txt"))
            try FileManager.default.setAttributes([.modificationDate: updatedDate], ofItemAtPath: root.path)
            session.refreshCurrentFolder()

            try await waitUntil {
                session.rows.map(\.name) == ["added.txt"] && session.metadataGeneration > generationBefore
            }
            #expect(session.itemScope == scopeBefore)

            session.selection = []
            let subjectAfter = try #require(DetailsPaneSubject(directory: session.directory, targets: session.commandTargets))
            let requestAfter = DetailsPaneRequest(session: session, subject: subjectAfter)
            #expect(requestAfter != requestBefore)

            await loader.update(for: requestAfter)?.value
            #expect(loader.properties?.modified == updatedDate)

            let readCount = OSAllocatedUnfairLock(initialState: 0)
            let failingSession = BrowserSession { url in
                let count = readCount.withLock { value -> Int in
                    value += 1
                    return value
                }
                if count > 1 {
                    throw CocoaError(.fileReadUnknown)
                }
                return try await DirectoryReader.read(url)
            }
            defer { failingSession.close() }
            await failingSession.visit(root).value
            let failingScope = failingSession.itemScope
            let failingGeneration = failingSession.metadataGeneration
            failingSession.refreshCurrentFolder()
            try await waitUntil { !failingSession.operationFailures.isEmpty }
            #expect(failingSession.itemScope == failingScope)
            #expect(failingSession.metadataGeneration == failingGeneration)
        }
    }

    @Test func itemPropertiesLoaderDropsStaleResultsOnSelectionNavigationTabSwitchAndCancel() async {
        let firstGate = AsyncValueGate<ItemProperties>()
        let secondGate = AsyncValueGate<ItemProperties>()
        let root = URL(filePath: "/tmp/details-pane-stale", directoryHint: .isDirectory)
        let firstEntry = FileEntry(url: root.appending(path: "first.txt"), name: "first.txt", isFolder: false, isRegularFile: true, kind: "Plain Text", size: 10, modified: nil)
        let secondEntry = FileEntry(url: root.appending(path: "second.txt"), name: "second.txt", isFolder: false, isRegularFile: true, kind: "Plain Text", size: 20, modified: nil)
        let firstProperties = stubProperties(name: "first.txt", size: 10)
        let secondProperties = stubProperties(name: "second.txt", size: 20)

        let loader = ItemPropertiesLoader { subject in
            switch subject {
            case .single(let entry) where entry.name == "first.txt":
                await firstGate.hold(firstProperties)
            case .single(let entry) where entry.name == "second.txt":
                await secondGate.hold(secondProperties)
            default:
                stubProperties(name: subject.fallbackTitle, size: nil)
            }
        }

        let tabA = BrowserSession()
        let tabB = BrowserSession()
        defer {
            tabA.close()
            tabB.close()
        }
        let scopeA = UUID()
        let scopeB = UUID()

        let firstRequest = DetailsPaneRequest(tabID: tabA.id, itemScope: scopeA, directory: root, subject: .single(firstEntry))
        let secondRequest = DetailsPaneRequest(tabID: tabA.id, itemScope: scopeA, directory: root, subject: .single(secondEntry))

        let firstTask = loader.update(for: firstRequest)
        await firstGate.waitUntilHeld()
        let secondTask = loader.update(for: secondRequest)
        await secondGate.waitUntilHeld()

        await secondGate.release()
        await secondTask?.value
        #expect(loader.properties == secondProperties)
        #expect(!loader.isLoading)

        await firstGate.release()
        await firstTask?.value
        #expect(loader.properties == secondProperties)

        let navigatedRequest = DetailsPaneRequest(tabID: tabA.id, itemScope: scopeB, directory: root.appending(path: "Other"), subject: .single(firstEntry))
        let navTask = loader.update(for: navigatedRequest)
        await firstGate.waitUntilHeld()
        let tabSwitchRequest = DetailsPaneRequest(tabID: tabB.id, itemScope: scopeB, directory: root, subject: .folder(root))
        let tabTask = loader.update(for: tabSwitchRequest)
        await tabTask?.value
        await firstGate.release()
        await navTask?.value
        #expect(loader.currentRequest == tabSwitchRequest)
        #expect(loader.properties?.name == root.lastPathComponent)

        let pendingBeforeCancel = loader.update(for: firstRequest)
        await firstGate.waitUntilHeld()
        loader.cancel()
        await firstGate.release()
        await pendingBeforeCancel?.value
        #expect(loader.properties == nil)
        #expect(!loader.isLoading)
    }

    @Test func propertiesSheetBoundsLongPathsPreservesHeaderAndDoneAndResizesForAsyncMetadata() async throws {
        try await withTempFolder { root in
            let shortImageURL = root.appending(path: "short.png")
            try writePNG(width: 120, height: 80, to: shortImageURL)
            let shortRows = try await DirectoryReader.read(root)
            let shortEntry = try #require(shortRows.first { $0.name == "short.png" })
            let shortProperties = await ItemProperties.load(for: .single(shortEntry))

            var mediumDirectory = root
            for _ in 0..<6 {
                mediumDirectory = mediumDirectory.appending(path: "Design assets and project references 2026", directoryHint: .isDirectory)
            }
            try FileManager.default.createDirectory(at: mediumDirectory, withIntermediateDirectories: true)
            let mediumImageURL = mediumDirectory.appending(path: "Product photography final.png")
            try writePNG(width: 200, height: 100, to: mediumImageURL)
            let mediumRows = try await DirectoryReader.read(mediumDirectory)
            let mediumEntry = try #require(mediumRows.first { $0.name == "Product photography final.png" })
            let mediumProperties = await ItemProperties.load(for: .single(mediumEntry))

            var deepDirectory = mediumDirectory
            for _ in 0..<10 {
                deepDirectory = deepDirectory.appending(path: "Design assets and project references 2026", directoryHint: .isDirectory)
            }
            try FileManager.default.createDirectory(at: deepDirectory, withIntermediateDirectories: true)
            let longImageURL = deepDirectory.appending(path: "Product photography final.png")
            try writePNG(width: 200, height: 100, to: longImageURL)
            let deepRows = try await DirectoryReader.read(deepDirectory)
            let longEntry = try #require(deepRows.first { $0.name == "Product photography final.png" })
            let longProperties = await ItemProperties.load(for: .single(longEntry))

            let session = BrowserSession()
            defer { session.close() }

            let shortRequest = DetailsPaneRequest(tabID: session.id, itemScope: session.itemScope, directory: root, subject: .single(shortEntry))
            let shortMetrics = try await measurePresentedPropertiesSheet(
                session: session,
                request: shortRequest,
                initialProperties: shortProperties,
                parentWindowSize: NSSize(width: 960, height: 580)
            )
            #expect(shortMetrics.sheetContentRect.height < PropertiesSheet.defaultMaxHeight - 40)
            #expect(shortMetrics.topMargin >= 16)
            #expect(shortMetrics.bottomMargin >= 16)
            #expect(shortMetrics.nameInsideSheet)
            #expect(shortMetrics.doneInsideSheet)
            #expect(!shortMetrics.scrollViewIsScrollable)

            let mediumRequest = DetailsPaneRequest(tabID: session.id, itemScope: session.itemScope, directory: mediumDirectory, subject: .single(mediumEntry))
            let mediumMetrics = try await measurePresentedPropertiesSheet(
                session: session,
                request: mediumRequest,
                initialProperties: mediumProperties,
                parentWindowSize: NSSize(width: 960, height: 580)
            )
            #expect(mediumMetrics.sheetContentRect.height <= PropertiesSheet.defaultMaxHeight + 1)
            #expect(mediumMetrics.topMargin >= 16)
            #expect(mediumMetrics.bottomMargin >= 16)
            #expect(mediumMetrics.nameInsideSheet)
            #expect(mediumMetrics.doneInsideSheet)
            #expect(mediumMetrics.pathFrame.width >= 260)

            let longRequest = DetailsPaneRequest(tabID: session.id, itemScope: session.itemScope, directory: deepDirectory, subject: .single(longEntry))
            let longMetrics = try await measurePresentedPropertiesSheet(
                session: session,
                request: longRequest,
                initialProperties: longProperties,
                parentWindowSize: NSSize(width: 960, height: 580)
            )
            #expect(longMetrics.sheetContentRect.height <= PropertiesSheet.defaultMaxHeight + 1)
            #expect(longMetrics.sheetContentRect.height > shortMetrics.sheetContentRect.height)
            #expect(longMetrics.topMargin >= 16)
            #expect(longMetrics.bottomMargin >= 16)
            #expect(longMetrics.nameInsideSheet)
            #expect(longMetrics.doneInsideSheet)
            #expect(longMetrics.pathFrame.width >= 260)
            #expect(longMetrics.scrollViewIsScrollable)
            #expect(!longMetrics.nameInsideScrollView)
            #expect(!longMetrics.doneInsideScrollView)

            let gate = AsyncValueGate<ItemProperties>()
            let asyncMetrics = try await measurePresentedPropertiesSheet(
                session: session,
                request: longRequest,
                initialProperties: nil,
                parentWindowSize: NSSize(width: 960, height: 580),
                loadProperties: { _ in await gate.hold(longProperties) },
                beforeLoaded: { loadingHeight in
                    await gate.waitUntilHeld()
                    #expect(loadingHeight < shortMetrics.sheetContentRect.height)
                    await gate.release()
                }
            )
            #expect(asyncMetrics.sheetContentRect.height <= PropertiesSheet.defaultMaxHeight + 1)
            #expect(asyncMetrics.sheetContentRect.height >= PropertiesSheet.defaultMaxHeight - 2)
            #expect(asyncMetrics.topMargin >= 16)
            #expect(asyncMetrics.bottomMargin >= 16)
            #expect(asyncMetrics.nameInsideSheet)
            #expect(asyncMetrics.doneInsideSheet)
            #expect(asyncMetrics.pathFrame.width >= 260)
            #expect(asyncMetrics.scrollViewIsScrollable)

            let compactParentMetrics = try await measurePresentedPropertiesSheet(
                session: session,
                request: longRequest,
                initialProperties: longProperties,
                parentWindowSize: NSSize(width: 720, height: 360)
            )
            #expect(compactParentMetrics.sheetContentRect.height <= 360)
            #expect(compactParentMetrics.topMargin >= 16)
            #expect(compactParentMetrics.bottomMargin >= 16)
            #expect(compactParentMetrics.nameInsideSheet)
            #expect(compactParentMetrics.doneInsideSheet)
            #expect(compactParentMetrics.scrollViewIsScrollable)
        }
    }

    private struct PresentedPropertiesSheetMetrics {
        let sheetContentRect: CGRect
        let nameFrame: CGRect
        let pathFrame: CGRect
        let doneFrame: CGRect
        let scrollViewIsScrollable: Bool
        let nameInsideScrollView: Bool
        let doneInsideScrollView: Bool

        var topMargin: CGFloat { sheetContentRect.maxY - nameFrame.maxY }
        var bottomMargin: CGFloat { doneFrame.minY - sheetContentRect.minY }
        var nameInsideSheet: Bool { sheetContentRect.insetBy(dx: -1, dy: -1).contains(nameFrame) }
        var doneInsideSheet: Bool { sheetContentRect.insetBy(dx: -1, dy: -1).contains(doneFrame) }
    }

    private func measurePresentedPropertiesSheet(
        session: BrowserSession,
        request: DetailsPaneRequest,
        initialProperties: ItemProperties?,
        parentWindowSize: NSSize,
        loadProperties: @escaping ItemPropertiesLoader.LoadProperties = ItemProperties.load,
        beforeLoaded: (@MainActor (CGFloat) async throws -> Void)? = nil
    ) async throws -> PresentedPropertiesSheetMetrics {
        let prompt = BrowserSheetPrompt.properties(
            id: UUID(),
            request: request,
            initialProperties: initialProperties,
            loadProperties: loadProperties
        ) {}
        let hostView = OperationSheet(session: session, windowPrompt: prompt) {}
            .frame(width: parentWindowSize.width, height: parentWindowSize.height)
        let hostController = NSHostingController(rootView: hostView)
        let parentWindow = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 120, y: 120), size: parentWindowSize),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        parentWindow.isReleasedWhenClosed = false
        parentWindow.contentViewController = hostController
        parentWindow.setContentSize(parentWindowSize)
        parentWindow.orderFront(nil)
        defer {
            if let sheet = parentWindow.attachedSheet {
                parentWindow.endSheet(sheet)
            }
            parentWindow.orderOut(nil)
            parentWindow.contentViewController = nil
        }

        try await waitUntil { parentWindow.attachedSheet != nil }
        let sheetWindow = try #require(parentWindow.attachedSheet)

        if let beforeLoaded {
            try await waitUntil {
                guard let contentView = sheetWindow.contentView else { return false }
                contentView.layoutSubtreeIfNeeded()
                return accessibilityElement(identifier: "properties-name", in: contentView) != nil
                    && accessibilityElement(identifier: "properties-done", in: contentView) != nil
            }
            let loadingHeight = sheetWindow.contentView?.bounds.height ?? 0
            try await beforeLoaded(loadingHeight)
        }

        try await waitUntil {
            guard let contentView = sheetWindow.contentView else { return false }
            contentView.layoutSubtreeIfNeeded()
            return accessibilityElement(identifier: "properties-path", in: contentView) != nil
                && accessibilityElement(identifier: "properties-name", in: contentView) != nil
                && accessibilityElement(identifier: "properties-done", in: contentView) != nil
        }

        try await Task.sleep(for: .milliseconds(100))
        let contentView = try #require(sheetWindow.contentView)
        contentView.layoutSubtreeIfNeeded()

        let sheetContentRect = sheetWindow.convertToScreen(contentView.convert(contentView.bounds, to: nil))
        let nameElement = try #require(accessibilityElement(identifier: "properties-name", in: contentView))
        let pathElement = try #require(accessibilityElement(identifier: "properties-path", in: contentView))
        let doneElement = try #require(accessibilityElement(identifier: "properties-done", in: contentView))
        let nameFrame = accessibilityFrame(of: nameElement)
        let pathFrame = accessibilityFrame(of: pathElement)
        let doneFrame = accessibilityFrame(of: doneElement)

        let scrollView = firstScrollView(in: contentView)
        let scrollViewIsScrollable: Bool
        let scrollScreenRect: CGRect?
        if let scrollView {
            let documentHeight = scrollView.documentView?.bounds.height ?? 0
            scrollViewIsScrollable = documentHeight > scrollView.contentView.bounds.height + 1
            scrollScreenRect = sheetWindow.convertToScreen(scrollView.convert(scrollView.bounds, to: nil))
        } else {
            scrollViewIsScrollable = false
            scrollScreenRect = nil
        }
        let nameInsideScrollView = scrollScreenRect?.intersects(nameFrame) ?? false
        let doneInsideScrollView = scrollScreenRect?.intersects(doneFrame) ?? false

        return PresentedPropertiesSheetMetrics(
            sheetContentRect: sheetContentRect,
            nameFrame: nameFrame,
            pathFrame: pathFrame,
            doneFrame: doneFrame,
            scrollViewIsScrollable: scrollViewIsScrollable,
            nameInsideScrollView: nameInsideScrollView,
            doneInsideScrollView: doneInsideScrollView
        )
    }

    private func accessibilityElement(
        identifier: String,
        in root: NSObject
    ) -> NSObject? {
        var visited: Set<ObjectIdentifier> = []
        return findAccessibilityElement(identifier: identifier, in: root, visited: &visited)
    }

    private func findAccessibilityElement(
        identifier: String,
        in root: NSObject,
        visited: inout Set<ObjectIdentifier>
    ) -> NSObject? {
        let key = ObjectIdentifier(root)
        guard visited.insert(key).inserted else { return nil }
        if accessibilityIdentifier(of: root) == identifier {
            return root
        }
        var children: [NSObject] = []
        if root.responds(to: Selector(("accessibilityChildren"))),
           let direct = root.value(forKey: "accessibilityChildren") as? [NSObject] {
            children.append(contentsOf: direct)
        }
        if let view = root as? NSView {
            children.append(contentsOf: view.subviews)
        }
        for child in children {
            if let match = findAccessibilityElement(identifier: identifier, in: child, visited: &visited) {
                return match
            }
        }
        return nil
    }

    private func accessibilityIdentifier(of object: NSObject) -> String? {
        guard object.responds(to: Selector(("accessibilityIdentifier"))) else { return nil }
        return object.value(forKey: "accessibilityIdentifier") as? String
    }

    private func accessibilityFrame(of object: NSObject) -> CGRect {
        guard object.responds(to: Selector(("accessibilityFrame"))),
              let value = object.value(forKey: "accessibilityFrame") as? NSValue else {
            return .zero
        }
        return value.rectValue
    }

    private func accessibilityText(of object: NSObject) -> String? {
        if object.responds(to: Selector(("accessibilityValue"))),
           let value = object.value(forKey: "accessibilityValue") as? String,
           !value.isEmpty {
            return value
        }
        if object.responds(to: Selector(("accessibilityTitle"))),
           let title = object.value(forKey: "accessibilityTitle") as? String,
           !title.isEmpty {
            return title
        }
        if object.responds(to: Selector(("accessibilityLabel"))),
           let label = object.value(forKey: "accessibilityLabel") as? String,
           !label.isEmpty {
            return label
        }
        return nil
    }

    private func isAccessibilityEnabled(_ object: NSObject) -> Bool {
        if let control = object as? NSControl {
            return control.isEnabled
        }
        if object.responds(to: Selector(("isAccessibilityEnabled"))),
           let enabled = object.value(forKey: "accessibilityEnabled") as? Bool {
            return enabled
        }
        return false
    }

    private func performAccessibilityPress(on object: NSObject) {
        if let button = object as? NSButton {
            button.performClick(nil)
            return
        }
        if object.responds(to: Selector(("accessibilityPerformPress"))) {
            _ = object.perform(Selector(("accessibilityPerformPress")))
        }
    }

    private func firstScrollView(in view: NSView) -> NSScrollView? {
        if let scrollView = view as? NSScrollView {
            return scrollView
        }
        for subview in view.subviews {
            if let match = firstScrollView(in: subview) {
                return match
            }
        }
        return nil
    }

    nonisolated private func stubProperties(
        name: String,
        size: Int64?,
        defaultApplication: String? = nil
    ) -> ItemProperties {
        ItemProperties(
            name: name,
            kind: "Plain Text",
            fullPath: "/tmp/\(name)",
            location: "/tmp",
            size: size,
            folderItemCount: nil,
            selectionCount: nil,
            created: nil,
            modified: nil,
            permissions: nil,
            defaultApplication: defaultApplication,
            imageDimensions: nil
        )
    }

    private func writePNG(width: Int, height: Int, to url: URL) throws {
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let representation = NSBitmapImageRep(cgImage: image)
        let data = try #require(representation.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }

    private func withTempFolder(_ body: (URL) async throws -> Void) async throws {
        try await withTemporaryDirectory(resolvingSymlinks: true, body)
    }

    @Test func detailsPaneSkipsCurrentFolderEnumerationWhileRetainingPropertiesAndSelectedFolderCounts() async throws {
        try await withTempFolder { root in
            let subfolder = root.appending(path: "Subfolder", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: false)
            try Data("a".utf8).write(to: root.appending(path: "top.txt"))
            try Data("hidden".utf8).write(to: root.appending(path: ".hidden"))
            try Data("one".utf8).write(to: subfolder.appending(path: "one.txt"))
            try Data("two".utf8).write(to: subfolder.appending(path: "two.txt"))
            try Data("secret".utf8).write(to: subfolder.appending(path: ".secret"))

            let session = BrowserSession()
            defer { session.close() }
            await session.visit(root).value
            let folderEntry = try #require(session.rows.first { $0.name == "Subfolder" })

            let paneCurrentFolder = await ItemProperties.load(for: .folder(root), includeCurrentFolderCount: false)
            #expect(paneCurrentFolder.folderItemCount == nil)
            #expect(paneCurrentFolder.kind == "Folder")
            #expect(paneCurrentFolder.modified != nil)
            #expect(paneCurrentFolder.created != nil)
            #expect(paneCurrentFolder.permissions != nil)

            let sheetCurrentFolder = await ItemProperties.load(for: .folder(root))
            #expect(sheetCurrentFolder.folderItemCount == 2)

            let selectedFolder = await ItemProperties.load(for: .single(folderEntry), includeCurrentFolderCount: false)
            #expect(selectedFolder.folderItemCount == 2)

            session.selection = []
            let paneWindow = NSWindow(
                contentRect: NSRect(x: 100, y: 100, width: 280, height: 500),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            paneWindow.isReleasedWhenClosed = false
            paneWindow.contentViewController = NSHostingController(rootView: DetailsPane(
                session: session,
                width: 260,
                canPerform: { _ in true },
                onShare: { _ in },
                onProperties: { _, _ in }
            ))
            paneWindow.orderFront(nil)
            defer {
                paneWindow.orderOut(nil)
                paneWindow.contentViewController = nil
            }
            try await waitUntil {
                guard let contentView = paneWindow.contentView else { return false }
                contentView.layoutSubtreeIfNeeded()
                guard let element = accessibilityElement(identifier: "details-pane-items", in: contentView) else {
                    return false
                }
                return accessibilityText(of: element) == "2 items"
            }

            session.selection = [folderEntry.url]
            try await waitUntil {
                guard let contentView = paneWindow.contentView else { return false }
                contentView.layoutSubtreeIfNeeded()
                guard let title = accessibilityElement(identifier: "details-pane-title", in: contentView),
                      let items = accessibilityElement(identifier: "details-pane-items", in: contentView) else {
                    return false
                }
                return accessibilityText(of: title) == "Subfolder"
                    && accessibilityText(of: items) == "2 items"
            }
        }
    }

    @Test func combinedSelectionSizeDeduplicatesNestedSearchResultsWithoutSkippingPrefixSiblings() async throws {
        try await withTempFolder { root in
            let outside = root.appending(path: "Outside", directoryHint: .isDirectory)
            let workspace = root.appending(path: "Workspace", directoryHint: .isDirectory)
            let folder = workspace.appending(path: "Folder", directoryHint: .isDirectory)
            let nested = folder.appending(path: "Nested", directoryHint: .isDirectory)
            let prefixSibling = workspace.appending(path: "Folder-2", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: prefixSibling, withIntermediateDirectories: true)

            let outsideFile = outside.appending(path: "outside.bin")
            try Data(count: 4_096).write(to: outsideFile)
            try Data(count: 40).write(to: workspace.appending(path: "top.txt"))
            try Data(count: 100).write(to: folder.appending(path: "direct.txt"))
            try Data(count: 200).write(to: nested.appending(path: "deep.txt"))
            try Data(count: 50).write(to: folder.appending(path: ".hidden"))
            try Data(count: 300).write(to: prefixSibling.appending(path: "sibling.txt"))
            let linkOne = workspace.appending(path: "link-one")
            let linkTwo = workspace.appending(path: "link-two")
            try FileManager.default.createSymbolicLink(at: linkOne, withDestinationURL: outsideFile)
            try FileManager.default.createSymbolicLink(at: linkTwo, withDestinationURL: outside)
            try FileManager.default.createSymbolicLink(at: folder.appending(path: "inner-link"), withDestinationURL: outsideFile)

            let topRows = try await DirectoryReader.read(workspace)
            let folderRows = try await DirectoryReader.read(folder)
            let nestedRows = try await DirectoryReader.read(nested)
            let siblingRows = try await DirectoryReader.read(prefixSibling)

            let topEntry = try #require(topRows.first { $0.name == "top.txt" })
            let folderEntry = try #require(topRows.first { $0.name == "Folder" })
            let prefixSiblingFolderEntry = try #require(topRows.first { $0.name == "Folder-2" })
            let linkOneEntry = try #require(topRows.first { $0.name == "link-one" })
            let linkTwoEntry = try #require(topRows.first { $0.name == "link-two" })
            let nestedFolderEntry = try #require(folderRows.first { $0.name == "Nested" })
            let deepEntry = try #require(nestedRows.first { $0.name == "deep.txt" })
            let siblingFileEntry = try #require(siblingRows.first { $0.name == "sibling.txt" })

            let nestedAndSibling = await ItemProperties.load(for: .multiple([
                deepEntry,
                nestedFolderEntry,
                folderEntry,
                siblingFileEntry,
                topEntry
            ]))
            #expect(nestedAndSibling.size == 690)

            let bothFoldersWithNested = await ItemProperties.load(for: .multiple([
                prefixSiblingFolderEntry,
                folderEntry,
                deepEntry
            ]))
            #expect(bothFoldersWithNested.size == 650)

            let symlinksOnly = await ItemProperties.load(for: .multiple([linkOneEntry, linkTwoEntry]))
            #expect(symlinksOnly.size == nil)

            let missingEntry = FileEntry(
                url: workspace.appending(path: "missing.txt"),
                name: "missing.txt",
                isFolder: false,
                isRegularFile: true,
                kind: "Plain Text",
                size: 10,
                modified: nil
            )
            let withMissing = await ItemProperties.load(for: .multiple([topEntry, missingEntry]))
            #expect(withMissing.size == nil)

            let innerPipe = folder.appending(path: "inner.fifo")
            let topPipe = workspace.appending(path: "top.fifo")
            #expect(mkfifo(innerPipe.path, 0o600) == 0)
            #expect(mkfifo(topPipe.path, 0o600) == 0)
            let updatedTopRows = try await DirectoryReader.read(workspace)
            let topPipeEntry = try #require(updatedTopRows.first { $0.name == "top.fifo" })

            let withInnerPipe = await ItemProperties.load(for: .multiple([topEntry, folderEntry]))
            #expect(withInnerPipe.size == 390)

            let withTopPipe = await ItemProperties.load(for: .multiple([topEntry, topPipeEntry]))
            #expect(withTopPipe.size == nil)
        }
    }
}
