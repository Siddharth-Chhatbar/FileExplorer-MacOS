import AppKit
import Foundation
import Observation

enum VolumeScope: Equatable, Sendable {
    case all
    case restricted(rootPath: String)
    case none

    static let environmentKey = "FILE_EXPLORER_VOLUMES_ROOT"

    init(environment: [String: String]) {
        guard let raw = environment[Self.environmentKey] else {
            self = .all
            return
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            self = .none
            return
        }
        self = .restricted(rootPath: MountedVolumes.canonicalPath(for: URL(fileURLWithPath: trimmed, isDirectory: true)))
    }

    func contains(_ url: URL) -> Bool {
        containsCanonicalPath(MountedVolumes.canonicalPath(for: url))
    }

    func containsCanonicalPath(_ canonicalPath: String) -> Bool {
        switch self {
        case .all:
            true
        case .none:
            false
        case let .restricted(rootPath):
            MountedVolumes.isPath(canonicalPath, insideVolume: rootPath)
        }
    }
}

struct VolumeAttributes: Equatable, Sendable {
    let url: URL
    let canonicalPath: String
    let displayName: String
    let isLocal: Bool?
    let isInternal: Bool?
    let isRemovable: Bool?
    let isEjectable: Bool?
    let isBrowsable: Bool?
    let isRootFileSystem: Bool?
    let uuid: String?

    init(
        url: URL,
        canonicalPath: String? = nil,
        displayName: String,
        isLocal: Bool?,
        isInternal: Bool?,
        isRemovable: Bool?,
        isEjectable: Bool?,
        isBrowsable: Bool?,
        isRootFileSystem: Bool?,
        uuid: String? = nil
    ) {
        self.url = URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: true)
        self.canonicalPath = canonicalPath.map(FolderWatcher.normalizePath) ?? MountedVolumes.canonicalPath(for: self.url)
        self.displayName = displayName
        self.isLocal = isLocal
        self.isInternal = isInternal
        self.isRemovable = isRemovable
        self.isEjectable = isEjectable
        self.isBrowsable = isBrowsable
        self.isRootFileSystem = isRootFileSystem
        self.uuid = uuid
    }
}

struct MountedVolume: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case externalDrive
        case removableMedia
    }

    let url: URL
    let canonicalPath: String
    let displayName: String
    let isEjectable: Bool
    let kind: Kind
    let uuid: String?

    var id: URL { url }
    var icon: String { "externaldrive" }

    static func classify(_ attributes: VolumeAttributes, allowHidden: Bool = false) -> MountedVolume? {
        guard attributes.isRootFileSystem != true,
              attributes.canonicalPath != "/",
              allowHidden || attributes.isBrowsable != false,
              attributes.isLocal == true else { return nil }
        let isExternal = attributes.isInternal == false
        let isRemovable = attributes.isRemovable == true
        let isEjectable = attributes.isEjectable == true
        guard isExternal || isRemovable || (attributes.isInternal == nil && isEjectable) else { return nil }
        let name = attributes.displayName.isEmpty
            ? (attributes.url.lastPathComponent.isEmpty ? attributes.url.path : attributes.url.lastPathComponent)
            : attributes.displayName
        return MountedVolume(
            url: attributes.url,
            canonicalPath: attributes.canonicalPath,
            displayName: name,
            isEjectable: isEjectable,
            kind: isRemovable ? .removableMedia : .externalDrive,
            uuid: attributes.uuid
        )
    }

    static func normalize(_ attributes: [VolumeAttributes], allowHidden: Bool = false) -> [MountedVolume] {
        var byPath: [String: MountedVolume] = [:]
        for item in attributes {
            guard let volume = classify(item, allowHidden: allowHidden) else { continue }
            if byPath[volume.canonicalPath] == nil {
                byPath[volume.canonicalPath] = volume
            }
        }
        return byPath.values.sorted { lhs, rhs in
            let nameOrder = lhs.displayName.localizedStandardCompare(rhs.displayName)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            return lhs.canonicalPath.localizedStandardCompare(rhs.canonicalPath) == .orderedAscending
        }
    }
}

