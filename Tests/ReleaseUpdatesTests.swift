import CryptoKit
import Foundation
import Testing
@testable import FileExplorer

struct ReleaseUpdatesTests {
    @Test func prereleaseOnlyFeedSelectsNewestCompatiblePrereleaseAndSkipsDraftsAndInvalidAssets() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            release("0.2.2", prerelease: true),
            release("0.2.10", prerelease: true),
            release("0.3.0", prerelease: true, architecture: "x86_64"),
            release("0.4.0", prerelease: false, draft: true),
            release("0.5.0", prerelease: true, digest: "sha256:invalid")
        ])
        let selected = try ReleaseUpdates.newestRelease(in: data, after: "0.2.1", architecture: "arm64")
        let update = try #require(selected)
        #expect(update.version == "0.2.10")
        #expect(update.prerelease)
        #expect(update.canInstallInApp)
        #expect(try ReleaseUpdates.newestRelease(in: data, after: "0.2.10", architecture: "arm64") == nil)
    }

    @Test func mixedFeedSelectsOnlyStableReleasesOnceAnyNonDraftStableExists() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            release("0.2.2", prerelease: false),
            release("0.2.10", prerelease: true),
            release("0.4.0", prerelease: false, draft: true),
            release("0.5.0", prerelease: false, digest: "sha256:invalid")
        ])
        let selected = try ReleaseUpdates.newestRelease(in: data, after: "0.2.1", architecture: "arm64")
        let update = try #require(selected)
        #expect(update.version == "0.2.2")
        #expect(!update.prerelease)
        #expect(try ReleaseUpdates.newestRelease(in: data, after: "0.2.2", architecture: "arm64") == nil)
    }

    @Test func mixedFeedIgnoresPrereleasesWhenOnlyNonDraftStableIsOlderOrIncompatible() throws {
        let olderStable = try JSONSerialization.data(withJSONObject: [
            release("0.2.0", prerelease: false),
            release("0.3.0", prerelease: true)
        ])
        #expect(try ReleaseUpdates.newestRelease(in: olderStable, after: "0.2.1", architecture: "arm64") == nil)

        let otherArchitectureStable = try JSONSerialization.data(withJSONObject: [
            release("0.3.0", prerelease: false, architecture: "x86_64"),
            release("0.4.0", prerelease: true, architecture: "arm64")
        ])
        #expect(try ReleaseUpdates.newestRelease(in: otherArchitectureStable, after: "0.2.1", architecture: "arm64") == nil)

        let invalidDigestStable = try JSONSerialization.data(withJSONObject: [
            release("0.3.0", prerelease: false, digest: "sha256:invalid"),
            release("0.4.0", prerelease: true)
        ])
        #expect(try ReleaseUpdates.newestRelease(in: invalidDigestStable, after: "0.2.1", architecture: "arm64") == nil)

        let nonSemverStable = try JSONSerialization.data(withJSONObject: [
            [
                "tag_name": "release-notes",
                "draft": false,
                "prerelease": false,
                "assets": []
            ],
            release("0.4.0", prerelease: true)
        ])
        #expect(try ReleaseUpdates.newestRelease(in: nonSemverStable, after: "0.2.1", architecture: "arm64") == nil)
    }

    @Test func diskImageReleaseMarksInAppInstallUnavailable() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            release("0.3.0", prerelease: false, format: "dmg")
        ])
        let selected = try ReleaseUpdates.newestRelease(in: data, after: "0.2.1", architecture: "arm64")
        let update = try #require(selected)
        #expect(update.version == "0.3.0")
        #expect(!update.prerelease)
        #expect(!update.canInstallInApp)
    }

    @MainActor
    @Test func dismissingUpdatePersistsAcrossRelaunchesAndNotifiesAgainForNewerVersion() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }

        let suite = "local.fileexplorer.updates.dismiss.\(UUID().uuidString)"
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }

        let initialFeed = root.appending(path: "releases-0.5.0.json")
        try JSONSerialization.data(withJSONObject: [
            release("0.5.0", prerelease: false, architecture: "universal")
        ]).write(to: initialFeed)

        let firstLaunch = SoftwareUpdates(
            preferences: preferences,
            environment: [
                "FILE_EXPLORER_PREFERENCES_SUITE": suite,
                "FILE_EXPLORER_RELEASES_JSON": initialFeed.path
            ],
            installedVersion: { "0.4.8" }
        )
        await firstLaunch.checkPeriodically()
        #expect(firstLaunch.available?.version == "0.5.0")
        #expect(firstLaunch.notifiedUpdate?.version == "0.5.0")

        firstLaunch.dismissNotification()
        #expect(firstLaunch.available?.version == "0.5.0")
        #expect(firstLaunch.notifiedUpdate == nil)
        #expect(preferences.string(forKey: SoftwareUpdates.dismissedVersionKey) == "0.5.0")

        let relaunchedSameVersion = SoftwareUpdates(
            preferences: preferences,
            environment: [
                "FILE_EXPLORER_PREFERENCES_SUITE": suite,
                "FILE_EXPLORER_RELEASES_JSON": initialFeed.path
            ],
            installedVersion: { "0.4.8" }
        )
        await relaunchedSameVersion.checkPeriodically()
        #expect(relaunchedSameVersion.available?.version == "0.5.0")
        #expect(relaunchedSameVersion.notifiedUpdate == nil)

        let newerFeed = root.appending(path: "releases-0.5.1.json")
        try JSONSerialization.data(withJSONObject: [
            release("0.5.0", prerelease: false, architecture: "universal"),
            release("0.5.1", prerelease: false, architecture: "universal")
        ]).write(to: newerFeed)

        let relaunchedNewerVersion = SoftwareUpdates(
            preferences: preferences,
            environment: [
                "FILE_EXPLORER_PREFERENCES_SUITE": suite,
                "FILE_EXPLORER_RELEASES_JSON": newerFeed.path
            ],
            installedVersion: { "0.4.8" }
        )
        await relaunchedNewerVersion.checkPeriodically()
        #expect(relaunchedNewerVersion.available?.version == "0.5.1")
        #expect(relaunchedNewerVersion.notifiedUpdate?.version == "0.5.1")
    }

    @MainActor
    @Test func mockReleaseFeedDisablesRealInstallAndExternalDiskImageDownload() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }

        let suite = "local.fileexplorer.updates.mock.\(UUID().uuidString)"
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }

        let zipFeed = root.appending(path: "releases-zip.json")
        try JSONSerialization.data(withJSONObject: [
            release("0.5.0", prerelease: false, architecture: "universal", format: "zip")
        ]).write(to: zipFeed)

        let zipUpdates = SoftwareUpdates(
            preferences: preferences,
            environment: [
                "FILE_EXPLORER_PREFERENCES_SUITE": suite,
                "FILE_EXPLORER_RELEASES_JSON": zipFeed.path
            ],
            installedVersion: { "0.4.8" }
        )
        await zipUpdates.checkPeriodically()
        #expect(zipUpdates.notifiedUpdate?.canInstallInApp == true)
        await zipUpdates.install()
        #expect(!zipUpdates.hasError)
        #expect(zipUpdates.notificationNotice == "Install and relaunch is disabled for mock release feeds.")

        let dmgFeed = root.appending(path: "releases-dmg.json")
        try JSONSerialization.data(withJSONObject: [
            release("0.5.0", prerelease: false, architecture: "universal", format: "dmg")
        ]).write(to: dmgFeed)

        var openedURLs: [URL] = []
        let dmgUpdates = SoftwareUpdates(
            preferences: preferences,
            environment: [
                "FILE_EXPLORER_PREFERENCES_SUITE": suite,
                "FILE_EXPLORER_RELEASES_JSON": dmgFeed.path
            ],
            installedVersion: { "0.4.8" },
            openExternalURL: { url in
                openedURLs.append(url)
                return true
            }
        )
        await dmgUpdates.checkPeriodically()
        #expect(dmgUpdates.notifiedUpdate?.canInstallInApp == false)
        dmgUpdates.openDownload()
        #expect(openedURLs.isEmpty)
        #expect(!dmgUpdates.hasError)
        #expect(dmgUpdates.notificationNotice == "Disk image download is disabled for mock release feeds.")
    }

    @MainActor
    @Test func mockReleaseFeedRequiresIsolatedPreferencesSuite() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }

        let suite = "local.fileexplorer.updates.guard.\(UUID().uuidString)"
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }

        let feed = root.appending(path: "releases.json")
        try JSONSerialization.data(withJSONObject: [
            release("0.5.0", prerelease: false, architecture: "universal")
        ]).write(to: feed)

        let missingSuite = SoftwareUpdates(
            preferences: preferences,
            environment: [
                "FILE_EXPLORER_RELEASES_JSON": feed.path,
                "XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"
            ],
            installedVersion: { "0.4.8" }
        )
        await missingSuite.checkPeriodically()
        #expect(missingSuite.available == nil)
        #expect(missingSuite.notifiedUpdate == nil)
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
        format: String = "zip", digest: String = "sha256:" + String(repeating: "a", count: 64)
    ) -> [String: Any] {
        let name = "FileExplorer-v\(version)-\(architecture).\(format)"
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
