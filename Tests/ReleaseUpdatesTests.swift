import CryptoKit
import Foundation
import Testing
@testable import FileExplorer

struct ReleaseUpdatesTests {
    @Test func newestInstallableReleaseIncludesPrereleasesAndSkipsDraftsAndOtherArchitectures() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            release("0.2.2", prerelease: false),
            release("0.2.10", prerelease: true),
            release("0.3.0", prerelease: true, architecture: "x86_64"),
            release("0.4.0", prerelease: false, draft: true),
            release("0.5.0", prerelease: false, digest: "sha256:invalid")
        ])
        let selected = try ReleaseUpdates.newestRelease(in: data, after: "0.2.1", architecture: "arm64")
        let update = try #require(selected)
        #expect(update.version == "0.2.10")
        #expect(update.prerelease)
        #expect(try ReleaseUpdates.newestRelease(in: data, after: "0.2.10", architecture: "arm64") == nil)
    }

    @Test func verifiedArchiveReplacesTheBundleAndLeavesPreferencesAndThePreviousBundleIntact() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let app = root.appending(path: "FileExplorer.app")
        let oldMarker = app.appending(path: "previous-build.txt")
        try manager.copyItem(at: Bundle.main.bundleURL, to: app)
        try Data("previous".utf8).write(to: oldMarker)

        let preferencesURL = root.appending(path: "preferences.plist")
        let suite = "local.fileexplorer.updates.tests.\(UUID().uuidString)"
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let values: [String: Any] = [
            "sidebarFavoritePaths": [root.appending(path: "B").path, root.appending(path: "A").path],
            "browseLayout": BrowseLayout.icons(.large).rawValue,
            "detailsSize": DetailsSize.large.rawValue,
            "iconGridSize": BrowseLayout.IconSize.large.rawValue
        ]
        for (key, value) in values { preferences.set(value, forKey: key) }
        let saved = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
        try saved.write(to: preferencesURL)

        let archive = root.appending(path: "Fixture.zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--keepParent", Bundle.main.bundleURL.path, archive.path]
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)

        let version = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let bytes = try Data(contentsOf: archive)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let downloadURL = try #require(URL(string: "https://github.com/example/Fixture.zip"))
        let badUpdate = ReleaseUpdate(version: version, prerelease: false, downloadURL: downloadURL,
                                      digest: "sha256:" + String(repeating: "0", count: 64), size: bytes.count)
        #expect(throws: ReleaseUpdates.Failure.self) {
            try ReleaseUpdates.stage(badUpdate, archive: archive, replacing: app)
        }
        #expect(try Data(contentsOf: oldMarker) == Data("previous".utf8))

        let update = ReleaseUpdate(version: version, prerelease: false, downloadURL: downloadURL,
                                   digest: "sha256:\(digest)", size: bytes.count)
        let installation = try ReleaseUpdates.stage(update, archive: archive, replacing: app)
        defer { try? manager.removeItem(at: installation.directory) }
        try installation.exchangeBundles()
        #expect(!manager.fileExists(atPath: oldMarker.path))
        #expect(manager.fileExists(atPath: installation.stagedApp.appending(path: oldMarker.lastPathComponent).path))
        #expect(try Data(contentsOf: preferencesURL) == saved)
        let reopened = try #require(UserDefaults(suiteName: suite))
        #expect(reopened.stringArray(forKey: "sidebarFavoritePaths") == [root.appending(path: "B").path, root.appending(path: "A").path])
        #expect(reopened.string(forKey: "browseLayout") == BrowseLayout.icons(.large).rawValue)
        #expect(reopened.integer(forKey: "detailsSize") == DetailsSize.large.rawValue)
        #expect(reopened.string(forKey: "iconGridSize") == BrowseLayout.IconSize.large.rawValue)
        try installation.exchangeBundles()
        #expect(manager.fileExists(atPath: oldMarker.path))
    }

    private func release(
        _ version: String, prerelease: Bool, draft: Bool = false, architecture: String = "arm64",
        digest: String = "sha256:" + String(repeating: "a", count: 64)
    ) -> [String: Any] {
        let name = "FileExplorer-v\(version)-\(architecture).zip"
        return [
            "tag_name": "v\(version)",
            "draft": draft,
            "prerelease": prerelease,
            "assets": [[
                "name": name,
                "browser_download_url": "https://github.com/Siddharth-Chhatbar/FileExplorer-MacOS/releases/download/v\(version)/\(name)",
                "digest": digest,
                "state": "uploaded",
                "size": 3
            ]]
        ]
    }
}
