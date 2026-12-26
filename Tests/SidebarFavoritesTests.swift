import Foundation
import Testing
@testable import FileExplorer

@MainActor
struct SidebarFavoritesTests {
    private func withIsolatedPreferences(
        _ body: (UserDefaults) throws -> Void
    ) throws {
        let suite = "local.fileexplorer.tests.sidebar-favorites.\(UUID().uuidString)"
        let preferences = try #require(UserDefaults(suiteName: suite))
        preferences.removePersistentDomain(forName: suite)
        defer { preferences.removePersistentDomain(forName: suite) }
        try body(preferences)
    }

    @Test func upgradePreservesExistingFavoritesAndOrderWithoutGroups() async throws {
        try await withTemporaryDirectory(subdirectories: ["A", "B", "C", "D"]) { root in
            try withIsolatedPreferences { preferences in
                let a = root.appending(path: "A", directoryHint: .isDirectory)
                let b = root.appending(path: "B", directoryHint: .isDirectory)
                let c = root.appending(path: "C", directoryHint: .isDirectory)
                let d = root.appending(path: "D", directoryHint: .isDirectory)
                preferences.set([b.path, a.path, c.path], forKey: "sidebarFavoritePaths")

                let favorites = SidebarFavorites(preferences: preferences, home: root)

                #expect(favorites.folders == [b, a, c])
                #expect(favorites.groups.isEmpty)
                #expect(!favorites.canAdd(b))
                #expect(favorites.canAdd(d))
            }
        }
    }

    @Test func groupCreationAndRenameTrimWhitespaceAndRejectBlankOrDuplicateNames() async throws {
        try await withTemporaryDirectory { root in
            try withIsolatedPreferences { preferences in
                let favorites = SidebarFavorites(preferences: preferences, home: root)

                #expect(favorites.createGroup(named: "") == .failure(.emptyName))
                #expect(favorites.createGroup(named: "   \n\t ") == .failure(.emptyName))
                #expect(favorites.groups.isEmpty)

                let created = favorites.createGroup(named: "  Projects  ")
                let projects = try created.get()
                #expect(projects.name == "Projects")
                #expect(projects.folders.isEmpty)
                #expect(projects.isExpanded)

                #expect(favorites.createGroup(named: "Projects") == .failure(.duplicateName))
                #expect(favorites.createGroup(named: "  projects ") == .failure(.duplicateName))

                let archive = try favorites.createGroup(named: "Archive").get()
                #expect(favorites.renameGroup(projects.id, to: "") == .failure(.emptyName))
                #expect(favorites.renameGroup(projects.id, to: "   ") == .failure(.emptyName))
                #expect(favorites.renameGroup(projects.id, to: "archive") == .failure(.duplicateName))
                #expect(favorites.groups.first { $0.id == projects.id }?.name == "Projects")

                #expect(favorites.renameGroup(projects.id, to: "projects") == .success("projects"))
                #expect(favorites.groups.first { $0.id == projects.id }?.name == "projects")

                #expect(favorites.renameGroup(projects.id, to: "  Active Work  ") == .success("Active Work"))
                #expect(favorites.groups.map(\.name) == ["Active Work", archive.name])
                #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
            }
        }
    }

