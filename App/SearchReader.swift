import Foundation

enum SearchReader {
    struct SkippedFolder: Identifiable, Sendable {
        let url: URL
        let reason: String

        var id: URL { url }
    }

    struct Batch: Sendable {
        var rows: [FileEntry] = []
        var skippedFolders: [SkippedFolder] = []

        var count: Int { rows.count + skippedFolders.count }
    }

    static func scan(
        _ directory: URL, query: String, publish: @escaping @Sendable (Batch) async -> Void
    ) async {
        let worker = Task.detached(priority: .userInitiated) {
            await enumerate(directory, query: query, publish: publish)
        }
        await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private static func enumerate(_ directory: URL, query: String, publish: (Batch) async -> Void) async {
        guard !query.isEmpty, !Task.isCancelled else { return }
        var batch = Batch()
        let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: Array(DirectoryReader.metadataKeys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) { url, error in
            batch.skippedFolders.append(SkippedFolder(url: url, reason: error.localizedDescription))
            return !Task.isCancelled
        }
        guard let enumerator else {
            if batch.count == 0 {
                batch.skippedFolders.append(SkippedFolder(url: directory, reason: "The folder couldn’t be read."))
            }
            if !Task.isCancelled { await publish(batch) }
            return
        }

        var reader = DirectoryReader.EntryReader()
        var deadline: ContinuousClock.Instant?
        while !Task.isCancelled, let url = enumerator.nextObject() as? URL {
            if url.lastPathComponent.range(of: query, options: .caseInsensitive) != nil {
                batch.rows.append(reader.entry(at: url))
            }
            guard !Task.isCancelled else { return }
            guard batch.count > 0 else { continue }
            if let deadline {
                guard ContinuousClock.now >= deadline else { continue }
            } else if batch.rows.isEmpty {
                continue
            }
            await publish(batch)
            batch = Batch()
            deadline = ContinuousClock.now + .milliseconds(40)
        }
        if !Task.isCancelled, batch.count > 0 { await publish(batch) }
    }
}
