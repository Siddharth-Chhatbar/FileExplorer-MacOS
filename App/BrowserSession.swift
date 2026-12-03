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

    private enum Destination {
        case visit(URL)
        case history(Int)
    }

    private let readDirectory: ReadDirectory
    private var history: [URL] = []
    private var cursor = 0
    @ObservationIgnored private var load: Task<Void, Never>?

    private(set) var snapshot: Snapshot?
    private(set) var error: String?
    private(set) var sort = EntrySort()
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
        load?.cancel()
        load = nil
        error = nil
    }

    func applySort(_ sort: EntrySort) {
        guard self.sort != sort else { return }
        self.sort = sort
        if let rows = snapshot?.rows {
            snapshot?.rows = rows.sorted(using: sort)
        }
    }

    private func navigate(to destination: Destination) -> Task<Void, Never> {
        cancelNavigation()
        let url: URL
        switch destination {
        case let .visit(directory): url = directory
        case let .history(index): url = history[index]
        }

        let requestedSort = sort
        let request = Task { [weak self, readDirectory] in
            do {
                let entries = try await readDirectory(url)
                try Task.checkCancellation()
                let sorted = await Task.detached(priority: .userInitiated) {
                    entries.sorted(using: requestedSort)
                }.value
                guard !Task.isCancelled, let self else { return }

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

                let rows = sort == requestedSort ? sorted : entries.sorted(using: sort)
                snapshot = Snapshot(directory: url, rows: rows)
                selection = rows.first.map { [$0.url] } ?? []
            } catch {
                guard !Task.isCancelled else { return }
                self?.error = error.localizedDescription
            }
        }
        load = request
        return request
    }
}
