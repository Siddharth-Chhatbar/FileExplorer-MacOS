import AppKit
import CryptoKit
import Darwin
import Foundation
import Observation
import Security

struct ReleaseUpdate: Equatable, Sendable {
    let version: String
    let prerelease: Bool
    let downloadURL: URL
    let digest: String
    let size: Int

    var canInstallInApp: Bool { downloadURL.pathExtension == "zip" }
}

actor ReleaseUpdates {
    private static let repository = "Siddharth-Chhatbar/FileExplorer-MacOS"
    private static let releasesURL = URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=100")!
    private static let maximumDownloadSize = 256 * 1024 * 1024
    private let loadFeed: (@Sendable () async throws -> Data)?

    init(loadFeed: (@Sendable () async throws -> Data)? = nil) {
        self.loadFeed = loadFeed
    }

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browserDownloadUrl: URL
            let digest: String?
            let size: Int
            let state: String
        }

        let tagName: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    struct BundleIdentity: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t

        init(_ url: URL) throws {
            var metadata = stat()
            guard lstat(url.path, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFDIR else {
                throw Failure.installationChanged
            }
            device = metadata.st_dev
            inode = metadata.st_ino
        }
    }

    struct Installation: Sendable {
        let installedApp: URL
        let stagedApp: URL
        let directory: URL
        let original: BundleIdentity
        let replacement: BundleIdentity

        func exchangeBundles() throws {
            let installedIdentity = try BundleIdentity(installedApp)
            let stagedIdentity = try BundleIdentity(stagedApp)
            guard (installedIdentity == original && stagedIdentity == replacement)
                    || (installedIdentity == replacement && stagedIdentity == original) else {
                throw Failure.installationChanged
            }
            let result = renameatx_np(AT_FDCWD, stagedApp.path, AT_FDCWD, installedApp.path, UInt32(RENAME_SWAP))
            if result != 0 {
                let failure = POSIXErrorCode(rawValue: errno) ?? .EIO
                throw POSIXError(failure)
            }
        }
    }

    enum Failure: LocalizedError {
        case badResponse, invalidArchive, invalidApplication, readOnlyInstallation, installationChanged
        case browserBusy, relaunchFailed, unableToRelaunch(backup: URL)

        var errorDescription: String? {
            switch self {
            case .badResponse: "GitHub couldn’t provide update information. Try again later."
            case .invalidArchive: "The downloaded update archive couldn’t be verified."
            case .invalidApplication: "The archive doesn’t contain a compatible File Explorer update."
            case .readOnlyInstallation: "Move File Explorer to a writable Applications folder, then try again."
            case .installationChanged: "File Explorer was moved or replaced during the update. Relaunch it and try again."
            case .browserBusy: "Finish active file operations and close other copies of File Explorer, then try again."
            case .relaunchFailed: "The updated app quit during launch."
            case let .unableToRelaunch(backup): "The updated app couldn’t be opened. The previous app is at \(backup.path)."
            }
        }
    }

    func check(installedVersion: String) async throws -> ReleaseUpdate? {
        let data: Data
        if let loadFeed {
            data = try await loadFeed()
        } else {
            var request = URLRequest(url: Self.releasesURL, timeoutInterval: 20)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (downloaded, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url?.host == "api.github.com" else { throw Failure.badResponse }
            data = downloaded
        }
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        return try Self.newestRelease(in: data, after: installedVersion, architecture: architecture)
    }

    static func newestRelease(in data: Data, after installedVersion: String, architecture: String) throws -> ReleaseUpdate? {
        guard let installed = versionComponents(installedVersion) else { throw Failure.invalidApplication }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let published = try decoder.decode([Release].self, from: data).filter { !$0.draft }
        let hasStable = published.contains { !$0.prerelease }
        let candidates = hasStable ? published.filter { !$0.prerelease } : published
        var newest: ReleaseUpdate?
        var newestVersion = installed
        for release in candidates where release.tagName.hasPrefix("v") {
            let version = String(release.tagName.dropFirst())
            guard let components = versionComponents(version), newestVersion.lexicographicallyPrecedes(components) else { continue }
            let names = ["zip", "dmg"].flatMap { format in
                ["FileExplorer-\(release.tagName)-\(architecture).\(format)", "FileExplorer-\(release.tagName)-universal.\(format)"]
            }
            let assets = names.compactMap { name in release.assets.first { $0.name == name } }
            guard let asset = assets.first(where: {
                $0.state == "uploaded" && $0.size > 0 && $0.size <= maximumDownloadSize
                    && $0.browserDownloadUrl.absoluteString == "https://github.com/\(repository)/releases/download/\(release.tagName)/\($0.name)"
                    && validDigest($0.digest)
            }), let digest = asset.digest else { continue }
            newest = ReleaseUpdate(version: version, prerelease: release.prerelease, downloadURL: asset.browserDownloadUrl,
                                   digest: digest, size: asset.size)
            newestVersion = components
        }
        return newest
    }

    private static func versionComponents(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let numbers = parts.compactMap { part -> Int? in
            guard !part.isEmpty, part.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(part)
        }
        return numbers.count == 3 ? numbers : nil
    }

    private static func validDigest(_ digest: String?) -> Bool {
        guard let digest, digest.hasPrefix("sha256:"), digest.utf8.count == 71 else { return false }
        return digest.utf8.dropFirst(7).allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    func prepare(_ release: ReleaseUpdate, replacing app: URL) async throws -> Installation {
        let manager = FileManager.default
        guard app.pathExtension == "app", app == app.resolvingSymlinksInPath(),
              manager.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            throw Failure.readOnlyInstallation
        }
        let original = try BundleIdentity(app)
        let (download, response) = try await URLSession.shared.download(from: release.downloadURL)
        defer { try? manager.removeItem(at: download) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url?.scheme == "https" else {
            throw Failure.badResponse
        }
        guard try BundleIdentity(app) == original else { throw Failure.installationChanged }
        return try Self.stage(release, archive: download, replacing: app)
    }

    static func stage(_ release: ReleaseUpdate, archive: URL, replacing app: URL) throws -> Installation {
        let manager = FileManager.default
        let original = try BundleIdentity(app)
        let size = try archive.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard release.canInstallInApp, size == release.size, release.size <= maximumDownloadSize else {
            throw Failure.invalidArchive
        }

        let directory = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        var keepDirectory = false
        defer { if !keepDirectory { try? manager.removeItem(at: directory) } }
        let localArchive = directory.appending(path: "Update.zip")
        try manager.copyItem(at: archive, to: localArchive)
        let bytes = try Data(contentsOf: localArchive, options: .mappedIfSafe)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        guard release.digest == "sha256:\(digest)" else { throw Failure.invalidArchive }

        let extracted = directory.appending(path: "Extracted", directoryHint: .isDirectory)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", localArchive.path, extracted.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure.invalidArchive }

        let candidates = try manager.contentsOfDirectory(at: extracted, includingPropertiesForKeys: [.isSymbolicLinkKey])
        guard let current = Bundle(url: app), let identifier = current.bundleIdentifier,
              let candidate = try candidates.first(where: { candidate in
                  guard candidate.pathExtension == "app",
                        try candidate.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { return false }
                  return Bundle(url: candidate)?.bundleIdentifier == identifier
              }) else { throw Failure.invalidApplication }
        let stagedApp = directory.appending(path: app.lastPathComponent, directoryHint: .isDirectory)
        try manager.moveItem(at: candidate, to: stagedApp)
        try validate(stagedApp, version: release.version, identifier: identifier)
        try manager.removeItem(at: localArchive)
        try manager.removeItem(at: extracted)
        let replacement = try BundleIdentity(stagedApp)
        keepDirectory = true
        return Installation(installedApp: app, stagedApp: stagedApp, directory: directory, original: original, replacement: replacement)
    }

    private static func validate(_ application: URL, version: String, identifier: String) throws {
        #if arch(arm64)
        let architecture = NSBundleExecutableArchitectureARM64
        #else
        let architecture = NSBundleExecutableArchitectureX86_64
        #endif
        guard let bundle = Bundle(url: application), bundle.bundleIdentifier == identifier,
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version,
              bundle.executableArchitectures?.contains(NSNumber(value: architecture)) == true else {
            throw Failure.invalidApplication
        }
        if let minimum = bundle.object(forInfoDictionaryKey: "LSMinimumSystemVersion") as? String {
            let system = ProcessInfo.processInfo.operatingSystemVersion
            let current = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
            guard current.compare(minimum, options: .numeric) != .orderedAscending else {
                throw Failure.invalidApplication
            }
        }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(application as CFURL, [], &code) == errSecSuccess,
              let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode), nil) == errSecSuccess else {
            throw Failure.invalidApplication
        }
    }

    func exchange(_ installation: Installation) throws {
        try installation.exchangeBundles()
    }

    func discard(_ installation: Installation) {
        try? FileManager.default.removeItem(at: installation.directory)
    }
}

