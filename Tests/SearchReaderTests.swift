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
            #expect(values.allSatisfy { $0.rows.count <= 128 })
            #expect(Set(values.flatMap(\.rows).map(\.url)).count == 257)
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

    func append(_ batch: SearchReader.Batch) {
        values.append(batch)
    }
}
