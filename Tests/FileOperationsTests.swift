import AppKit
import Darwin
import Foundation
import Testing
@testable import FileExplorer

@MainActor
struct FileOperationsTests {
    @Test func creatingNewFoldersUsesUniqueNumberedDefaultsAndSkipsExistingItems() async throws {
        try await withFixture { root in
            let parent = root.appending(path: "A", directoryHint: .isDirectory)
            let existingFile = parent.appending(path: "New folder (3)")
            let danglingLink = parent.appending(path: "New folder (4)")
            let missingTarget = parent.appending(path: "missing-target")
            let fileBytes = Data("keep".utf8)
            try fileBytes.write(to: existingFile)
            try FileManager.default.createSymbolicLink(at: danglingLink, withDestinationURL: missingTarget)

            let first = try await FileOperations.createNewFolder(in: parent).get()
            let second = try await FileOperations.createNewFolder(in: parent).get()
            let third = try await FileOperations.createNewFolder(in: parent).get()

            #expect(first.lastPathComponent == "New folder")
            #expect(second.lastPathComponent == "New folder (2)")
            #expect(third.lastPathComponent == "New folder (5)")
            for url in [first, second, third] {
                #expect(url.hasDirectoryPath)
                #expect(try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
            }
            #expect(try Data(contentsOf: existingFile) == fileBytes)
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: danglingLink.path) == missingTarget.path)