    @Test func movesShortcutsBetweenUngroupedAndGroupsIncludingEmptyGroupsAndPreventsDuplicates() async throws {
        try await withTemporaryDirectory(subdirectories: ["A", "B", "C"]) { root in
            try withIsolatedPreferences { preferences in
                let a = root.appending(path: "A", directoryHint: .isDirectory)
                let b = root.appending(path: "B", directoryHint: .isDirectory)
                let c = root.appending(path: "C", directoryHint: .isDirectory)
                preferences.set([a.path, b.path, c.path], forKey: "sidebarFavoritePaths")

                let favorites = SidebarFavorites(preferences: preferences, home: root)
                let projects = try favorites.createGroup(named: "Projects").get()
                let archive = try favorites.createGroup(named: "Archive").get()

                favorites.move(b, to: .group(projects.id))
                #expect(favorites.folders == [a, c])
                #expect(favorites.groups.first { $0.id == projects.id }?.folders == [b])
                #expect(!favorites.canAdd(b))
                #expect(favorites.placement(of: b) == .group(projects.id))

                favorites.move(b, to: .group(archive.id))
                #expect(favorites.groups.first { $0.id == projects.id }?.folders.isEmpty == true)
                #expect(favorites.groups.first { $0.id == archive.id }?.folders == [b])

                favorites.move(b, to: .ungrouped)
                #expect(favorites.groups.first { $0.id == archive.id }?.folders.isEmpty == true)
                #expect(favorites.folders == [a, c, b])
                #expect(favorites.placement(of: b) == .ungrouped)

                favorites.move(c, to: .group(projects.id))
                favorites.remove(c)
                #expect(favorites.groups.first { $0.id == projects.id }?.folders.isEmpty == true)
                #expect(favorites.canAdd(c))
                #expect(FileManager.default.fileExists(atPath: c.path))
            }
        }
    }

    @Test func reordersShortcutsWithinAndAcrossGroupsIncludingEmptyGroups() async throws {
        try await withTemporaryDirectory(subdirectories: ["A", "B", "C", "D"]) { root in
            try withIsolatedPreferences { preferences in
                let a = root.appending(path: "A", directoryHint: .isDirectory)
                let b = root.appending(path: "B", directoryHint: .isDirectory)
                let c = root.appending(path: "C", directoryHint: .isDirectory)
                let d = root.appending(path: "D", directoryHint: .isDirectory)
                preferences.set([a.path, b.path, c.path, d.path], forKey: "sidebarFavoritePaths")

                let favorites = SidebarFavorites(preferences: preferences, home: root)
                let firstGroup = try favorites.createGroup(named: "First").get()
                let secondGroup = try favorites.createGroup(named: "Second").get()

                favorites.move(a, toDropTarget: .group(firstGroup.id))
                favorites.move(b, toDropTarget: .group(firstGroup.id))
                favorites.move(c, toDropTarget: .favorite(a, placeAfter: true))
                #expect(favorites.folders == [d])
                #expect(favorites.groups.first { $0.id == firstGroup.id }?.folders == [a, c, b])

                #expect(!favorites.canMove(a, by: -1))
                #expect(favorites.canMove(a, by: 1))
                #expect(!favorites.canMove(b, by: 1))
                favorites.move(b, by: -1)
                #expect(favorites.groups.first { $0.id == firstGroup.id }?.folders == [a, b, c])

                favorites.move(c, toDropTarget: .favorite(a, placeAfter: false))
                #expect(favorites.groups.first { $0.id == firstGroup.id }?.folders == [c, a, b])

                favorites.move(c, toDropTarget: .favorite(b, placeAfter: true))
                #expect(favorites.groups.first { $0.id == firstGroup.id }?.folders == [a, b, c])

                favorites.move(b, toDropTarget: .group(secondGroup.id))
                #expect(favorites.groups.first { $0.id == firstGroup.id }?.folders == [a, c])
                #expect(favorites.groups.first { $0.id == secondGroup.id }?.folders == [b])

                favorites.move(d, toDropTarget: .favorite(b, placeAfter: false))
                #expect(favorites.folders.isEmpty)
                #expect(favorites.groups.first { $0.id == secondGroup.id }?.folders == [d, b])

                favorites.move(d, toDropTarget: .ungrouped)
                #expect(favorites.folders == [d])
                #expect(favorites.groups.first { $0.id == secondGroup.id }?.folders == [b])

                favorites.move(b, toDropTarget: .favorite(d, placeAfter: false))
                #expect(favorites.folders == [b, d])
                #expect(favorites.groups.first { $0.id == secondGroup.id }?.folders.isEmpty == true)
            }
        }
    }