enum VolumeEjectError: LocalizedError, Equatable, Sendable {
    case notEjectable(String)
    case outsideAllowedScope(URL)
    case failed(volumeName: String, reason: String)

    var errorDescription: String? {
        switch self {
        case let .notEjectable(name):
            "“\(name)” cannot be ejected."
        case let .outsideAllowedScope(url):
            "Ejecting “\(url.lastPathComponent)” is blocked outside the allowed test volumes root."
        case let .failed(_, reason):
            reason
        }
    }
}

@MainActor
@Observable
final class MountedVolumes {
    typealias EnumerateVolumes = @Sendable (VolumeScope) async -> [MountedVolume]
    typealias EjectVolume = @Sendable (MountedVolume, VolumeScope) async -> Result<Void, VolumeEjectError>
    typealias VolumeRemovedHandler = @MainActor (URL, String, String) -> Void

    private nonisolated static let resourceKeys: [URLResourceKey] = [
        .volumeNameKey,
        .volumeLocalizedNameKey,
        .localizedNameKey,
        .volumeIsLocalKey,
        .volumeIsInternalKey,
        .volumeIsRemovableKey,
        .volumeIsEjectableKey,
        .volumeIsBrowsableKey,
        .volumeIsRootFileSystemKey,
        .volumeUUIDStringKey
    ]

    let scope: VolumeScope
    private let notificationCenter: NotificationCenter
    private let enumerate: EnumerateVolumes
    private let ejectVolume: EjectVolume
    private let onVolumeRemoved: VolumeRemovedHandler

    private(set) var volumes: [MountedVolume] = []
    private(set) var ejectingURLs: Set<URL> = []
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var needsRefresh = false
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var observers: [any NSObjectProtocol] = []

    init(
        scope: VolumeScope = VolumeScope(environment: ProcessInfo.processInfo.environment),
        notificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        enumerate: @escaping EnumerateVolumes = MountedVolumes.systemEnumerate,
        ejectVolume: @escaping EjectVolume = MountedVolumes.systemEject,
        onVolumeRemoved: @escaping VolumeRemovedHandler = BrowserSession.handleVolumeRemoval
    ) {
        self.scope = scope
        self.notificationCenter = notificationCenter
        self.enumerate = enumerate
        self.ejectVolume = ejectVolume
        self.onVolumeRemoved = onVolumeRemoved
    }

    deinit {
        for observer in observers {
            notificationCenter.removeObserver(observer)
        }
    }

    func isEjecting(_ volume: MountedVolume) -> Bool {
        ejectingURLs.contains(volume.url)
    }

    @discardableResult
    func start() -> Task<Void, Never>? {
        guard !isStarted else { return refreshTask }
        isStarted = true
        let names: [Notification.Name] = [
            NSWorkspace.didMountNotification,
            NSWorkspace.didUnmountNotification,
            NSWorkspace.didRenameVolumeNotification
        ]
        observers = names.map { name in
            notificationCenter.addObserver(forName: name, object: nil, queue: nil) { [weak self] notification in
                let volumeURL = (notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)
                    ?? (notification.userInfo?["NSDevicePath"] as? String).map { URL(fileURLWithPath: $0, isDirectory: true) }
                let oldVolumeURL = notification.userInfo?[NSWorkspace.oldVolumeURLUserInfoKey] as? URL
                let localizedName = notification.userInfo?[NSWorkspace.localizedVolumeNameUserInfoKey] as? String
                let oldLocalizedName = notification.userInfo?[NSWorkspace.oldLocalizedVolumeNameUserInfoKey] as? String
                Task { @MainActor [weak self] in
                    self?.handleNotification(
                        name: name,
                        volumeURL: volumeURL,
                        oldVolumeURL: oldVolumeURL,
                        localizedName: localizedName,
                        oldLocalizedName: oldLocalizedName
                    )
                }
            }
        }
        return refresh()
    }

