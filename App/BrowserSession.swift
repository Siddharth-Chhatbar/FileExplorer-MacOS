import Foundation
import Observation

enum EntryColumn: Sendable {
    case name, modified, kind, size
}

struct EntrySort: SortComparator, Sendable {
    var column: EntryColumn = .name
    var order: SortOrder = .forward

    func compare(_ left: FileEntry, _ right: FileEntry) -> ComparisonResult {
        if left.isFolder != right.isFolder {
            return left.isFolder ? .orderedAscending : .orderedDescending
        }
        let primary: ComparisonResult
        switch column {
        case .name: primary = left.name.localizedStandardCompare(right.name)
        case .modified: primary = compare(left.modified, right.modified)
        case .kind: primary = left.kind.localizedStandardCompare(right.kind)
        case .size: primary = compare(left.size, right.size)
        }
        if primary != .orderedSame {
            if order == .forward { return primary }
            return primary == .orderedAscending ? .orderedDescending : .orderedAscending
        }
        if column != .name {
            let name = left.name.localizedStandardCompare(right.name)
            if name != .orderedSame { return name }
        }
        return compare(left.url.absoluteString, right.url.absoluteString)
    }

    private func compare<Value: Comparable>(_ left: Value?, _ right: Value?) -> ComparisonResult {
        switch (left, right) {
        case let (left?, right?):
            if left < right { return .orderedAscending }
            if right < left { return .orderedDescending }
            return .orderedSame
        case (nil, _?): return .orderedAscending
        case (_?, nil): return .orderedDescending
        case (nil, nil): return .orderedSame
        }
    }
}

@MainActor
@Observable
final class BrowserSession {
    typealias ReadDirectory = @Sendable (URL) async throws -> [FileEntry]

    struct Snapshot {
        let directory: URL
        var rows: [FileEntry]
    }

    struct OperationFailure: Identifiable {
        enum Kind: Equatable {
            case clipboard(operation: TransferOperation)
            case paste(operation: TransferOperation, destination: URL, reason: TransferFailure)
        }

        let id = UUID()
        let source: URL
        let kind: Kind
    }

    private enum Destination {
        case visit(URL)
        case history(Int)
    }

    private struct NavigationLoad {
        let directory: URL
        let task: Task<Void, Never>
        var needsReload = false
    }

    private static let openSessions = NSHashTable<BrowserSession>.weakObjects()

    private let readDirectory: ReadDirectory
    private var history: [URL] = []
    private var cursor = 0
    @ObservationIgnored private var load: NavigationLoad?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    private(set) var snapshot: Snapshot?
    private(set) var error: String?
    private(set) var sort = EntrySort()
    private(set) var operationFailures: [OperationFailure] = []
    var selection: Set<URL> = []

    var directory: URL? { snapshot?.directory }
    var rows: [FileEntry] { snapshot?.rows ?? [] }
    var canGoBack: Bool { cursor > 0 }
    var canGoForward: Bool { cursor + 1 < history.count }
    var parent: URL? {
        guard let directory, directory.path != "/" else { return nil }
        return directory.deletingLastPathComponent()
    }

    var selectedEntry: FileEntry? {
        guard selection.count == 1, let selected = selection.first else { return nil }
        return rows.first { $0.url == selected }
    }

    var selectedURLs: [URL] {
        rows.compactMap { selection.contains($0.url) ? $0.url : nil }
    }

    init(readDirectory: @escaping ReadDirectory = DirectoryReader.read) {
        self.readDirectory = readDirectory
    }

    @discardableResult
    func visit(_ directory: URL) -> Task<Void, Never> {
        navigate(to: .visit(directory.standardizedFileURL))
    }