    @Test func removingGroupReturnsShortcutsToUngroupedInOrderWithoutChangingDisk() async throws {
        try await withTemporaryDirectory(subdirectories: ["A", "B", "C"]) { root in
            try withIsolatedPreferences { preferences in
                let a = root.appending(path: "A", directoryHint: .isDirectory)
                let b = root.appending(path: "B", directoryHint: .isDirectory)
                let c = root.appending(path: "C", directoryHint: .isDirectory)
                let marker = b.appending(path: "note.txt")
                try Data("keep".utf8).write(to: marker)
                preferences.set([a.path, b.path, c.path], forKey: "sidebarFavoritePaths")

                let favorites = SidebarFavorites(preferences: preferences, home: root)
                let projects = try favorites.createGroup(named: "Projects").get()
                favorites.move(c, to: .group(projects.id))
                favorites.move(b, to: .group(projects.id))

                favorites.removeGroup(projects.id)

                #expect(favorites.groups.isEmpty)
                #expect(favorites.folders == [a, c, b])
                #expect(try Data(contentsOf: marker) == Data("keep".utf8))
            }
        }
    }

    @Test func persistsAndRestoresGroupsShortcutOrderAndExpandedStatesAcrossRelaunch() async throws {
        try await withTemporaryDirectory(subdirectories: ["A", "B", "C"]) { root in
            try withIsolatedPreferences { preferences in
                let a = root.appending(path: "A", directoryHint: .isDirectory)
                let b = root.appending(path: "B", directoryHint: .isDirectory)
                let c = root.appending(path: "C", directoryHint: .isDirectory)
                preferences.set([a.path, b.path, c.path], forKey: "sidebarFavoritePaths")

                let initial = SidebarFavorites(preferences: preferences, home: root)
                let active = try initial.createGroup(named: "Active").get()
                let archive = try initial.createGroup(named: "Archive").get()
                let empty = try initial.createGroup(named: "Empty").get()

                initial.move(b, to: .group(active.id))
                initial.move(a, to: .group(active.id))
                initial.move(c, to: .group(archive.id))
                initial.toggleGroupExpanded(archive.id)
                initial.setGroupExpanded(empty.id, isExpanded: false)

                let relaunched = SidebarFavorites(preferences: preferences, home: root)
                #expect(relaunched.folders.isEmpty)
                #expect(relaunched.groups == [
                    FavoriteGroup(id: active.id, name: "Active", folders: [b, a], isExpanded: true),
                    FavoriteGroup(id: archive.id, name: "Archive", folders: [c], isExpanded: false),
                    FavoriteGroup(id: empty.id, name: "Empty", folders: [], isExpanded: false)
                ])

                relaunched.applyFinderStyle()
                let afterReset = SidebarFavorites(preferences: preferences, home: root)
                #expect(afterReset.folders == afterReset.finderStyleFolders)
                #expect(afterReset.groups.isEmpty)
            }
        }
    }

    @Test func sanitizesDuplicatePathsAndInvalidStoredGroupsOnLoad() async throws {
        try await withTemporaryDirectory(subdirectories: ["A", "B", "C", "D"]) { root in
            try withIsolatedPreferences { preferences in
                let a = root.appending(path: "A", directoryHint: .isDirectory)
                let b = root.appending(path: "B", directoryHint: .isDirectory)
                let c = root.appending(path: "C", directoryHint: .isDirectory)
                let d = root.appending(path: "D", directoryHint: .isDirectory)
                preferences.set([a.path, a.path], forKey: "sidebarFavoritePaths")

                let payload: [[String: Any]] = [
                    ["id": UUID().uuidString, "name": "Projects", "paths": [a.path, b.path], "isExpanded": true],
                    ["id": UUID().uuidString, "name": "projects", "paths": [c.path], "isExpanded": false],
                    ["id": UUID().uuidString, "name": "   ", "paths": [d.path], "isExpanded": true]
                ]
                let data = try JSONSerialization.data(withJSONObject: payload)
                preferences.set(data, forKey: "sidebarFavoriteGroups")

                let favorites = SidebarFavorites(preferences: preferences, home: root)

                #expect(favorites.folders == [a, c, d])
                #expect(favorites.groups.count == 1)
                #expect(favorites.groups[0].name == "Projects")
                #expect(favorites.groups[0].folders == [b])
            }
        }
    }
}
