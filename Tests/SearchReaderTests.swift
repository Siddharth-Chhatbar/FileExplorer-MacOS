import Foundation
import Testing
@testable import FileExplorer

struct SearchReaderTests {
    @Test func matchesNamesIgnoringCaseWithinTheFolderAndSkipsHiddenAndPackageContents() async throws {
        try await withFixture { root in
            let folder = root.appending(path: "A", directoryHint: .isDirectory)
            let visible = ["A/Report.txt", "A/Nested/report-draft.txt"]
            for path in visible + ["A/.report.txt", "A/.Hidden/report.txt", "A/Report.app/Contents/report.txt", "B/report.txt"] {
                let url = root.appending(path: path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data().write(to: url)
            }
            try FileManager.default.createSymbolicLink(at: folder.appending(path: "Link"), withDestinationURL: root.appending(path: "B"))

            let batches = SearchBatches()
            await SearchReader.scan(folder, query: "rEpOrT") { await batches.append($0) }
            let rows = await batches.values.flatMap(\.rows)
            #expect(Set(rows.map(\.url)) == Set(visible.map { root.appending(path: $0) } + [folder.appending(path: "Report.app", directoryHint: .isDirectory)]))
            #expect(rows.first { $0.name == "report-draft.txt" }?.containingFolder == folder.appending(path: "Nested", directoryHint: .isDirectory))
            #expect(rows.first { $0.name == "Report.txt" }?.isRegularFile == true)
            #expect(rows.first { $0.name == "Report.app" }?.isFolder == false)
        }
    }

    @Test func reportsAnInaccessibleSubtreeAndStillFindsAccessibleRows() async throws {
        try await withFixture { root in
            let denied = root.appending(path: "Denied", directoryHint: .isDirectory)
            let allowed = root.appending(path: "Allowed", directoryHint: .isDirectory)
            for directory in [denied, allowed] {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try Data().write(to: directory.appending(path: "report.txt"))
            }
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: denied.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: denied.path) }

            let batches = SearchBatches()
            await SearchReader.scan(root, query: "report") { await batches.append($0) }
            let values = await batches.values
            #expect(values.flatMap(\.rows).map(\.url) == [allowed.appending(path: "report.txt")])
            #expect(values.flatMap(\.skippedFolders).map(\.url.path) == [denied.path])
        }
    }

    @Test func emitsTheFirstMatchThenBoundedIncrementalBatches() async throws {
        try await withFixture { root in
            for number in 0..<257 {
                try Data().write(to: root.appending(path: "match-\(number).txt"))
            }

            let batches = SearchBatches()
            await SearchReader.scan(root, query: "match") { await batches.append($0) }
            let values = await batches.values
            #expect(values.first?.rows.count == 1)
            let times = await batches.times
            for (previous, next) in zip(times, times.dropFirst().dropLast()) {
                #expect(previous.duration(to: next) >= .milliseconds(40))
            }
            #expect(values.flatMap(\.rows).count == 257)
            #expect(Set(values.flatMap(\.rows).map(\.url)).count == 257)
        }
    }

    @Test func aDeepMatchIsPublishedAndAnAbsentQueryProducesNoRows() async throws {
        try await withFixture { root in
            var folder = root
            for level in 0..<20 {
                folder = folder.appending(path: "level-\(level)", directoryHint: .isDirectory)
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let target = folder.appending(path: "needle.txt")
            try Data().write(to: target)
            let batches = SearchBatches()
            await SearchReader.scan(root, query: "needle") { await batches.append($0) }
            #expect(await batches.values.flatMap(\.rows).map(\.url) == [target])
            let absent = SearchBatches()
            await SearchReader.scan(root, query: "missing") { await absent.append($0) }
            #expect(await absent.values.isEmpty)
        }
    }

    @Test func batcherPublishesSkippedFoldersPeriodicallyAndEmitsFirstMatchImmediately() {
        let start = ContinuousClock.now
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        func entry(_ name: String) -> FileEntry {
            FileEntry(url: root.appending(path: name), name: name, isFolder: false, isRegularFile: true, kind: "File", size: 0, modified: nil)
        }
        func skipped(_ name: String) -> SearchReader.SkippedFolder {
            SearchReader.SkippedFolder(url: root.appending(path: name, directoryHint: .isDirectory), reason: "Permission denied")
        }

        var batcher = SearchReader.Batcher(startedAt: start)
        batcher.append(skipped("DeniedA"))
        #expect(batcher.readyBatch(at: start + .milliseconds(20)) == nil)
        batcher.append(skipped("DeniedB"))
        let firstErrors = batcher.readyBatch(at: start + .milliseconds(40))
        #expect(firstErrors?.rows.isEmpty == true)
        #expect(firstErrors?.skippedFolders.map(\.url.lastPathComponent) == ["DeniedA", "DeniedB"])
        batcher.didPublish(at: start + .milliseconds(45))

        batcher.append(skipped("DeniedC"))
        #expect(batcher.readyBatch(at: start + .milliseconds(80)) == nil)
        let secondErrors = batcher.readyBatch(at: start + .milliseconds(85))
        #expect(secondErrors?.rows.isEmpty == true)
        #expect(secondErrors?.skippedFolders.map(\.url.lastPathComponent) == ["DeniedC"])
        batcher.didPublish(at: start + .milliseconds(90))

        batcher.append(entry("first.txt"))
        let firstMatch = batcher.readyBatch(at: start + .milliseconds(95))
        #expect(firstMatch?.rows.map(\.name) == ["first.txt"])
        #expect(firstMatch?.skippedFolders.isEmpty == true)
        batcher.didPublish(at: start + .milliseconds(100))

        batcher.append(entry("second.txt"))
        batcher.append(skipped("DeniedD"))
        #expect(batcher.readyBatch(at: start + .milliseconds(135)) == nil)
        let throttled = batcher.readyBatch(at: start + .milliseconds(140))
        #expect(throttled?.rows.map(\.name) == ["second.txt"])
        #expect(throttled?.skippedFolders.map(\.url.lastPathComponent) == ["DeniedD"])
        batcher.didPublish(at: start + .milliseconds(140))

        batcher.append(entry("final.txt"))
        batcher.append(skipped("DeniedE"))
        #expect(batcher.readyBatch(at: start + .milliseconds(150)) == nil)
        let flushed = batcher.finish()
        #expect(flushed?.rows.map(\.name) == ["final.txt"])
        #expect(flushed?.skippedFolders.map(\.url.lastPathComponent) == ["DeniedE"])
        #expect(batcher.finish() == nil)

        var early = SearchReader.Batcher(startedAt: start)
        early.append(skipped("EarlyDenied"))
        #expect(early.readyBatch(at: start + .milliseconds(5)) == nil)
        early.append(entry("early.txt"))
        let combined = early.readyBatch(at: start + .milliseconds(10))
        #expect(combined?.rows.map(\.name) == ["early.txt"])
        #expect(combined?.skippedFolders.map(\.url.lastPathComponent) == ["EarlyDenied"])
    }

    @Test func cancellingAfterTheFirstMatchStopsPublication() async throws {
        try await withFixture { root in
            for number in 0..<10 {
                try Data().write(to: root.appending(path: "match-\(number)"))
            }
            let batches = SearchBatches()
            await SearchReader.scan(root, query: "match") { batch in
                await batches.append(batch)
                withUnsafeCurrentTask { $0?.cancel() }
            }
            #expect(await batches.values.map { $0.rows.count } == [1])
        }
    }

    private func withFixture(_ test: (URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = try #require(root.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)
        try await test(URL(fileURLWithPath: path, isDirectory: true))
    }
}

private actor SearchBatches {
    private(set) var values: [SearchReader.Batch] = []

    private(set) var times: [ContinuousClock.Instant] = []

    func append(_ batch: SearchReader.Batch) {
        times.append(.now)
        values.append(batch)
    }
}
