import Foundation
import Observation

struct FavoriteGroup: Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var folders: [URL]
    var isExpanded: Bool
}

enum FavoriteGroupError: Error, Equatable, Sendable {
    case emptyName
    case duplicateName

    var message: String {
        switch self {
        case .emptyName:
            "Enter a group name."
        case .duplicateName:
            "A group with that name already exists."
        }
    }
}

enum FavoritePlacement: Equatable, Hashable, Sendable {
    case ungrouped
    case group(UUID)
}

enum FavoriteDropTarget: Equatable, Sendable {
    case favorite(URL, placeAfter: Bool)
    case group(UUID)
    case ungrouped
}

@MainActor
@Observable
final class SidebarFavorites {
    private struct StoredGroup: Codable {
        let id: UUID
        let name: String
        let paths: [String]
        let isExpanded: Bool
    }

    private let preferences: UserDefaults
    private let storageKey = "sidebarFavoritePaths"
    private let groupsStorageKey = "sidebarFavoriteGroups"
    let finderStyleFolders: [URL]
    private(set) var folders: [URL]
    private(set) var groups: [FavoriteGroup]

    init(preferences: UserDefaults, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.preferences = preferences
        finderStyleFolders = ([URL(fileURLWithPath: "/Applications", isDirectory: true)] +
            ["Desktop", "Documents", "Downloads"].map { home.appending(path: $0, directoryHint: .isDirectory) })
            .map(Self.directoryURL(for:))

        let storedPaths = preferences.stringArray(forKey: storageKey)
        let storedGroupsData = preferences.data(forKey: groupsStorageKey)
        let decodedGroups = storedGroupsData.flatMap { try? JSONDecoder().decode([StoredGroup].self, from: $0) }

        let initialUngrouped: [URL]
        if let storedPaths {
            initialUngrouped = storedPaths.map { Self.directoryURL(for: URL(fileURLWithPath: $0, isDirectory: true)) }
        } else if decodedGroups != nil {
            initialUngrouped = []
        } else {
            initialUngrouped = finderStyleFolders
        }

        var seenFolders: Set<URL> = []
        var loadedUngrouped: [URL] = []
        for folder in initialUngrouped where seenFolders.insert(folder).inserted {
            loadedUngrouped.append(folder)
        }

        var loadedGroups: [FavoriteGroup] = []
        var seenGroupIDs: Set<UUID> = []
        for storedGroup in decodedGroups ?? [] {
            let trimmedName = Self.normalizedGroupName(storedGroup.name)
            let uniqueFolders = storedGroup.paths
                .map { Self.directoryURL(for: URL(fileURLWithPath: $0, isDirectory: true)) }
                .filter { seenFolders.insert($0).inserted }
            let isDuplicateName = loadedGroups.contains {
                $0.name.localizedCaseInsensitiveCompare(trimmedName) == .orderedSame
            }
            guard !trimmedName.isEmpty, !isDuplicateName, seenGroupIDs.insert(storedGroup.id).inserted else {
                loadedUngrouped.append(contentsOf: uniqueFolders)
                continue
            }
            loadedGroups.append(FavoriteGroup(
                id: storedGroup.id,
                name: trimmedName,
                folders: uniqueFolders,
                isExpanded: storedGroup.isExpanded
            ))
        }

        folders = loadedUngrouped
        groups = loadedGroups
    }

    var placements: [URL: FavoritePlacement] {
        var result: [URL: FavoritePlacement] = [:]
        for folder in folders {
            result[folder] = .ungrouped
        }
        for group in groups {
            for folder in group.folders {
                result[folder] = .group(group.id)
            }
        }
        return result
    }

    func placement(of folder: URL) -> FavoritePlacement? {
        let normalized = Self.directoryURL(for: folder)
        if folders.contains(normalized) { return .ungrouped }
        if let group = groups.first(where: { $0.folders.contains(normalized) }) {
            return .group(group.id)
        }
        return nil
    }

    func canAdd(_ folder: URL) -> Bool {
        placement(of: folder) == nil
    }