    @discardableResult
    func visit(path: String) -> Task<Void, Never>? {
        let expanded = (path as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else {
            cancelNavigation()
            error = "Enter an absolute path or a path starting with ~."
            return nil
        }
        return visit(URL(fileURLWithPath: expanded, isDirectory: true))
    }

    @discardableResult
    func back() -> Task<Void, Never>? {
        guard canGoBack else { return nil }
        return navigate(to: .history(cursor - 1))
    }

    @discardableResult
    func forward() -> Task<Void, Never>? {
        guard canGoForward else { return nil }
        return navigate(to: .history(cursor + 1))
    }

    func cancelNavigation() {
        load?.task.cancel()
        load = nil
        error = nil
    }

    func cancelReads() {
        Self.openSessions.remove(self)
        cancelNavigation()
        refresh?.cancel()
    }

    func reportClipboardFailure(for sources: [URL], operation: TransferOperation) {
        operationFailures.append(contentsOf: sources.map { OperationFailure(source: $0, kind: .clipboard(operation: operation)) })
    }

    @discardableResult
    func paste(from clipboard: FileClipboard) -> Task<Void, Never>? {
        guard let directory else { return nil }
        let paste = clipboard.beginPaste()
        let batch: TransferBatch
        switch paste {
        case let .copy(sources):
            batch = TransferBatch(operation: .copy, sources: sources, destination: directory)
        case let .move(move):
            batch = TransferBatch(operation: .move, sources: move.sources, destination: directory)
        }
        guard !batch.sources.isEmpty else { return nil }

        let results = FileOperations.transfer(batch)
        return Task { [weak self] in
            var succeeded: Set<URL> = []
            for await result in results {
                switch result.outcome {
                case .transferred:
                    succeeded.insert(result.source)
                case let .failure(reason):
                    guard let self, Self.openSessions.contains(self) else { continue }
                    operationFailures.append(OperationFailure(
                        source: result.source,
                        kind: .paste(operation: batch.operation, destination: directory, reason: reason)
                    ))
                }
            }

            switch paste {
            case .copy:
                await self?.refresh(afterChanging: [directory.path])?.value
            case let .move(move):
                clipboard.finish(move, succeeded: succeeded)
                guard !succeeded.isEmpty else { return }
                var changed = Set(succeeded.lazy.map { $0.deletingLastPathComponent() })
                changed.insert(directory)
                let openDirectories = Set(Self.openSessions.allObjects.flatMap { session in
                    [session.directory, session.load?.directory].compactMap { $0 }
                })
                let changedPaths = await FileOperations.matchingDirectoryPaths(openDirectories, affected: changed)
                let refreshes = Self.openSessions.allObjects.compactMap { $0.refresh(afterChanging: changedPaths) }
                for refresh in refreshes { await refresh.value }
            }
        }
    }

    func dismissOperationFailures() {
        operationFailures.removeAll()
    }

    func applySort(_ sort: EntrySort) {
        guard self.sort != sort else { return }
        self.sort = sort
        if let rows = snapshot?.rows {
            snapshot?.rows = rows.sorted(using: sort)
        }
    }

    private func navigate(to destination: Destination) -> Task<Void, Never> {
        Self.openSessions.add(self)
        cancelNavigation()
        let url: URL
        switch destination {
        case let .visit(directory): url = directory
        case let .history(index): url = history[index]
        }

        let requestedSort = sort
        let request = Task { [weak self, readDirectory] in
            while !Task.isCancelled {
                do {
                    let sorted = try await Self.sortedRows(in: url, by: requestedSort, read: readDirectory)
                    guard !Task.isCancelled, let self else { return }
                    if load?.needsReload == true {
                        load?.needsReload = false
                        continue
                    }
                    completeNavigation(to: destination, url: url, rows: sorted, sortedBy: requestedSort)
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.load = nil
                    self?.error = error.localizedDescription
                }
                return
            }
        }
        load = NavigationLoad(directory: url, task: request)
        return request
    }

    private func completeNavigation(to destination: Destination, url: URL, rows: [FileEntry], sortedBy requestedSort: EntrySort) {
        load = nil
        refresh?.cancel()
        switch destination {
        case .visit where directory != url:
            if !history.isEmpty { history.removeSubrange((cursor + 1)...) }
            history.append(url)
            cursor = history.count - 1
        case let .history(index):
            cursor = index
        case .visit:
            break
        }

        let rows = sort == requestedSort ? rows : rows.sorted(using: sort)
        snapshot = Snapshot(directory: url, rows: rows)
        selection = rows.first.map { [$0.url] } ?? []
    }

    private func refresh(afterChanging affectedPaths: Set<String>) -> Task<Void, Never>? {
        guard Self.openSessions.contains(self) else { return nil }
        if let pendingDirectory = load?.directory, affectedPaths.contains(pendingDirectory.path) {
            load?.needsReload = true
        }
        guard let destination = directory, affectedPaths.contains(destination.path) else { return nil }

        refresh?.cancel()
        let requestedSort = sort
        let request = Task { [weak self, readDirectory] in
            guard let sorted = try? await Self.sortedRows(in: destination, by: requestedSort, read: readDirectory),
                  !Task.isCancelled, let self, directory == destination else { return }
            let rows = sort == requestedSort ? sorted : sorted.sorted(using: sort)
            snapshot?.rows = rows
            selection.formIntersection(rows.lazy.map(\.url))
        }
        refresh = request
        return request
    }

    private nonisolated static func sortedRows(in url: URL, by sort: EntrySort, read: ReadDirectory) async throws -> [FileEntry] {
        let entries = try await read(url)
        try Task.checkCancellation()
        let rows = await Task.detached(priority: .userInitiated) { entries.sorted(using: sort) }.value
        try Task.checkCancellation()
        return rows
    }
}