            let missingParent = root.appending(path: "MissingParent", directoryHint: .isDirectory)
            let failure = await FileOperations.createNewFolder(in: missingParent)
            if case .failure(.filesystem) = failure {
            } else {
                Issue.record("Expected filesystem failure for missing parent, got \(failure)")
            }
        }
    }

    @Test func concurrentNewFolderCreationsProduceDistinctDirectoriesWithoutCollisions() async throws {
        try await withFixture { root in
            let parent = root.appending(path: "B", directoryHint: .isDirectory)
            let created = try await withThrowingTaskGroup(of: URL.self) { group in
                for _ in 0..<4 {
                    group.addTask {
                        try await FileOperations.createNewFolder(in: parent).get()
                    }
                }
                var urls: [URL] = []
                for try await url in group {
                    urls.append(url)
                }
                return urls
            }

            #expect(Set(created).count == 4)
            #expect(Set(created.map(\.lastPathComponent)) == ["New folder", "New folder (2)", "New folder (3)", "New folder (4)"])
            for url in created {
                #expect(try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true)
            }
        }
    }

    @Test func trashReportsEachFailureAndContinuesToMoveOtherItems() async throws {
        try await withFixture { root in
            let source = root.appending(path: "A")
            let trash = root.appending(path: "B")
            let blocked = source.appending(path: "blocked.txt")
            let missing = source.appending(path: "missing.txt")
            let movable = source.appending(path: "movable.txt")
            let bytes = Data("fixture".utf8)
            try bytes.write(to: blocked)
            try bytes.write(to: movable)
            let unavailable = POSIXError(.ENOTSUP)

            let results = await FileOperations.trash([blocked, missing, movable]) { item in
                if item == blocked { throw unavailable }
                try FileManager.default.moveItem(at: item, to: trash.appending(path: item.lastPathComponent))
            }

            #expect(results.map(\.source) == [blocked, missing, movable])
            #expect(results.first?.failure == unavailable.localizedDescription)
            #expect(results.first { $0.source == missing }?.failure != nil)
            #expect(results.last?.failure == nil)
            #expect(try filenames(in: source) == ["blocked.txt"])
            #expect(try Data(contentsOf: blocked) == bytes)
            #expect(try Data(contentsOf: trash.appending(path: "movable.txt")) == bytes)
        }
    }

    @Test func refreshingAfterTrashKeepsFailedRowsSelectedAndAvailableForRetry() async throws {
        try await withFixture { root in
            let source = root.appending(path: "A")
            let trash = root.appending(path: "B")
            let alias = root.appending(path: "alias", directoryHint: .isDirectory)
            let bytes = Data("fixture".utf8)
            try bytes.write(to: source.appending(path: "blocked.txt"))
            try bytes.write(to: source.appending(path: "movable.txt"))
            try bytes.write(to: source.appending(path: "unselected.txt"))
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: source)
            let session = BrowserSession()
            let otherWindow = BrowserSession { url in
                try await DirectoryReader.read(url.resolvingSymlinksInPath())
            }
            await session.visit(source).value
            await otherWindow.visit(alias).value
            let blocked = try #require(session.rows.first { $0.name == "blocked.txt" }?.url)
            let movable = try #require(session.rows.first { $0.name == "movable.txt" }?.url)
            session.selection = [blocked, movable]
            let unavailable = CocoaError(.fileWriteNoPermission)

            let operation = try #require(session.moveSelectionToTrash { sources in
                await FileOperations.trash(sources) { item in
                    if item == blocked { throw unavailable }
                    try FileManager.default.moveItem(at: item, to: trash.appending(path: item.lastPathComponent))
                }
            })
            #expect(session.isTrashing)
            #expect(!session.canMoveSelectionToTrash)
            await operation.value

            #expect(!session.isTrashing)
            #expect(session.rows.map(\.name) == ["blocked.txt", "unselected.txt"])
            #expect(otherWindow.rows.map(\.name) == ["blocked.txt", "unselected.txt"])
            #expect(session.selection == [blocked])
            #expect(session.canMoveSelectionToTrash)
            #expect(session.operationFailures.count == 1)
            #expect(session.operationFailures.first?.source == blocked)
            #expect(session.operationFailures.first?.kind == .trash(reason: unavailable.localizedDescription))
            #expect(try Data(contentsOf: blocked) == bytes)

            session.dismissOperationFailures(Set(session.operationFailures.map(\.id)))
            let retry = try #require(session.moveSelectionToTrash { sources in
                await FileOperations.trash(sources) { item in
                    try FileManager.default.moveItem(at: item, to: trash.appending(path: item.lastPathComponent))
                }
            })
            await retry.value

            #expect(!session.isTrashing)
            #expect(session.operationFailures.isEmpty)
            #expect(session.rows.map(\.name) == ["unselected.txt"])
            #expect(otherWindow.rows.map(\.name) == ["unselected.txt"])
            #expect(session.selection.isEmpty)
            #expect(try filenames(in: trash) == ["blocked.txt", "movable.txt"])
        }
    }

    @Test(arguments: [499_999_999, 500_000_000, Int.max])
    func trashOnlyShowsProgressForPendingSelectionsWithEnoughKnownRegularFileBytes(_ total: Int) async throws {
        try await withFixture { root in
            let directory = root.appending(path: "A", directoryHint: .isDirectory)
            for name in ["first.txt", "second.txt", "unknown.txt"] {
                try Data().write(to: directory.appending(path: name))
            }
            let session = BrowserSession { url in
                try await DirectoryReader.read(url).map { entry in
                    let size: Int? = switch entry.name {
                    case "first.txt": total - 200_000_000
                    case "second.txt": 200_000_000
                    case "unknown.txt": nil
                    default: Int.max
                    }
                    return FileEntry(url: entry.url, name: entry.name, isFolder: entry.isFolder,
                        isRegularFile: entry.isRegularFile, kind: entry.kind, size: size, modified: entry.modified)
                }
            }
            await session.visit(directory).value
            session.selection = Set(session.rows.map(\.url))
            let (release, continuation) = AsyncStream<Void>.makeStream()
            defer { continuation.finish() }
            let operation = try #require(session.moveSelectionToTrash { _ in
                for await _ in release {}
                return []
            })
            #expect(session.isTrashing)
            #expect(session.moveSelectionToTrash() == nil)
            #expect(!session.showsTrashProgress)
            try await Task.sleep(for: .milliseconds(650))
            #expect(session.showsTrashProgress == (total >= 500_000_000))
            session.close()
            #expect(!session.showsTrashProgress)
            continuation.finish()
            await operation.value
            #expect(!session.isTrashing)
        }
    }

    @Test func dismissingDisplayedFailuresLeavesNewerFailuresAvailable() async throws {
        try await withFixture { root in
            let directory = root.appending(path: "A", directoryHint: .isDirectory)
            let first = directory.appending(path: "first.txt")
            let second = directory.appending(path: "second.txt")
            try Data().write(to: first)
            try Data().write(to: second)
            let session = BrowserSession()
            await session.visit(directory).value
            session.reportClipboardFailure(for: [first], operation: .copy)
            let visible = Set(session.operationFailures.map(\.id))
            session.reportClipboardFailure(for: [second], operation: .move)

            session.dismissOperationFailures(visible)

            #expect(session.operationFailures.map(\.source) == [second])
        }
    }

    @Test func aRefreshFailureReportsTheFolderAndKeepsTheLastListingAfterCopy() async throws {
        try await withClipboardFixture { root, clipboard, _ in
            let source = root.appending(path: "A/new.txt")
            let directory = root.appending(path: "B", directoryHint: .isDirectory)
            let copied = directory.appending(path: source.lastPathComponent)
            let existing = directory.appending(path: "existing.txt")
            try Data("copy".utf8).write(to: source)
            try Data().write(to: existing)
            let denial = CocoaError(.fileReadNoPermission)
            let session = BrowserSession { url in
                if FileManager.default.fileExists(atPath: copied.path) { throw denial }
                return try await DirectoryReader.read(url)
            }
            await session.visit(directory).value
            let selection = session.selection
            try #require(clipboard.write([source], for: .copy))
            await session.paste(from: clipboard)?.value

            #expect(FileManager.default.fileExists(atPath: copied.path))
            #expect(session.error == nil)
            #expect(session.rows.map(\.name) == [existing.lastPathComponent])
            #expect(session.selection == selection)
            let failure = try #require(session.operationFailures.first)
            #expect(failure.source == session.directory)
            #expect(failure.kind == .refresh(reason: denial.localizedDescription))
        }
    }

    @Test func renamingAFileAndFolderPreservesTheirContents() async throws {
        try await withFixture { root in
            let directory = root.appending(path: "A", directoryHint: .isDirectory)
            let file = directory.appending(path: "report.txt")
            let folder = directory.appending(path: "Folder.v1", directoryHint: .isDirectory)
            let renamedFile = directory.appending(path: "draft #1.md")
            let renamedFolder = directory.appending(path: "Folder.v2", directoryHint: .isDirectory)
            let fileBytes = Data("report".utf8)
            let nestedBytes = Data("nested".utf8)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try nestedBytes.write(to: folder.appending(path: "inside.txt"))
            try fileBytes.write(to: file)

            #expect(await FileOperations.rename(file, to: "draft #1.md") == .success(renamedFile))
            #expect(await FileOperations.rename(folder, to: "Folder.v2") == .success(renamedFolder))
            #expect(try filenames(in: directory) == ["draft #1.md", "Folder.v2"])
            #expect(try Data(contentsOf: renamedFile) == fileBytes)
            #expect(try Data(contentsOf: renamedFolder.appending(path: "inside.txt")) == nestedBytes)
        }
    }

    @Test func renamingRejectsInvalidNamesWithoutChangingTheFolder() async throws {
        try await withFixture { root in
            let directory = root.appending(path: "A", directoryHint: .isDirectory)
            let source = directory.appending(path: "report.txt")
            let bytes = Data("report".utf8)
            try bytes.write(to: source)

            #expect(await FileOperations.rename(source, to: "") == .failure(.emptyName))
            #expect(await FileOperations.rename(source, to: "nested/name") == .failure(.invalidCharacter))
            #expect(await FileOperations.rename(source, to: "name\0suffix") == .failure(.invalidCharacter))
            #expect(await FileOperations.rename(source, to: ".") == .failure(.reservedName))
            #expect(await FileOperations.rename(source, to: "..") == .failure(.reservedName))
            #expect(try filenames(in: directory) == ["report.txt"])
            #expect(try Data(contentsOf: source) == bytes)
        }
    }

    @Test func renamingNeverReplacesAFileAHardLinkOrADanglingLink() async throws {
        try await withFixture { root in
            let directory = root.appending(path: "A", directoryHint: .isDirectory)
            let source = directory.appending(path: "report.txt")
            let sibling = directory.appending(path: "draft.txt")
            let hardLink = directory.appending(path: "hard-link.txt")
            let danglingLink = directory.appending(path: "dangling-link.txt")
            let missing = directory.appending(path: "missing.txt")
            let sourceBytes = Data("report".utf8)
            let siblingBytes = Data("draft".utf8)
            try sourceBytes.write(to: source)
            try siblingBytes.write(to: sibling)
            try FileManager.default.linkItem(at: source, to: hardLink)
            try FileManager.default.createSymbolicLink(at: danglingLink, withDestinationURL: missing)

            for target in [sibling, hardLink, danglingLink] {
                #expect(await FileOperations.rename(source, to: target.lastPathComponent) == .failure(.nameCollision))
            }

            #expect(try Data(contentsOf: source) == sourceBytes)
            #expect(try Data(contentsOf: sibling) == siblingBytes)
            #expect(try Data(contentsOf: hardLink) == sourceBytes)
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: danglingLink.path) == missing.path)
            #expect(try filenames(in: directory) == ["report.txt", "draft.txt", "hard-link.txt", "dangling-link.txt"])
        }
    }

    @Test func caseOnlyRenameUpdatesTheStoredSpellingAndTheSameNameLeavesItAlone() async throws {
        try await withFixture { root in
            let directory = root.appending(path: "A", directoryHint: .isDirectory)
            let source = directory.appending(path: "report.txt")
            let renamed = directory.appending(path: "Report.txt")
            let bytes = Data("report".utf8)
            try bytes.write(to: source)

            #expect(await FileOperations.rename(source, to: "report.txt") == .success(source))
            #expect(try filenames(in: directory) == ["report.txt"])
            #expect(await FileOperations.rename(source, to: "Report.txt") == .success(renamed))
            #expect(try filenames(in: directory) == ["Report.txt"])
            #expect(try Data(contentsOf: renamed) == bytes)
        }
    }

    @Test func progressUsesTheShortDelayOnlyAboveFiveHundredMegabytes() {
        typealias Presentation = BrowserSession.TransferPresentation
        #expect(Presentation.visibilityDelay(totalBytes: 500_000_001) == .milliseconds(500))
        #expect(Presentation.visibilityDelay(totalBytes: 500_000_000) == .seconds(2))
        #expect(Presentation.visibilityDelay(totalBytes: 499_999_999) == .seconds(2))
        #expect(Presentation.visibilityDelay(totalBytes: nil) == .seconds(2))
    }

    @Test func copyingAFileAndFolderPublishesTheirContentsAndKeepsTheSources() async throws {
        try await withFixture { root in
            let source = root.appending(path: "A")
            let destination = root.appending(path: "B")
            let file = source.appending(path: "notes.txt")
            let folder = source.appending(path: "Folder", directoryHint: .isDirectory)
            let nested = folder.appending(path: "Nested/inside.txt")
            let unrelated = destination.appending(path: ".file-explorer-copy-unrelated")
            let fileBytes = Data("notes".utf8)
            let nestedBytes = Data("nested contents".utf8)
            try FileManager.default.createDirectory(at: nested.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileBytes.write(to: file)
            try nestedBytes.write(to: nested)
            try Data("unrelated contents".utf8).write(to: unrelated)

            let results = await copyResults([file, folder], to: destination)

            #expect(results == [
                TransferResult(source: file, outcome: .transferred),
                TransferResult(source: folder, outcome: .transferred)
            ])
            let copiedFile = destination.appending(path: "notes.txt")
            #expect(try Data(contentsOf: copiedFile) == fileBytes)
            #expect(try Data(contentsOf: destination.appending(path: "Folder/Nested/inside.txt")) == nestedBytes)
            #expect(try Data(contentsOf: file) == fileBytes)
            #expect(try Data(contentsOf: nested) == nestedBytes)
            #expect(try Data(contentsOf: unrelated) == Data("unrelated contents".utf8))
            #expect(try filenames(in: destination) == [".file-explorer-copy-unrelated", "Folder", "notes.txt"])
        }
    }

    @Test func repeatedCopiesInTheSourceFolderUseNewNamesAndKeepExistingBytes() async throws {
        try await withFixture { root in
            let source = root.appending(path: "A")
            let file = source.appending(path: "report.txt")
            let first = source.appending(path: "report - copy.txt")
            let second = source.appending(path: "report - copy 2.txt")
            let original = Data("original".utf8)
            let edited = Data("edited duplicate".utf8)
            try original.write(to: file)

            #expect(await copyResults([file], to: source) == [TransferResult(source: file, outcome: .transferred)])
            #expect(try Data(contentsOf: first) == original)
            try edited.write(to: first)
            #expect(await copyResults([file], to: source) == [TransferResult(source: file, outcome: .transferred)])

            #expect(try Data(contentsOf: file) == original)
            #expect(try Data(contentsOf: first) == edited)
            #expect(try Data(contentsOf: second) == original)
            #expect(try filenames(in: source) == ["report.txt", "report - copy.txt", "report - copy 2.txt"])
        }
    }

    @Test func copyingADirectoryPreservesLinksAndMetadataAndReportsOnlyItsFileData() async throws {
        try await withFixture { root in
            let source = root.appending(path: "A")
            let destination = root.appending(path: "B")
            let folder = source.appending(path: "Example.app", directoryHint: .isDirectory)
            let file = folder.appending(path: "payload")
            let link = folder.appending(path: "link")
            let dangling = source.appending(path: "dangling")
            let target = root.appending(path: "C/target")
            let bytes = Data("data".utf8)
            let attribute = Data("annotation".utf8)
            let modified = Date(timeIntervalSince1970: 1_000_000)
            let manager = FileManager.default
            try manager.createDirectory(at: folder, withIntermediateDirectories: false)
            try bytes.write(to: file)
            try manager.createSymbolicLink(at: link, withDestinationURL: file)
            try manager.createSymbolicLink(at: dangling, withDestinationURL: target)
            try manager.setAttributes([.modificationDate: modified, .posixPermissions: 0o640], ofItemAtPath: file.path)
            try #require(attribute.withUnsafeBytes {
                setxattr(file.path, "local.fileexplorer.test", $0.baseAddress, $0.count, 0, 0) == 0
            })

            let batch = TransferBatch(operation: .copy, sources: [folder, dangling], destination: destination)
            let events = await collect(FileOperations.transfer(TransferJob(batch)))

            #expect(events.contains {
                if case .prepared(totalBytes: 4, progress: .bytes(copied: 0, total: 4)) = $0 { return true }
                return false
            })
            #expect(events.contains {
                if case .progress(.bytes(copied: 4, total: 4)) = $0 { return true }
                return false
            })
            let copied = destination.appending(path: "Example.app/payload")
            let copiedAttributes = try manager.attributesOfItem(atPath: copied.path)
            #expect(try Data(contentsOf: copied) == bytes)
            #expect(copiedAttributes[.modificationDate] as? Date == modified)
            #expect(copiedAttributes[.posixPermissions] as? Int == 0o640)
            var copiedAttribute = Data(count: attribute.count)
            let count = copiedAttribute.withUnsafeMutableBytes {
                getxattr(copied.path, "local.fileexplorer.test", $0.baseAddress, $0.count, 0, 0)
            }
            #expect(count == attribute.count)
            #expect(copiedAttribute == attribute)
            #expect(try manager.destinationOfSymbolicLink(atPath: destination.appending(path: "Example.app/link").path) == file.path)
            #expect(try manager.destinationOfSymbolicLink(atPath: destination.appending(path: "dangling").path) == target.path)
        }
    }

    @Test func cancelingDuringACopyWritePreservesSourcesAndOtherQueuedWork() async throws {
        try await withFixture { root in
            let file = root.appending(path: "A/large.bin")
            let next = root.appending(path: "A/next.txt")
            let queued = root.appending(path: "C/queued.txt")
            let destination = root.appending(path: "B")
            let unrelated = destination.appending(path: ".file-explorer-copy-unrelated")
            let fileBytes = Data(repeating: 0x52, count: 8 * 1024 * 1024)
            let otherBytes = Data("fixture".utf8)
            try fileBytes.write(to: file)
            for item in [next, queued, unrelated] { try otherBytes.write(to: item) }

            let gate = TransferGate()
            let active = TransferJob(TransferBatch(operation: .copy, sources: [file, next], destination: destination))
            let activeEvents = FileOperations.transfer(active, observe: { event in
                if case .progress(.bytes) = event { gate.hold() }
            })
            defer { gate.release() }
            try #require(await gate.waitUntilHeld())
            let waiting = TransferJob(TransferBatch(operation: .copy, sources: [queued], destination: destination))
            let waitingEvents = FileOperations.transfer(waiting)
            #expect(!waiting.isActive)
            let competitor = destination.appending(path: file.lastPathComponent)
            try otherBytes.write(to: competitor)
            let manager = FileManager.default
            let staging = try manager.contentsOfDirectory(at: destination, includingPropertiesForKeys: [.isDirectoryKey])
            let stagedDirectory = try #require(staging.first {
                (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            })
            let stagedFile = try #require(manager.contentsOfDirectory(at: stagedDirectory, includingPropertiesForKeys: nil).first)
            try #require(chflags(stagedFile.path, UInt32(UF_IMMUTABLE)) == 0)
            defer { _ = lchflags(stagedFile.path, 0) }

            #expect(active.cancel())
            gate.release()
            let canceled = await collect(activeEvents)
            let completed = await collect(waitingEvents)

            #expect(canceled.contains {
                guard case let .progress(.bytes(copied, total)) = $0 else { return false }
                return copied > 0 && copied < total
            })
            #expect(results(in: canceled).isEmpty)
            #expect(results(in: completed) == [TransferResult(source: queued, outcome: .transferred)])
            #expect(try Data(contentsOf: file) == fileBytes)
            #expect(try Data(contentsOf: next) == otherBytes)
            #expect(try Data(contentsOf: competitor) == otherBytes)
            #expect(try Data(contentsOf: unrelated) == otherBytes)
            #expect(try Data(contentsOf: destination.appending(path: queued.lastPathComponent)) == otherBytes)
            #expect(try filenames(in: destination) == [competitor.lastPathComponent, unrelated.lastPathComponent, queued.lastPathComponent])
        }
    }

    @Test func cancelingImmediatelyAfterCopyPublicationKeepsThatCopyAndSkipsTheNextItem() async throws {
        try await withFixture { root in
            let first = root.appending(path: "A/first.txt")
            let second = root.appending(path: "A/second.txt")
            let destination = root.appending(path: "B")
            let bytes = Data("fixture".utf8)
            try bytes.write(to: first)
            try bytes.write(to: second)
            let job = TransferJob(TransferBatch(operation: .copy, sources: [first, second], destination: destination))

            let events = await collect(FileOperations.transfer(job, observe: { event in
                if case .itemFinished = event { job.cancel() }
            }))

            #expect(results(in: events) == [TransferResult(source: first, outcome: .transferred)])
            #expect(try filenames(in: destination) == [first.lastPathComponent])
            #expect(try Data(contentsOf: destination.appending(path: first.lastPathComponent)) == bytes)
            #expect(try Data(contentsOf: first) == bytes)
            #expect(try Data(contentsOf: second) == bytes)
        }
    }

    @Test func sameFolderCopiesThroughASymlinkPreserveDottedFoldersPackagesAndHiddenNames() async throws {
        try await withFixture { root in
            let source = root.appending(path: "A", directoryHint: .isDirectory)
            let alias = root.appending(path: "Alias", directoryHint: .isDirectory)
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: source)
            let cases = [
                ("Folder.v1", "Folder.v1 - copy", "inside.txt"),
                ("Example.app", "Example - copy.app", "Contents/Info.plist"),
                (".hidden", ".hidden - copy", nil),
                (".hidden.txt", ".hidden - copy.txt", nil)
            ]

            for (name, duplicateName, nestedName) in cases {
                let item = source.appending(path: name)
                let copied = source.appending(path: duplicateName)
                let contents = Data(name.utf8)
                let original = nestedName.map { item.appending(path: $0) } ?? item
                let duplicate = nestedName.map { copied.appending(path: $0) } ?? copied
                try FileManager.default.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
                try contents.write(to: original)

                #expect(await copyResults([item], to: alias) == [TransferResult(source: item, outcome: .transferred)])

                #expect(try Data(contentsOf: original) == contents)
                #expect(try Data(contentsOf: duplicate) == contents)
            }
        }
    }

    @Test func anItemPublishedByPasteDoesNotBecomeASourceInTheSameBatch() async throws {
        try await withFixture { root in
            let folder = root.appending(path: "A")
            let file = folder.appending(path: "report.txt")
            let missing = folder.appending(path: "report - copy.txt")
            try Data("original".utf8).write(to: file)

            let results = await copyResults([file, missing], to: folder)

            try #require(results.count == 2)
            #expect(results[0] == TransferResult(source: file, outcome: .transferred))
            guard case .failure(.filesystem) = results[1].outcome else {
                Issue.record("A missing file in the batch must report failure even if an earlier copy produces its name.")
                return
            }
            #expect(results[1].source == missing)
            #expect(try filenames(in: folder) == ["report.txt", "report - copy.txt"])
        }
    }

    @Test func aDanglingLinkAtTheDestinationStillCollides() async throws {
        try await withFixture { root in
            let source = root.appending(path: "A/notes.txt")
            let destination = root.appending(path: "B")
            let link = destination.appending(path: "notes.txt")
            let target = root.appending(path: "missing.txt")
            try Data("source".utf8).write(to: source)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

            let results = await copyResults([source], to: destination)

            #expect(results == [TransferResult(source: source, outcome: .failure(.nameCollision))])
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == target.path)
            #expect(!FileManager.default.fileExists(atPath: target.path))
        }
    }

    @Test func matchingNamesFollowTheDestinationVolumesCaseSemantics() async throws {
        try await withFixture { root in
            let source = root.appending(path: "A/Notes.txt")
            let destination = root.appending(path: "B")
            let existing = destination.appending(path: "notes.txt")
            let sourceBytes = Data("source".utf8)
            let existingBytes = Data("existing".utf8)
            try sourceBytes.write(to: source)
            try existingBytes.write(to: existing)
            let volume = try destination.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
            let caseSensitive = try #require(volume.volumeSupportsCaseSensitiveNames as Bool?)

            let results = await copyResults([source], to: destination)

            if caseSensitive {
                #expect(results == [TransferResult(source: source, outcome: .transferred)])
                #expect(try Data(contentsOf: destination.appending(path: "Notes.txt")) == sourceBytes)
            } else {
                let result = try #require(results.first)
                guard case let .replacementRequired(request) = result.outcome else {
                    Issue.record("Expected a replacement request for the existing file.")
                    return
                }
                #expect(request.source == source)
                #expect(request.destination == destination)
            }
            #expect(try Data(contentsOf: existing) == existingBytes)
            #expect(try Data(contentsOf: source) == sourceBytes)
            #expect(try filenames(in: destination) == (caseSensitive ? ["Notes.txt", "notes.txt"] : ["notes.txt"]))
        }
    }

    @Test func copyContinuesPastConflictsAndEachDecisionUsesTheOriginalPasteDestination() async throws {
        try await withClipboardFixture { root, clipboard, _ in
            let destination = root.appending(path: "B", directoryHint: .isDirectory)
            let other = root.appending(path: "C", directoryHint: .isDirectory)
            let sources = ["keep.txt", "new.txt", "replace.txt"].map { root.appending(path: "A/\($0)") }
            let outputs = sources.map { destination.appending(path: $0.lastPathComponent) }
            let original = Data("existing destination".utf8)
            let copied = Data("original source".utf8)
            for source in sources { try copied.write(to: source) }
            try original.write(to: outputs[0])
            try original.write(to: outputs[2])
            try #require(clipboard.write(sources, for: .copy))
            let session = BrowserSession()
            await session.visit(destination).value

            await session.paste(from: clipboard)?.value

            let first = try #require(session.copyReplacement)
            #expect(first.source == sources[0])
            #expect(try Data(contentsOf: outputs[1]) == copied)
            #expect(try Data(contentsOf: outputs[0]) == original)
            #expect(try Data(contentsOf: outputs[2]) == original)
            #expect(session.resolveCopyReplacement(first, replace: false) == nil)
            #expect(session.operationFailures.isEmpty)

            let second = try #require(session.copyReplacement)
            #expect(second.source == sources[2])
            #expect(session.resolveCopyReplacement(first, replace: true) == nil)
            await session.visit(other).value
            try #require(clipboard.write([sources[0]], for: .copy))
            let replace = try #require(session.resolveCopyReplacement(second, replace: true))
            await replace.value

            #expect(session.copyReplacement == nil)
            #expect(session.operationFailures.isEmpty)
            #expect(session.directory == other)
            #expect(try filenames(in: other).isEmpty)
            #expect(try filenames(in: destination) == Set(sources.map(\.lastPathComponent)))
            #expect(try Data(contentsOf: outputs[0]) == original)
            #expect(try Data(contentsOf: outputs[2]) == copied)
            for source in sources { #expect(try Data(contentsOf: source) == copied) }
        }
    }

    @Test func changingTheDestinationInPlaceWhileConfirmationIsPendingPreservesItsNewBytes() async throws {
        try await withClipboardFixture { root, clipboard, _ in
            let source = root.appending(path: "A/notes.txt")
            let destination = root.appending(path: "B", directoryHint: .isDirectory)
            let output = destination.appending(path: "notes.txt")
            let sourceBytes = Data("source".utf8)
            let newBytes = Data("latest".utf8)
            try sourceBytes.write(to: source)
            try Data("before".utf8).write(to: output)
            try #require(clipboard.write([source], for: .copy))
            let session = BrowserSession()
            await session.visit(destination).value
            await session.paste(from: clipboard)?.value
            let request = try #require(session.copyReplacement)

            try newBytes.write(to: output)
            await session.resolveCopyReplacement(request, replace: true)?.value

            let failure = try #require(session.operationFailures.first)
            #expect(failure.source == source)
            #expect(failure.kind == .paste(operation: .copy, destination: destination, reason: .replacementDestinationChanged))
            #expect(session.copyReplacement == nil)
            #expect(try Data(contentsOf: output) == newBytes)
            #expect(try Data(contentsOf: source) == sourceBytes)
            #expect(try filenames(in: destination) == ["notes.txt"])
        }
    }

    @Test func approvalCannotReplaceAFileInADifferentFolderOrCopyAChangedSource() async throws {
        try await withFixture { root in
            let source = root.appending(path: "A/notes.txt")
            let original = root.appending(path: "B", directoryHint: .isDirectory)
            let other = root.appending(path: "C", directoryHint: .isDirectory)
            let alias = root.appending(path: "Alias", directoryHint: .isDirectory)
            let sourceBytes = Data("source".utf8)
            let existing = Data("existing".utf8)
            let originalFile = original.appending(path: "notes.txt")
            let otherFile = other.appending(path: "notes.txt")
            let manager = FileManager.default
            try sourceBytes.write(to: source)
            try existing.write(to: originalFile)
            try manager.linkItem(at: originalFile, to: otherFile)
            try manager.createSymbolicLink(at: alias, withDestinationURL: original)

            let request = try await copyReplacement(from: source, to: alias)
            try manager.removeItem(at: alias)
            try manager.createSymbolicLink(at: alias, withDestinationURL: other)
            let wrongFolder = await collect(FileOperations.transfer(TransferJob(replacing: request)))
            #expect(results(in: wrongFolder) == [TransferResult(source: source, outcome: .failure(.replacementDestinationChanged))])

            let second = try await copyReplacement(from: source, to: other)
            try Data("new source".utf8).write(to: source, options: .atomic)
            let wrongSource = await collect(FileOperations.transfer(TransferJob(replacing: second)))
            #expect(results(in: wrongSource) == [TransferResult(source: source, outcome: .failure(.replacementSourceChanged))])
            #expect(try Data(contentsOf: originalFile) == existing)
            #expect(try Data(contentsOf: otherFile) == existing)
            #expect(try filenames(in: original) == ["notes.txt"])
            #expect(try filenames(in: other) == ["notes.txt"])
        }
    }

    @Test func aReplacementThatCannotPublishPreservesTheExistingFileAndDiscardsItsStaging() async throws {
        try await withFixture { root in
            let source = root.appending(path: "A/notes.txt")
            let destination = root.appending(path: "B", directoryHint: .isDirectory)
            let output = destination.appending(path: "notes.txt")
            let existing = Data("existing".utf8)
            let sourceBytes = Data("source".utf8)
            try sourceBytes.write(to: source)
            try existing.write(to: output)
            try #require(chflags(output.path, UInt32(UF_IMMUTABLE)) == 0)
            defer { _ = chflags(output.path, 0) }
            let request = try await copyReplacement(from: source, to: destination)

            let events = await collect(FileOperations.transfer(TransferJob(replacing: request)))

            let result = try #require(results(in: events).first)
            guard case .failure(.filesystem) = result.outcome else {
                Issue.record("Expected a filesystem error when publishing to an immutable destination.")
                return
            }
            #expect(try Data(contentsOf: output) == existing)
            #expect(try Data(contentsOf: source) == sourceBytes)
            #expect(try filenames(in: destination) == ["notes.txt"])
        }
    }

    @Test func cancellationDuringReplacementStagingPreservesBothFiles() async throws {
        try await withFixture { root in
            let source = root.appending(path: "A/notes.txt")
            let destination = root.appending(path: "B", directoryHint: .isDirectory)
            let output = destination.appending(path: "notes.txt")
            let existing = Data("existing".utf8)
            let sourceBytes = Data(repeating: 7, count: 1_000_000)
            try sourceBytes.write(to: source)
            try existing.write(to: output)
            let request = try await copyReplacement(from: source, to: destination)
            let job = TransferJob(replacing: request)

            let events = await collect(FileOperations.transfer(job, observe: { event in
                if case .progress(.bytes) = event { job.cancel() }
            }))

            #expect(events.contains {
                if case .progress(.bytes) = $0 { return true }
                return false
            })
            #expect(results(in: events).isEmpty)
            #expect(try Data(contentsOf: output) == existing)
            #expect(try Data(contentsOf: source) == sourceBytes)
            #expect(try filenames(in: destination) == ["notes.txt"])
        }
    }

    @Test func anExternalHardLinkArrivingDuringPublicationKeepsItsLinksAndBytes() async throws {
        try await withFixture { root in
            let source = root.appending(path: "A/notes.txt")
            let destination = root.appending(path: "B", directoryHint: .isDirectory)
            let output = destination.appending(path: "notes.txt")
            let external = root.appending(path: "C/external.txt")
            let previous = root.appending(path: "C/previous.txt")
            let existing = Data("existing".utf8)
            let sourceBytes = Data("source".utf8)
            let externalBytes = Data("external".utf8)
            try sourceBytes.write(to: source)
            try existing.write(to: output)
            try externalBytes.write(to: external)
            let request = try await copyReplacement(from: source, to: destination)
            let manager = FileManager.default

            let events = await collect(FileOperations.transfer(TransferJob(replacing: request), beforeReplacementPublication: {
                try? FileManager.default.moveItem(at: output, to: previous)
                try? FileManager.default.linkItem(at: external, to: output)
            }))

            #expect(results(in: events) == [TransferResult(source: source, outcome: .failure(.replacementDestinationChanged))])
            #expect(try Data(contentsOf: previous) == existing)
            #expect(try Data(contentsOf: output) == externalBytes)
            #expect(try Data(contentsOf: external) == externalBytes)
            #expect(try Data(contentsOf: source) == sourceBytes)
            let info = try manager.attributesOfItem(atPath: external.path)
            #expect(info[.referenceCount] as? Int == 2)
            #expect(try filenames(in: destination) == ["notes.txt"])
        }
    }

    @Test func aDestinationInsideTheSourceIsRejectedThroughBothItsPathAndASymlink() async throws {
        try await withFixture { root in
            let source = root.appending(path: "A", directoryHint: .isDirectory)
            let nested = source.appending(path: "Nested", directoryHint: .isDirectory)
            let alias = root.appending(path: "B/Alias", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: nested)

            for operation in [TransferOperation.copy, .move] {
                for destination in [nested, alias] {
                    let results = await transferResults(operation, [source], to: destination)
                    #expect(results == [TransferResult(source: source, outcome: .failure(.destinationInsideSource))])
                }
            }
            #expect(try filenames(in: source) == ["Nested"])
            #expect(try filenames(in: nested).isEmpty)
        }
    }

    @Test func aMissingSourceReportsFailureAndTheBatchCopiesTheNextFile() async throws {
        try await withFixture { root in
            let missing = root.appending(path: "A/missing.txt")
            let file = root.appending(path: "A/next.txt")
            let destination = root.appending(path: "B")
            let bytes = Data("next".utf8)
            try bytes.write(to: file)

            let batch = TransferBatch(operation: .copy, sources: [missing, file], destination: destination)
            let events = await collect(FileOperations.transfer(TransferJob(batch)))
            let results = results(in: events)
            #expect(events.contains {
                if case .prepared(totalBytes: nil, progress: .indeterminate) = $0 { return true }
                return false
            })
            #expect(!events.contains {
                if case .progress(.bytes) = $0 { return true }
                return false
            })

            try #require(results.count == 2)
            guard case let .failure(.filesystem(reason)) = results[0].outcome else {
                Issue.record("The missing source needs a named failure.")
                return
            }
            #expect(results[0].source == missing)
            #expect(!reason.isEmpty)
            #expect(results[1] == TransferResult(source: file, outcome: .transferred))
            #expect(try Data(contentsOf: destination.appending(path: "next.txt")) == bytes)
            #expect(try Data(contentsOf: file) == bytes)
            #expect(try filenames(in: destination) == ["next.txt"])
        }
    }

    @Test func queuedCopiesKeepBothBatchesFailuresAndTheFirstPublishedBytes() async throws {
        try await withClipboardFixture { root, clipboard, _ in
            let first = root.appending(path: "A/notes.txt")
            let second = root.appending(path: "C/notes.txt")
            let missing = root.appending(path: "A/missing.txt")
            let destination = root.appending(path: "B", directoryHint: .isDirectory)
            let firstBytes = Data("first".utf8)
            try firstBytes.write(to: first)
            try Data("second".utf8).write(to: second)
            let session = BrowserSession()
            await session.visit(destination).value

            try #require(clipboard.write([first, missing], for: .copy))
            let firstPaste = try #require(session.paste(from: clipboard))
            try #require(clipboard.write([second], for: .copy))
            let secondPaste = try #require(session.paste(from: clipboard))
            await secondPaste.value
            await firstPaste.value

            let failures = session.operationFailures
            #expect(failures.count == 1)
            let missingFile = try #require(failures.first { $0.source == missing })
            guard case let .paste(.copy, target, .filesystem(reason)) = missingFile.kind else {
                Issue.record("Expected a missing source failure.")
                return
            }
            #expect(target == destination)
            #expect(!reason.isEmpty)
            let replacement = try #require(session.copyReplacement)
            #expect(replacement.source == second)
            #expect(replacement.destination == destination)
            #expect(try Data(contentsOf: destination.appending(path: "notes.txt")) == firstBytes)
        }
    }

    @Test func aVisitReadingThePasteDestinationShowsThePublishedCopyAndKeepsHistory() async throws {
        try await withClipboardFixture { root, clipboard, _ in
            let source = root.appending(path: "A", directoryHint: .isDirectory)
            let destination = root.appending(path: "B", directoryHint: .isDirectory)
            let file = source.appending(path: "copied.txt")
            let original = destination.appending(path: "original.txt")
            try Data("copy".utf8).write(to: file)
            try Data("destination".utf8).write(to: original)
            let gate = SecondReadGate()
            let session = BrowserSession { url in
                let rows = try await DirectoryReader.read(url)
                if url == destination { await gate.holdSecondRead() }
                return rows
            }
            await session.visit(source).value
            await session.visit(destination).value
            let selection = session.selection
            #expect(session.selectedEntry?.name == original.lastPathComponent)

            let navigation = session.visit(destination)
            await gate.waitUntilHeld()
            try #require(clipboard.write([file], for: .copy))
            let paste = try #require(session.paste(from: clipboard))
            await paste.value
            #expect(session.rows.map(\.name) == ["copied.txt", "original.txt"])
            #expect(session.selection == selection)
            await gate.release()
            await navigation.value

            #expect(session.directory == destination)
            #expect(session.rows.map(\.name) == ["copied.txt", "original.txt"])
            #expect(session.selectedEntry?.name == "copied.txt")
            #expect(!session.canGoForward)
            await session.back()?.value
            #expect(session.directory == source)
            #expect(!session.canGoBack)
            #expect(session.canGoForward)
        }
    }

    @Test func aLatePasteRefreshKeepsTheNewerDirectoryAndSelection() async throws {
        try await withClipboardFixture { root, clipboard, _ in
            let source = root.appending(path: "A/copied.txt")
            let destination = root.appending(path: "B", directoryHint: .isDirectory)
            let next = root.appending(path: "C", directoryHint: .isDirectory)
            let nextFile = next.appending(path: "other.txt")
            try Data("copy".utf8).write(to: source)
            try Data("other".utf8).write(to: nextFile)
            let gate = SecondReadGate()
            let session = BrowserSession { url in
                let rows = try await DirectoryReader.read(url)
                if url == destination { await gate.holdSecondRead() }
                return rows
            }
            await session.visit(destination).value

            try #require(clipboard.write([source], for: .copy))
            let paste = try #require(session.paste(from: clipboard))
            await gate.waitUntilHeld()
            await session.visit(next).value
            let selection = session.selection
            await gate.release()
            await paste.value

            #expect(session.directory == next)
            #expect(session.rows.map(\.name) == ["other.txt"])
            #expect(session.selectedEntry?.name == nextFile.lastPathComponent)
            #expect(session.selection == selection)
            await session.back()?.value
            #expect(session.directory == destination)
            #expect(session.rows.map(\.name) == ["copied.txt"])
        }
    }

    @Test func aSameVolumeMovePreservesFileFolderAndLinkContentsAtTheirNewLocations() async throws {
        try await withFixture { root in
            let source = root.appending(path: "A")
            let destination = root.appending(path: "B")
            let file = source.appending(path: "file.txt")
            let folder = source.appending(path: "Folder", directoryHint: .isDirectory)
            let nested = folder.appending(path: "nested.txt")
            let link = source.appending(path: "Link")
            let target = root.appending(path: "C/target.txt")
            let bytes = Data("file bytes".utf8)
            let nestedBytes = Data("nested bytes".utf8)
            let targetBytes = Data("target bytes".utf8)
            let manager = FileManager.default
            try manager.createDirectory(at: folder, withIntermediateDirectories: false)
            try bytes.write(to: file)
            try nestedBytes.write(to: nested)
            try targetBytes.write(to: target)
            try manager.createSymbolicLink(at: link, withDestinationURL: target)
            let inode = try manager.attributesOfItem(atPath: file.path)[.systemFileNumber] as? NSNumber

            let results = await transferResults(.move, [file, folder, link], to: destination)

            #expect(results == [file, folder, link].map { TransferResult(source: $0, outcome: .transferred) })
            #expect(try filenames(in: source).isEmpty)
            #expect(try filenames(in: destination) == ["file.txt", "Folder", "Link"])
            let movedFile = destination.appending(path: "file.txt")
            #expect(try Data(contentsOf: movedFile) == bytes)
            #expect(try manager.attributesOfItem(atPath: movedFile.path)[.systemFileNumber] as? NSNumber == inode)
            #expect(try Data(contentsOf: destination.appending(path: "Folder/nested.txt")) == nestedBytes)
            #expect(try manager.destinationOfSymbolicLink(atPath: destination.appending(path: "Link").path) == target.path)
            #expect(try Data(contentsOf: target) == targetBytes)
        }
    }

    @Test func movingToAnExistingNameOrTheSourceFolderKeepsBothFilesIntact() async throws {
        try await withFixture { root in
            let source = root.appending(path: "A/notes.txt")
            let destination = root.appending(path: "B")
            let existing = destination.appending(path: "notes.txt")
            let alias = root.appending(path: "C/Alias")
            let sourceBytes = Data("source".utf8)
            let destinationBytes = Data("destination".utf8)
            try sourceBytes.write(to: source)
            try destinationBytes.write(to: existing)
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: source.deletingLastPathComponent())

            for folder in [destination, source.deletingLastPathComponent(), alias] {
                #expect(await transferResults(.move, [source], to: folder) == [TransferResult(source: source, outcome: .failure(.nameCollision))])
            }

            #expect(try Data(contentsOf: source) == sourceBytes)
            #expect(try Data(contentsOf: existing) == destinationBytes)
            #expect(try filenames(in: source.deletingLastPathComponent()) == ["notes.txt"])
            #expect(try filenames(in: destination) == ["notes.txt"])
        }
    }

    @Test func aCrossVolumeMoveLeavesSourceAndDestinationIntact() async throws {
        try await withFixture { root in
            let source = root.appending(path: "A/notes.txt")
            let destination = root.appending(path: "B")
            let existing = destination.appending(path: "existing.txt")
            let sourceBytes = Data("source".utf8)
            let destinationBytes = Data("destination".utf8)
            try sourceBytes.write(to: source)
            try destinationBytes.write(to: existing)

            let results = await transferResults(.move, [source], to: destination, onSameVolume: { _, _ in false })

            #expect(results == [TransferResult(source: source, outcome: .failure(.crossVolume))])
            #expect(try Data(contentsOf: source) == sourceBytes)
            #expect(try Data(contentsOf: existing) == destinationBytes)
            #expect(try filenames(in: destination) == ["existing.txt"])
        }
    }

    @Test func replacingACutWithFileURLsCopiesTheReplacementAndClearsThePendingRows() async throws {
        try await withClipboardFixture { root, clipboard, board in
            let cut = root.appending(path: "A/cut.txt")
            let replacement = root.appending(path: "C/replacement.txt")
            let destination = root.appending(path: "B")
            let cutBytes = Data("cut bytes".utf8)
            let replacementBytes = Data("replacement bytes".utf8)
            try cutBytes.write(to: cut)
            try replacementBytes.write(to: replacement)
            let session = BrowserSession()
            await session.visit(destination).value
            try #require(clipboard.write([cut], for: .move))
            #expect(clipboard.pendingURLs == [cut])

            board.clearContents()
            try #require(board.writeObjects([replacement as NSURL]))
            let paste = try #require(session.paste(from: clipboard))
            await paste.value

            #expect(clipboard.pendingURLs.isEmpty)
            #expect(session.operationFailures.isEmpty)
            #expect(try filenames(in: destination) == ["replacement.txt"])
            #expect(try Data(contentsOf: destination.appending(path: "replacement.txt")) == replacementBytes)
            #expect(try Data(contentsOf: replacement) == replacementBytes)
            #expect(try Data(contentsOf: cut) == cutBytes)
        }
    }

    @Test func aMoveRefreshesBothWindowsAndRetryMovesOnlyTheFailedItem() async throws {
        try await withClipboardFixture { root, clipboard, _ in
            let source = root.appending(path: "A")
            let destination = root.appending(path: "B")
            let moved = source.appending(path: "moved.txt")
            let blocked = source.appending(path: "blocked.txt")
            let collision = destination.appending(path: "blocked.txt")
            let alias = root.appending(path: "C/Source Alias", directoryHint: .isDirectory)
            let movedBytes = Data("moved bytes".utf8)
            let blockedBytes = Data("blocked bytes".utf8)
            let collisionBytes = Data("existing bytes".utf8)
            try movedBytes.write(to: moved)
            try blockedBytes.write(to: blocked)
            try collisionBytes.write(to: collision)
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: source)
            let sourceWindow = BrowserSession()
            let aliasWindow = BrowserSession { url in
                try await DirectoryReader.read(url.resolvingSymlinksInPath())
            }
            let destinationWindow = BrowserSession()
            await sourceWindow.visit(source).value
            await aliasWindow.visit(alias).value
            await destinationWindow.visit(destination).value
            #expect(aliasWindow.directory == alias.standardizedFileURL)
            #expect(aliasWindow.rows.map(\.name) == ["blocked.txt", "moved.txt"])
            let blockedRow = try #require(sourceWindow.rows.first { $0.name == "blocked.txt" })
            let destinationSelection = destinationWindow.selection
            sourceWindow.selection = Set(sourceWindow.rows.map(\.url))
            try #require(clipboard.write(sourceWindow.selectedURLs, for: .move))

            let paste = try #require(destinationWindow.paste(from: clipboard))
            #expect(destinationWindow.paste(from: clipboard) == nil)
            await paste.value

            #expect(clipboard.pendingURLs == [blockedRow.url])
            #expect(sourceWindow.rows.map(\.name) == ["blocked.txt"])
            #expect(sourceWindow.selection == [blockedRow.url])
            #expect(aliasWindow.rows.map(\.name) == ["blocked.txt"])
            #expect(destinationWindow.rows.map(\.name) == ["blocked.txt", "moved.txt"])
            #expect(destinationWindow.selection == destinationSelection)
            let failure = try #require(destinationWindow.operationFailures.first)
            let target = try #require(destinationWindow.directory)
            #expect(destinationWindow.operationFailures.count == 1)
            #expect(failure.source == blockedRow.url)
            #expect(failure.kind == .paste(operation: .move, destination: target, reason: .nameCollision))
            #expect(try Data(contentsOf: destination.appending(path: "moved.txt")) == movedBytes)
            #expect(try Data(contentsOf: collision) == collisionBytes)
            #expect(try Data(contentsOf: blocked) == blockedBytes)

            try FileManager.default.removeItem(at: collision)
            destinationWindow.dismissOperationFailures([failure.id])
            let retry = try #require(destinationWindow.paste(from: clipboard))
            await retry.value

            #expect(sourceWindow.rows.isEmpty)
            #expect(aliasWindow.rows.isEmpty)
            #expect(try filenames(in: source).isEmpty)
            #expect(try Data(contentsOf: collision) == blockedBytes)
            #expect(try Data(contentsOf: destination.appending(path: "moved.txt")) == movedBytes)
            #expect(destinationWindow.operationFailures.isEmpty)
            #expect(clipboard.pendingURLs.isEmpty)
            #expect(destinationWindow.paste(from: clipboard) == nil)
        }
    }

    @Test func finishingAnOlderMoveKeepsTheNewerCutAvailable() async throws {
        try await withClipboardFixture { root, clipboard, _ in
            let first = root.appending(path: "A/first.txt")
            let second = root.appending(path: "A/second.txt")
            let destination = root.appending(path: "B")
            try Data("first".utf8).write(to: first)
            let bytes = Data("second".utf8)
            try bytes.write(to: second)
            let session = BrowserSession()
            await session.visit(destination).value
            try #require(clipboard.write([first], for: .move))
            let paste = try #require(session.paste(from: clipboard))
            try #require(clipboard.write([second], for: .move))
            await paste.value

            #expect(clipboard.pendingURLs == [second])
            let secondPaste = try #require(session.paste(from: clipboard))
            await secondPaste.value

            #expect(session.rows.map(\.name) == ["first.txt", "second.txt"])
            #expect(try filenames(in: root.appending(path: "A")).isEmpty)
            #expect(try Data(contentsOf: destination.appending(path: "second.txt")) == bytes)
        }
    }

    @Test func cancelingADisplayedMoveKeepsCompletedItemsAndAllowsRetryingTheRestOfTheCut() async throws {
        try await withClipboardFixture { root, clipboard, _ in
            let source = root.appending(path: "A")
            let destination = root.appending(path: "B")
            let first = source.appending(path: "first.txt")
            let second = source.appending(path: "second.txt")
            let bytes = Data("fixture".utf8)
            try bytes.write(to: first)
            try bytes.write(to: second)
            let sourceSession = BrowserSession()
            let gate = TransferGate()
            defer { gate.release() }
            let destinationSession = BrowserSession()
            await sourceSession.visit(source).value
            await destinationSession.visit(destination).value
            try #require(clipboard.write([first, second], for: .move))
            let paste = try #require(destinationSession.paste(from: clipboard) { job in
                FileOperations.transfer(job, observe: { event in
                    if case let .itemFinished(result) = event, result.source == first { gate.hold() }
                })
            })
            try #require(await gate.waitUntilHeld())
            #expect(destinationSession.transferPresentation == nil)
            let deadline = ContinuousClock.now + .seconds(4)
            while destinationSession.transferPresentation == nil, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            let presentation = try #require(destinationSession.transferPresentation)
            #expect(presentation.progress == .items(moved: 1, total: 2))
            destinationSession.cancelTransfer(UUID())
            #expect(destinationSession.transferPresentation?.isCanceling == false)
            destinationSession.cancelTransfer(presentation.jobID)
            #expect(destinationSession.transferPresentation?.isCanceling == true)
            gate.release()
            await paste.value

            #expect(destinationSession.transferPresentation == nil)
            #expect(destinationSession.operationFailures.isEmpty)
            #expect(sourceSession.rows.map(\.name) == ["second.txt"])
            #expect(destinationSession.rows.map(\.name) == ["first.txt"])
            #expect(clipboard.pendingURLs == [second])
            #expect(try filenames(in: source) == ["second.txt"])
            #expect(try filenames(in: destination) == ["first.txt"])
            #expect(try Data(contentsOf: destination.appending(path: first.lastPathComponent)) == bytes)
            #expect(try Data(contentsOf: second) == bytes)

            let retry = try #require(destinationSession.paste(from: clipboard))
            await retry.value
            #expect(destinationSession.transferPresentation == nil)
            #expect(clipboard.pendingURLs.isEmpty)
            #expect(try filenames(in: source).isEmpty)
            #expect(try filenames(in: destination) == ["first.txt", "second.txt"])
        }
    }

    @Test func regularFileSizeSumsNestedRegularFilesSkipsSymlinksAndHonorsCancellation() async throws {
        try await withFixture { root in
            let folder = root.appending(path: "A", directoryHint: .isDirectory)
            let nested = folder.appending(path: "Nested", directoryHint: .isDirectory)
            let outside = root.appending(path: "B", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
            try Data(count: 120).write(to: folder.appending(path: "top.txt"))
            try Data(count: 80).write(to: nested.appending(path: "deep.txt"))
            try Data(count: 40).write(to: folder.appending(path: ".hidden"))
            let outsideFile = outside.appending(path: "outside.bin")
            try Data(count: 2048).write(to: outsideFile)
            try FileManager.default.createSymbolicLink(at: folder.appending(path: "link"), withDestinationURL: outsideFile)

            #expect(FileOperations.regularFileSize(in: folder) == 240)
            #expect(FileOperations.regularFileSize(in: folder, isCancelled: { true }) == nil)
        }
    }

    @Test func fileClipboardPausesCutPollingWhenInactiveAndClearsStaleCutOnReactivation() async throws {
        try await withFixture { root in
            let file = root.appending(path: "A/cut.txt")
            try Data("cut".utf8).write(to: file)
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let center = NotificationCenter()
            var appIsActive = false
            let clipboard = FileClipboard(
                pasteboard: board,
                notificationCenter: center,
                activePollInterval: .milliseconds(25),
                isApplicationActive: { appIsActive }
            )

            try #require(clipboard.write([file], for: .move))
            #expect(clipboard.pendingURLs == [file])
            #expect(!clipboard.isPolling)

            board.clearContents()
            board.setString("external", forType: .string)
            try await Task.sleep(for: .milliseconds(100))
            #expect(clipboard.pendingURLs == [file])
            #expect(!clipboard.isPolling)

            appIsActive = true
            center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
            #expect(clipboard.pendingURLs.isEmpty)
            #expect(!clipboard.isPolling)

            try #require(clipboard.write([file], for: .move))
            #expect(clipboard.pendingURLs == [file])
            #expect(clipboard.isPolling)

            appIsActive = false
            center.post(name: NSApplication.didResignActiveNotification, object: nil)
            #expect(!clipboard.isPolling)
            #expect(clipboard.pendingURLs == [file])

            appIsActive = true
            center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
            #expect(clipboard.pendingURLs == [file])
            #expect(clipboard.isPolling)

            board.clearContents()
            board.setString("replaced-while-active", forType: .string)
            try await waitUntil { clipboard.pendingURLs.isEmpty && !clipboard.isPolling }
        }
    }

    private func copyResults(_ sources: [URL], to destination: URL) async -> [TransferResult] {
        await transferResults(.copy, sources, to: destination)
    }

    private func copyReplacement(from source: URL, to destination: URL) async throws -> CopyReplacement {
        let result = try #require(await copyResults([source], to: destination).first)
        guard case let .replacementRequired(request) = result.outcome else {
            throw POSIXError(.EINVAL)
        }
        return request
    }

    private func transferResults(
        _ operation: TransferOperation,
        _ sources: [URL],
        to destination: URL,
        onSameVolume: @escaping @Sendable (dev_t, dev_t) -> Bool = { $0 == $1 }
    ) async -> [TransferResult] {
        let batch = TransferBatch(operation: operation, sources: sources, destination: destination)
        let events = await collect(FileOperations.transfer(TransferJob(batch), onSameVolume: onSameVolume))
        return results(in: events)
    }

    private func collect(_ stream: AsyncStream<TransferEvent>) async -> [TransferEvent] {
        var events: [TransferEvent] = []
        for await event in stream { events.append(event) }
        return events
    }

    private func results(in events: [TransferEvent]) -> [TransferResult] {
        events.compactMap {
            if case let .itemFinished(result) = $0 { return result }
            return nil
        }
    }

    private func filenames(in directory: URL) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
    }

    private func withClipboardFixture(_ test: @MainActor (URL, FileClipboard, NSPasteboard) async throws -> Void) async throws {
        try await withFixture { root in
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            try await test(root, FileClipboard(pasteboard: board), board)
        }
    }

    private func withFixture(_ test: (URL) async throws -> Void) async throws {
        try await withTemporaryDirectory(subdirectories: ["A", "B", "C"], test)
    }
}

private struct TransferGate: Sendable {
    private let entered = DispatchSemaphore(value: 0)
    private let resume = DispatchSemaphore(value: 0)

    func hold() {
        entered.signal()
        _ = resume.wait(timeout: .now() + .seconds(10))
    }

    func waitUntilHeld() async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: entered.wait(timeout: .now() + .seconds(10)) == .success)
            }
        }
    }

    func release() {
        resume.signal()
    }
}

private actor SecondReadGate {
    private var readCount = 0
    private var held: CheckedContinuation<Void, Never>?
    private var observer: CheckedContinuation<Void, Never>?

    func holdSecondRead() async {
        readCount += 1
        guard readCount == 2 else { return }
        await withCheckedContinuation {
            held = $0
            observer?.resume()
            observer = nil
        }
    }

    func waitUntilHeld() async {
        if held != nil { return }
        await withCheckedContinuation { observer = $0 }
    }

    func release() {
        held?.resume()
        held = nil
    }
}