    func stop() {
        isStarted = false
        needsRefresh = false
        refreshTask?.cancel()
        refreshTask = nil
        for observer in observers {
            notificationCenter.removeObserver(observer)
        }
        observers.removeAll()
    }

    @discardableResult
    func refresh() -> Task<Void, Never> {
        if let refreshTask {
            needsRefresh = true
            return refreshTask
        }
        let enumerate = self.enumerate
        let scope = self.scope
        let task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                needsRefresh = false
                let updated = await enumerate(scope)
                guard !Task.isCancelled else { return }
                if needsRefresh { continue }
                apply(updated)
                refreshTask = nil
                return
            }
        }
        refreshTask = task
        return task
    }

    func eject(_ volume: MountedVolume) async -> Result<Void, VolumeEjectError> {
        guard volume.isEjectable else {
            return .failure(.notEjectable(volume.displayName))
        }
        guard !ejectingURLs.contains(volume.url) else { return .success(()) }
        ejectingURLs.insert(volume.url)
        let result = await ejectVolume(volume, scope)
        ejectingURLs.remove(volume.url)
        switch result {
        case .success:
            removeVolumeAndNotify(
                url: volume.url,
                displayName: volume.displayName,
                canonicalPath: volume.canonicalPath
            )
            _ = refresh()
        case .failure:
            break
        }
        return result
    }

    private func handleNotification(
        name: Notification.Name,
        volumeURL: URL?,
        oldVolumeURL: URL?,
        localizedName: String?,
        oldLocalizedName: String?
    ) {
        switch name {
        case NSWorkspace.didMountNotification:
            _ = refresh()
        case NSWorkspace.didUnmountNotification:
            if let volumeURL {
                handleUnmountEvent(url: volumeURL, displayName: localizedName)
            }
            _ = refresh()
        case NSWorkspace.didRenameVolumeNotification:
            if let oldVolumeURL, let volumeURL,
               oldVolumeURL.standardizedFileURL.path != volumeURL.standardizedFileURL.path {
                handleUnmountEvent(url: oldVolumeURL, displayName: oldLocalizedName ?? localizedName)
            }
            _ = refresh()
        default:
            break
        }
    }

    private func handleUnmountEvent(url: URL, displayName: String?) {
        let standardized = URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: true)
        if let existing = volumes.first(where: { $0.url == standardized }) {
            removeVolumeAndNotify(
                url: existing.url,
                displayName: existing.displayName,
                canonicalPath: existing.canonicalPath
            )
            return
        }
        let scope = self.scope
        Task { [weak self] in
            let canonicalPath = await Task.detached(priority: .userInitiated) {
                Self.canonicalPath(for: standardized)
            }.value
            guard let self, scope.containsCanonicalPath(canonicalPath) else { return }
            if let existing = volumes.first(where: { $0.canonicalPath == canonicalPath }) {
                removeVolumeAndNotify(
                    url: existing.url,
                    displayName: existing.displayName,
                    canonicalPath: existing.canonicalPath
                )
            } else {
                let name = (displayName?.isEmpty == false ? displayName : nil)
                    ?? (standardized.lastPathComponent.isEmpty ? standardized.path : standardized.lastPathComponent)
                onVolumeRemoved(standardized, name, canonicalPath)
            }
        }
    }

    private func apply(_ updated: [MountedVolume]) {
        let updatedPaths = Set(updated.map(\.canonicalPath))
        let removed = volumes.filter { !updatedPaths.contains($0.canonicalPath) }
        if volumes != updated {
            volumes = updated
        }
        for volume in removed {
            onVolumeRemoved(volume.url, volume.displayName, volume.canonicalPath)
        }
    }

    private func removeVolumeAndNotify(url: URL, displayName: String, canonicalPath: String) {
        volumes.removeAll { $0.canonicalPath == canonicalPath || $0.url == url }
        onVolumeRemoved(url, displayName, canonicalPath)
    }

    nonisolated static func systemEnumerate(scope: VolumeScope) async -> [MountedVolume] {
        guard scope != .none else { return [] }
        let options: FileManager.VolumeEnumerationOptions = scope == .all ? [.skipHiddenVolumes] : []
        let allowHidden = scope != .all
        let worker = Task.detached(priority: .userInitiated) {
            let urls = FileManager.default.mountedVolumeURLs(
                includingResourceValuesForKeys: resourceKeys,
                options: options
            ) ?? []
            let keySet = Set(resourceKeys)
            var attributes: [VolumeAttributes] = []
            for rawURL in urls {
                if Task.isCancelled { return [MountedVolume]() }
                let canonical = canonicalPath(for: rawURL)
                guard scope.containsCanonicalPath(canonical) else { continue }
                var freshURL = rawURL
                freshURL.removeAllCachedResourceValues()
                let values = try? freshURL.resourceValues(forKeys: keySet)
                let displayName = resolvedDisplayName(
                    volumeLocalizedName: values?.volumeLocalizedName,
                    localizedName: values?.localizedName,
                    volumeName: values?.volumeName,
                    fallbackPath: rawURL.path,
                    fallbackComponent: rawURL.lastPathComponent
                )
                attributes.append(VolumeAttributes(
                    url: rawURL,
                    canonicalPath: canonical,
                    displayName: displayName,
                    isLocal: values?.volumeIsLocal,
                    isInternal: values?.volumeIsInternal,
                    isRemovable: values?.volumeIsRemovable,
                    isEjectable: values?.volumeIsEjectable,
                    isBrowsable: values?.volumeIsBrowsable,
                    isRootFileSystem: values?.volumeIsRootFileSystem,
                    uuid: values?.volumeUUIDString
                ))
            }
            return MountedVolume.normalize(attributes, allowHidden: allowHidden)
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    nonisolated static func systemEject(_ volume: MountedVolume, scope: VolumeScope) async -> Result<Void, VolumeEjectError> {
        guard volume.isEjectable else {
            return .failure(.notEjectable(volume.displayName))
        }
        return await Task.detached(priority: .userInitiated) {
            guard scope.contains(volume.url), scope.containsCanonicalPath(volume.canonicalPath) else {
                return .failure(.outsideAllowedScope(volume.url))
            }
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: volume.url)
                return .success(())
            } catch {
                return .failure(.failed(volumeName: volume.displayName, reason: error.localizedDescription))
            }
        }.value
    }

    nonisolated static func resolvedDisplayName(
        volumeLocalizedName: String?,
        localizedName: String?,
        volumeName: String?,
        fallbackPath: String,
        fallbackComponent: String
    ) -> String {
        for candidate in [volumeLocalizedName, localizedName, volumeName] {
            if let candidate, !candidate.isEmpty { return candidate }
        }
        return fallbackComponent.isEmpty ? fallbackPath : fallbackComponent
    }

    nonisolated static func canonicalPath(for url: URL) -> String {
        let standardized = url.standardizedFileURL
        if let resolved = realpath(standardized.path, nil) {
            defer { free(resolved) }
            return FolderWatcher.normalizePath(String(cString: resolved))
        }
        var current = standardized
        var missingComponents: [String] = []
        while current.path != "/" {
            if let resolved = realpath(current.path, nil) {
                defer { free(resolved) }
                var base = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
                for component in missingComponents.reversed() {
                    base.appendPathComponent(component, isDirectory: true)
                }
                return FolderWatcher.normalizePath(base.standardizedFileURL.path)
            }
            missingComponents.append(current.lastPathComponent)
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            current = parent
        }
        return FolderWatcher.normalizePath(standardized.path)
    }

    nonisolated static func isPath(_ candidatePath: String, insideVolume volumePath: String) -> Bool {
        let candidate = FolderWatcher.normalizePath(candidatePath)
        let volume = FolderWatcher.normalizePath(volumePath)
        if candidate == volume { return true }
        let prefix = volume == "/" ? "/" : volume + "/"
        return candidate.hasPrefix(prefix)
    }
}
