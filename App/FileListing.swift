import Foundation

struct FileListing {
    private(set) var rows: [FileEntry]
    private(set) var selection: Set<URL>
    private(set) var selectedEntry: FileEntry?

    init(rows: [FileEntry] = []) {
        self.rows = rows
        selectedEntry = rows.first
        selection = rows.first.map { [$0.url] } ?? []
    }

    func index(of url: URL) -> Int? {
        rows.firstIndex { $0.url == url }
    }

    var firstSelectedURL: URL? {
        selectedEntry?.url ?? selectionIndex().map { rows[$0].url }
    }

    func selectionIndex(preferred: URL? = nil) -> Int? {
        guard !selection.isEmpty else { return nil }
        if let preferred, selection.contains(preferred), let index = index(of: preferred) {
            return index
        }
        return rows.firstIndex { selection.contains($0.url) }
    }

    private func gridRow(containing index: Int, columns: Int) -> Range<Int> {
        let start = index / columns * columns
        return start..<min(start + columns, rows.count)
    }

    func gridTarget(_ arrow: BrowserArrow, lead: URL?, columns: Int) -> Int? {
        guard !rows.isEmpty else { return nil }
        guard let origin = selectionIndex(preferred: lead) else { return 0 }
        let row = gridRow(containing: origin, columns: columns)
        switch arrow {
        case .up where row.lowerBound == 0, .down where row.upperBound == rows.count:
            return origin
        default:
            return min(rows.count - 1, max(0, origin + arrow.offset(columns: columns)))
        }
    }

    func previewNeighbor(of url: URL, arrow: BrowserArrow, columns: Int?) -> URL? {
        guard let index = self.index(of: url) else { return nil }
        let bounds: Range<Int>
        switch arrow {
        case .left, .right:
            guard let columns else { return nil }
            bounds = gridRow(containing: index, columns: columns)
        case .up, .down:
            bounds = rows.indices
        }
        let offset = arrow.offset(columns: columns ?? 1)
        var next = index + offset
        while bounds.contains(next) {
            if !rows[next].isFolder { return rows[next].url }
            next += offset
        }
        return nil
    }

    func urls(from start: Int, through end: Int) -> Set<URL> {
        Set(rows[min(start, end)...max(start, end)].lazy.map(\.url))
    }

    func singleEntry(in urls: Set<URL>) -> FileEntry? {
        guard urls.count == 1, let url = urls.first else { return nil }
        if selectedEntry?.url == url { return selectedEntry }
        return index(of: url).map { rows[$0] }
    }

    func entries(matching urls: Set<URL>) -> [FileEntry]? {
        guard !urls.isEmpty, urls.count <= rows.count else { return nil }
        if urls.count == 1 { return singleEntry(in: urls).map { [$0] } }
        var matches: [FileEntry] = []
        for entry in rows where urls.contains(entry.url) {
            matches.append(entry)
            if matches.count == urls.count { return matches }
        }
        return nil
    }

    mutating func select(_ urls: Set<URL>) {
        selectedEntry = singleEntry(in: urls)
        selection = urls
    }

    mutating func reorder(_ sortedRows: [FileEntry]) {
        rows = sortedRows
    }

    mutating func replaceRows(_ rows: [FileEntry], restoring urls: Set<URL>) {
        self.rows = rows
        selectedEntry = nil
        selection = []
        var pending = urls
        restore(&pending, from: rows)
    }

    mutating func merge(_ batch: [FileEntry], using sort: EntrySort, restoring pending: inout Set<URL>) {
        rows = sort.merging(batch, into: rows)
        restore(&pending, from: batch)
    }

    private mutating func restore(_ pending: inout Set<URL>, from entries: [FileEntry]) {
        guard !pending.isEmpty else { return }
        for entry in entries where pending.contains(entry.url) {
            pending.remove(entry.url)
            selection.insert(entry.url)
            selectedEntry = selection.count == 1 ? entry : nil
            if pending.isEmpty { break }
        }
    }
}