    func add(_ folder: URL) {
        let normalized = Self.directoryURL(for: folder)
        guard placement(of: normalized) == nil else { return }
        save(folders: folders + [normalized], groups: groups)
    }

    func remove(_ folder: URL) {
        let normalized = Self.directoryURL(for: folder)
        guard let sourcePlacement = placement(of: normalized) else { return }
        var updatedFolders = folders
        var updatedGroups = groups
        remove(normalized, from: sourcePlacement, folders: &updatedFolders, groups: &updatedGroups)
        save(folders: updatedFolders, groups: updatedGroups)
    }

    func validateGroupName(_ name: String, excluding groupID: UUID? = nil) -> Result<String, FavoriteGroupError> {
        let trimmed = Self.normalizedGroupName(name)
        guard !trimmed.isEmpty else { return .failure(.emptyName) }
        let isDuplicate = groups.contains { group in
            group.id != groupID && group.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
        }
        guard !isDuplicate else { return .failure(.duplicateName) }
        return .success(trimmed)
    }

    @discardableResult
    func createGroup(named name: String) -> Result<FavoriteGroup, FavoriteGroupError> {
        switch validateGroupName(name) {
        case let .failure(error):
            return .failure(error)
        case let .success(trimmed):
            let group = FavoriteGroup(id: UUID(), name: trimmed, folders: [], isExpanded: true)
            save(folders: folders, groups: groups + [group])
            return .success(group)
        }
    }

    @discardableResult
    func renameGroup(_ id: UUID, to name: String) -> Result<String, FavoriteGroupError> {
        guard let index = groups.firstIndex(where: { $0.id == id }) else {
            return .success(Self.normalizedGroupName(name))
        }
        switch validateGroupName(name, excluding: id) {
        case let .failure(error):
            return .failure(error)
        case let .success(trimmed):
            var updatedGroups = groups
            updatedGroups[index].name = trimmed
            save(folders: folders, groups: updatedGroups)
            return .success(trimmed)
        }
    }

    func setGroupExpanded(_ id: UUID, isExpanded: Bool) {
        guard let index = groups.firstIndex(where: { $0.id == id }),
              groups[index].isExpanded != isExpanded else { return }
        var updatedGroups = groups
        updatedGroups[index].isExpanded = isExpanded
        save(folders: folders, groups: updatedGroups)
    }