@MainActor @Observable
final class SoftwareUpdates {
    static let dismissedVersionKey = "dismissedSoftwareUpdateVersion"
    private static let lastCheckKey = "lastSoftwareUpdateCheck"
    #if DEBUG
    static let mockReleasesPathKey = "FILE_EXPLORER_RELEASES_JSON"
    #endif

    private let releases: ReleaseUpdates
    private let preferences: UserDefaults
    private let environment: [String: String]
    private let installedVersion: () -> String?
    private let openExternalURL: (URL) -> Bool
    private let usesMockFeed: Bool
    private var hasCheckedMockFeed = false
    private var dismissedVersion: String?
    private(set) var available: ReleaseUpdate?
    private(set) var isBusy = false
    private(set) var isInstalling = false
    private(set) var hasError = false
    private(set) var installError: String?
    private(set) var notificationNotice: String?
    private(set) var status = "Check GitHub for a newer release."

    var notifiedUpdate: ReleaseUpdate? {
        guard let available, available.version != dismissedVersion else { return nil }
        return available
    }

    init(
        preferences: UserDefaults,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        installedVersion: @escaping () -> String? = {
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        },
        openExternalURL: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) },
        loadFeed: (@Sendable () async throws -> Data)? = nil
    ) {
        self.preferences = preferences
        self.environment = environment
        self.installedVersion = installedVersion
        self.openExternalURL = openExternalURL
        dismissedVersion = preferences.string(forKey: Self.dismissedVersionKey)
        if let loadFeed {
            usesMockFeed = true
            releases = ReleaseUpdates(loadFeed: loadFeed)
        } else if let mockFeedURL = Self.mockFeedURL(in: environment) {
            usesMockFeed = true
            releases = ReleaseUpdates(loadFeed: { try Data(contentsOf: mockFeedURL) })
        } else {
            usesMockFeed = false
            releases = ReleaseUpdates()
        }
    }

    private static func mockFeedURL(in environment: [String: String]) -> URL? {
        #if DEBUG
        guard let suite = environment["FILE_EXPLORER_PREFERENCES_SUITE"], !suite.isEmpty,
              let path = environment[mockReleasesPathKey], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
        #else
        return nil
        #endif
    }

    func checkPeriodically() async {
        if usesMockFeed {
            guard !hasCheckedMockFeed else { return }
            hasCheckedMockFeed = true
            await check(automatically: true)
            return
        }
        guard environment["FILE_EXPLORER_PREFERENCES_SUITE"] == nil,
              environment["XCTestConfigurationFilePath"] == nil else { return }
        while !Task.isCancelled {
            await check(automatically: true)
            try? await Task.sleep(for: .seconds(6 * 60 * 60))
        }
    }

    func check(automatically: Bool = false) async {
        guard !isBusy else { return }
        if automatically, !usesMockFeed {
            if let lastCheck = preferences.object(forKey: Self.lastCheckKey) as? Date,
               Date().timeIntervalSince(lastCheck) < 6 * 60 * 60 { return }
        }
        guard let version = installedVersion() else { return }
        isBusy = true
        hasError = false
        installError = nil
        notificationNotice = nil
        status = "Checking for updates…"
        defer { isBusy = false }
        do {
            available = try await releases.check(installedVersion: version)
            preferences.set(Date(), forKey: Self.lastCheckKey)
            if let available {
                status = available.prerelease ? "Prerelease \(available.version) is available." : "Version \(available.version) is available."
            } else {
                status = "File Explorer is up to date."
            }
        } catch {
            hasError = true
            status = "Couldn’t check for updates. Try again later."
        }
    }

    func dismissNotification() {
        guard let available, !isBusy else { return }
        dismissedVersion = available.version
        installError = nil
        notificationNotice = nil
        preferences.set(available.version, forKey: Self.dismissedVersionKey)
    }

    func openDownload() {
        guard !isBusy, let available, !available.canInstallInApp else { return }
        if usesMockFeed {
            hasError = false
            installError = nil
            let message = "Disk image download is disabled for mock release feeds."
            notificationNotice = message
            status = message
            return
        }
        hasError = false
        installError = nil
        notificationNotice = nil
        if !openExternalURL(available.downloadURL) {
            hasError = true
            let message = "Couldn’t open the disk image download link."
            installError = message
            status = message
        }
    }

    func install() async {
        guard !isBusy, let available, available.canInstallInApp else { return }
        if usesMockFeed {
            hasError = false
            installError = nil
            let message = "Install and relaunch is disabled for mock release feeds."
            notificationNotice = message
            status = message
            return
        }
        let app = Bundle.main.bundleURL.resolvingSymlinksInPath()
        isBusy = true
        isInstalling = true
        hasError = false
        installError = nil
        notificationNotice = nil
        status = "Downloading and verifying version \(available.version)…"
        defer {
            isBusy = false
            isInstalling = false
        }
        do {
            let installation = try await releases.prepare(available, replacing: app)
            guard NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
                .allSatisfy({ $0.processIdentifier == ProcessInfo.processInfo.processIdentifier || $0.bundleURL?.resolvingSymlinksInPath() != app }),
                  FileOperations.reserveForAppUpdate() else {
                await releases.discard(installation)
                throw ReleaseUpdates.Failure.browserBusy
            }
            defer { FileOperations.finishAppUpdate() }
            do {
                status = "Installing version \(available.version)…"
                try await releases.exchange(installation)
            } catch {
                await releases.discard(installation)
                throw error
            }
            do {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.createsNewApplicationInstance = true
                configuration.environment = environment.filter { $0.key.hasPrefix("FILE_EXPLORER_") }
                let replacement = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
                for _ in 0..<50 where !replacement.isFinishedLaunching && !replacement.isTerminated {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                if replacement.isTerminated { throw ReleaseUpdates.Failure.relaunchFailed }
                if !replacement.isFinishedLaunching {
                    self.available = nil
                    hasError = true
                    status = "Couldn’t confirm that the updated app launched. The previous app is at \(installation.stagedApp.path)."
                    return
                }
            } catch {
                do { try await releases.exchange(installation) }
                catch { throw ReleaseUpdates.Failure.unableToRelaunch(backup: installation.stagedApp) }
                await releases.discard(installation)
                throw error
            }
            await releases.discard(installation)
            NSApp.terminate(nil)
        } catch {
            hasError = true
            let message = "Couldn’t install the update. \(error.localizedDescription)"
            installError = message
            status = message
        }
    }
}
