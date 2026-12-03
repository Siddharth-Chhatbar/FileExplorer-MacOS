import AppKit
import Foundation
import Testing
@testable import FileExplorer

@MainActor
struct FileOperationsTests {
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
                #expect(results == [TransferResult(source: source, outcome: .failure(.nameCollision))])
            }
            #expect(try Data(contentsOf: existing) == existingBytes)
            #expect(try Data(contentsOf: source) == sourceBytes)
            #expect(try filenames(in: destination) == (caseSensitive ? ["Notes.txt", "notes.txt"] : ["notes.txt"]))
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

            let results = await copyResults([missing, file], to: destination)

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
        try await withFixture { root in
            let first = root.appending(path: "A/notes.txt")
            let second = root.appending(path: "C/notes.txt")
            let missing = root.appending(path: "A/missing.txt")
            let destination = root.appending(path: "B", directoryHint: .isDirectory)
            let firstBytes = Data("first".utf8)
            try firstBytes.write(to: first)
            try Data("second".utf8).write(to: second)
            let session = BrowserSession()
            await session.visit(destination).value

            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let clipboard = FileClipboard(pasteboard: board)
            try #require(clipboard.write([first, missing], for: .copy))
            let firstPaste = try #require(session.paste(from: clipboard))
            try #require(clipboard.write([second], for: .copy))
            let secondPaste = try #require(session.paste(from: clipboard))
            await secondPaste.value
            await firstPaste.value

            let failures = session.operationFailures
            #expect(failures.count == 2)
            let missingFile = try #require(failures.first { $0.source == missing })
            guard case let .paste(.copy, target, .filesystem(reason)) = missingFile.kind else {
                Issue.record("Expected a missing source failure.")
                return
            }
            #expect(target == destination)
            #expect(!reason.isEmpty)
            #expect(failures.contains { $0.source == second && $0.kind == .paste(operation: .copy, destination: destination, reason: .nameCollision) })
            #expect(try Data(contentsOf: destination.appending(path: "notes.txt")) == firstBytes)
        }
    }

    @Test func aVisitReadingThePasteDestinationShowsThePublishedCopyAndKeepsHistory() async throws {
        try await withFixture { root in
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
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let clipboard = FileClipboard(pasteboard: board)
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
        try await withFixture { root in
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

            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let clipboard = FileClipboard(pasteboard: board)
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
        try await withFixture { root in
            let cut = root.appending(path: "A/cut.txt")
            let replacement = root.appending(path: "C/replacement.txt")
            let destination = root.appending(path: "B")
            let cutBytes = Data("cut bytes".utf8)
            let replacementBytes = Data("replacement bytes".utf8)
            try cutBytes.write(to: cut)
            try replacementBytes.write(to: replacement)
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let clipboard = FileClipboard(pasteboard: board)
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
        try await withFixture { root in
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
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let clipboard = FileClipboard(pasteboard: board)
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
            destinationWindow.dismissOperationFailures()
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
        try await withFixture { root in
            let first = root.appending(path: "A/first.txt")
            let second = root.appending(path: "A/second.txt")
            let destination = root.appending(path: "B")
            try Data("first".utf8).write(to: first)
            let bytes = Data("second".utf8)
            try bytes.write(to: second)
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let clipboard = FileClipboard(pasteboard: board)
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

    private func copyResults(_ sources: [URL], to destination: URL) async -> [TransferResult] {
        await transferResults(.copy, sources, to: destination)
    }

    private func transferResults(
        _ operation: TransferOperation,
        _ sources: [URL],
        to destination: URL,
        onSameVolume: @escaping @Sendable (dev_t, dev_t) -> Bool = { $0 == $1 }
    ) async -> [TransferResult] {
        var results: [TransferResult] = []
        let batch = TransferBatch(operation: operation, sources: sources, destination: destination)
        for await result in FileOperations.transfer(batch, onSameVolume: onSameVolume) {
            results.append(result)
        }
        return results
    }

    private func filenames(in directory: URL) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
    }

    private func withFixture(_ test: (URL) async throws -> Void) async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? manager.removeItem(at: root) }
        for directory in ["A", "B", "C"] {
            try manager.createDirectory(at: root.appending(path: directory), withIntermediateDirectories: true)
        }
        try await test(root)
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
