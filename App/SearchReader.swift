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

    struct Batcher: Sendable {
        static let interval: Duration = .milliseconds(40)

        private var batch = Batch()
        private var publishedRow = false
        private var deadline: ContinuousClock.Instant

        var isEmpty: Bool { batch.count == 0 }

        init(startedAt: ContinuousClock.Instant = .now) {
            deadline = startedAt + Self.interval
        }

        mutating func append(_ entry: FileEntry) {
            batch.rows.append(entry)
        }

        mutating func append(_ skipped: SkippedFolder) {
            batch.skippedFolders.append(skipped)
        }

        mutating func readyBatch(at now: ContinuousClock.Instant = .now) -> Batch? {
            let isFirstMatch = !publishedRow && !batch.rows.isEmpty
            guard isFirstMatch || now >= deadline else { return nil }
            return takeBatch()
        }

        mutating func didPublish(at now: ContinuousClock.Instant = .now) {
            deadline = now + Self.interval
        }

        mutating func finish() -> Batch? {
            takeBatch()
        }

        private mutating func takeBatch() -> Batch? {
            guard !isEmpty else { return nil }
            if !batch.rows.isEmpty { publishedRow = true }
            let ready = batch
            batch = Batch()
            return ready
        }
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
        var batcher = Batcher()
        let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: Array(DirectoryReader.metadataKeys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) { url, error in
            batcher.append(SkippedFolder(url: url, reason: error.localizedDescription))
            return !Task.isCancelled
        }
        guard let enumerator else {
            if batcher.isEmpty {
                batcher.append(SkippedFolder(url: directory, reason: "The folder couldn’t be read."))
            }
            if !Task.isCancelled, let batch = batcher.finish() { await publish(batch) }
            return
        }

        var reader = DirectoryReader.EntryReader()
        while !Task.isCancelled, let url = enumerator.nextObject() as? URL {
            if url.lastPathComponent.range(of: query, options: .caseInsensitive) != nil {
                batcher.append(reader.entry(at: url))
            }
            guard !Task.isCancelled else { return }
            if !batcher.isEmpty, let batch = batcher.readyBatch() {
                await publish(batch)
                batcher.didPublish()
            }
        }
        if !Task.isCancelled, let batch = batcher.finish() { await publish(batch) }
    }
}
