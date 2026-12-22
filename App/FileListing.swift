import Foundation

struct TypeSelectBuffer: Equatable {
    static let timeout: Duration = .seconds(1)

    private(set) var text = ""
    private var lastInput: ContinuousClock.Instant?

    func isActive(at now: ContinuousClock.Instant = .now) -> Bool {
        activeText(at: now) != nil
    }

    func activeText(at now: ContinuousClock.Instant = .now) -> String? {
        guard !text.isEmpty, let lastInput, now - lastInput < Self.timeout else { return nil }
        return text
    }

    mutating func update(_ text: String, at now: ContinuousClock.Instant = .now) {
        guard !text.isEmpty else {
            reset()
            return
        }
        self.text = text
        lastInput = now
    }

    mutating func reset() {
        text = ""
        lastInput = nil
    }
}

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

    struct TypeSelectMatch: Equatable {
        let index: Int
        let prefix: String
    }

    func typeSelectMatch(
        appending characters: String,
        to activePrefix: String?,
        after current: URL?
    ) -> TypeSelectMatch? {
        guard !characters.isEmpty, !rows.isEmpty else { return nil }
        if let activePrefix, !activePrefix.isEmpty {
            let extended = activePrefix + characters
            if let index = typeSelectTarget(for: extended, after: current) {
                return TypeSelectMatch(index: index, prefix: extended)
            }
        }
        guard !characters.allSatisfy(\.isWhitespace),
              let index = typeSelectTarget(for: characters, after: current) else { return nil }
        return TypeSelectMatch(index: index, prefix: characters)
    }

    func typeSelectTarget(for prefix: String, after current: URL?) -> Int? {
        guard !prefix.isEmpty, !rows.isEmpty else { return nil }
        let first = String(prefix.prefix(1))
        let isRepeated = prefix.count > 1 && prefix.dropFirst().allSatisfy {
            String($0).compare(first, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
        let needle = isRepeated ? first : prefix
        let currentIndex = current.flatMap(index(of:))
        let start = currentIndex.map { isRepeated ? ($0 + 1) % rows.count : $0 } ?? 0
        for offset in 0..<rows.count {
            let rowIndex = (start + offset) % rows.count
            if rows[rowIndex].name.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil {
                return rowIndex
            }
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

    mutating func applyMerge(_ merged: [FileEntry], incoming batch: [FileEntry], restoring pending: inout Set<URL>) {
        rows = merged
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
