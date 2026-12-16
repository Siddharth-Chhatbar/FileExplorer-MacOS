import Foundation

enum EntryColumn: Sendable {
    case name, modified, kind, size
}

enum BrowseLayout: Hashable, RawRepresentable {
    enum IconSize: String, CaseIterable {
        case small, medium, large
    }

    case details
    case icons(IconSize)

    init?(rawValue: String) {
        if rawValue == "details" {
            self = .details
        } else if let size = IconSize(rawValue: rawValue) {
            self = .icons(size)
        } else {
            return nil
        }
    }

    var rawValue: String {
        switch self {
        case .details: "details"
        case .icons(let size): size.rawValue
        }
    }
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

    func merging(_ incoming: [FileEntry], into sorted: [FileEntry]) -> [FileEntry] {
        let incoming = incoming.sorted(using: self)
        var merged: [FileEntry] = []
        merged.reserveCapacity(sorted.count + incoming.count)
        var index = sorted.startIndex
        for entry in incoming {
            while index < sorted.endIndex, compare(sorted[index], entry) == .orderedAscending {
                merged.append(sorted[index])
                index += 1
            }
            merged.append(entry)
        }
        merged.append(contentsOf: sorted[index...])
        return merged
    }
}
