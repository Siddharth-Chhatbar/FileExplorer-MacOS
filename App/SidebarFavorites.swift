import Foundation
import Observation

@MainActor
@Observable
final class SidebarFavorites {
    private let preferences: UserDefaults
    private let storageKey = "sidebarFavoritePaths"
    let finderStyleFolders: [URL]
    private(set) var folders: [URL]

    init(preferences: UserDefaults, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.preferences = preferences
        finderStyleFolders = [URL(fileURLWithPath: "/Applications", isDirectory: true)] +
            ["Desktop", "Documents", "Downloads"].map { home.appending(path: $0, directoryHint: .isDirectory) }
        if let paths = preferences.stringArray(forKey: storageKey) {
            folders = paths.map { URL(fileURLWithPath: $0, isDirectory: true) }
        } else {
            folders = finderStyleFolders
        }
    }

    func canAdd(_ folder: URL) -> Bool {
        !folders.contains(directoryURL(for: folder))
    }

    func add(_ folder: URL) {
        guard canAdd(folder) else { return }
        save(folders + [directoryURL(for: folder)])
    }

    func remove(_ folder: URL) {
        save(folders.filter { $0 != folder })
    }

    func canMove(_ folder: URL, by offset: Int) -> Bool {
        moveIndices(for: folder, by: offset) != nil
    }

    func move(_ folder: URL, by offset: Int) {
        guard let (source, destination) = moveIndices(for: folder, by: offset) else { return }
        move(from: source, to: destination)
    }

    func move(_ folder: URL, toPositionOf target: URL) {
        guard folder != target, let source = folders.firstIndex(of: folder),
              let destination = folders.firstIndex(of: target) else { return }
        move(from: source, to: destination)
    }

    private func move(from source: Int, to destination: Int) {
        var reordered = folders
        let folder = reordered.remove(at: source)
        reordered.insert(folder, at: destination)
        save(reordered)
    }

    func applyFinderStyle() {
        save(finderStyleFolders)
    }

    private func moveIndices(for folder: URL, by offset: Int) -> (Int, Int)? {
        guard let source = folders.firstIndex(of: folder), folders.indices.contains(source + offset) else { return nil }
        return (source, source + offset)
    }

    private func directoryURL(for folder: URL) -> URL {
        URL(fileURLWithPath: folder.standardizedFileURL.path, isDirectory: true)
    }

    private func save(_ folders: [URL]) {
        self.folders = folders
        preferences.set(folders.map(\.path), forKey: storageKey)
    }
}