    func toggleGroupExpanded(_ id: UUID) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        setGroupExpanded(id, isExpanded: !groups[index].isExpanded)
    }

    func removeGroup(_ id: UUID) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        var updatedGroups = groups
        let removed = updatedGroups.remove(at: index)
        var updatedFolders = folders
        for folder in removed.folders where !updatedFolders.contains(folder) {
            updatedFolders.append(folder)
        }
        save(folders: updatedFolders, groups: updatedGroups)
    }

    func canMove(_ folder: URL, by offset: Int) -> Bool {
        let normalized = Self.directoryURL(for: folder)
        guard let placement = placement(of: normalized) else { return false }
        let items = folders(in: placement)
        guard let source = items.firstIndex(of: normalized) else { return false }
        return items.indices.contains(source + offset)
    }

    func move(_ folder: URL, by offset: Int) {
        let normalized = Self.directoryURL(for: folder)
        guard let placement = placement(of: normalized) else { return }
        var items = folders(in: placement)
        guard let source = items.firstIndex(of: normalized), items.indices.contains(source + offset) else { return }
        let item = items.remove(at: source)
        items.insert(item, at: source + offset)
        replaceFolders(items, in: placement)
    }

    func move(_ folder: URL, to targetPlacement: FavoritePlacement) {
        let normalized = Self.directoryURL(for: folder)
        guard let sourcePlacement = placement(of: normalized), sourcePlacement != targetPlacement else { return }
        if case let .group(targetID) = targetPlacement, !groups.contains(where: { $0.id == targetID }) { return }
        var updatedFolders = folders
        var updatedGroups = groups
        remove(normalized, from: sourcePlacement, folders: &updatedFolders, groups: &updatedGroups)
        append(normalized, to: targetPlacement, folders: &updatedFolders, groups: &updatedGroups)
        save(folders: updatedFolders, groups: updatedGroups)
    }

    func move(_ folder: URL, toDropTarget target: FavoriteDropTarget) {
        let normalized = Self.directoryURL(for: folder)
        guard let sourcePlacement = placement(of: normalized) else { return }
        switch target {
        case .ungrouped:
            move(normalized, to: .ungrouped)
        case let .group(groupID):
            move(normalized, to: .group(groupID))
        case let .favorite(targetURL, placeAfter):
            let normalizedTarget = Self.directoryURL(for: targetURL)
            guard normalized != normalizedTarget, let targetPlacement = placement(of: normalizedTarget) else { return }
            var updatedFolders = folders
            var updatedGroups = groups
            remove(normalized, from: sourcePlacement, folders: &updatedFolders, groups: &updatedGroups)
            insert(
                normalized,
                relativeTo: normalizedTarget,
                placeAfter: placeAfter,
                in: targetPlacement,
                folders: &updatedFolders,
                groups: &updatedGroups
            )
            save(folders: updatedFolders, groups: updatedGroups)
        }
    }


    func applyFinderStyle() {
        save(folders: finderStyleFolders, groups: [])
    }

    private func folders(in placement: FavoritePlacement) -> [URL] {
        switch placement {
        case .ungrouped:
            folders
        case let .group(id):
            groups.first { $0.id == id }?.folders ?? []
        }
    }

    private func replaceFolders(_ items: [URL], in placement: FavoritePlacement) {
        switch placement {
        case .ungrouped:
            save(folders: items, groups: groups)
        case let .group(id):
            guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
            var updatedGroups = groups
            updatedGroups[index].folders = items
            save(folders: folders, groups: updatedGroups)
        }
    }

    private func remove(_ folder: URL, from placement: FavoritePlacement, folders: inout [URL], groups: inout [FavoriteGroup]) {
        switch placement {
        case .ungrouped:
            folders.removeAll { $0 == folder }
        case let .group(id):
            guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
            groups[index].folders.removeAll { $0 == folder }
        }
    }

    private func append(_ folder: URL, to placement: FavoritePlacement, folders: inout [URL], groups: inout [FavoriteGroup]) {
        switch placement {
        case .ungrouped:
            folders.append(folder)
        case let .group(id):
            guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
            groups[index].folders.append(folder)
        }
    }

    private func insert(
        _ folder: URL,
        relativeTo target: URL,
        placeAfter: Bool,
        in placement: FavoritePlacement,
        folders: inout [URL],
        groups: inout [FavoriteGroup]
    ) {
        switch placement {
        case .ungrouped:
            guard let targetIndex = folders.firstIndex(of: target) else { return }
            folders.insert(folder, at: placeAfter ? targetIndex + 1 : targetIndex)
        case let .group(id):
            guard let groupIndex = groups.firstIndex(where: { $0.id == id }),
                  let targetIndex = groups[groupIndex].folders.firstIndex(of: target) else { return }
            groups[groupIndex].folders.insert(folder, at: placeAfter ? targetIndex + 1 : targetIndex)
        }
    }

    private static func directoryURL(for folder: URL) -> URL {
        URL(fileURLWithPath: folder.standardizedFileURL.path, isDirectory: true)
    }

    private static func normalizedGroupName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save(folders: [URL], groups: [FavoriteGroup]) {
        self.folders = folders
        self.groups = groups
        preferences.set(folders.map(\.path), forKey: storageKey)
        let storedGroups = groups.map {
            StoredGroup(id: $0.id, name: $0.name, paths: $0.folders.map(\.path), isExpanded: $0.isExpanded)
        }
        if let data = try? JSONEncoder().encode(storedGroups) {
            preferences.set(data, forKey: groupsStorageKey)
        }
    }
}
