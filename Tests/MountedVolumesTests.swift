import AppKit
import Foundation
import os
import Testing
@testable import FileExplorer

@MainActor
struct MountedVolumesTests {
    @Test func classifiesExternalDrivesMemoryCardsAndFlashDrivesWhileExcludingInternalAndNetworkVolumes() async throws {
        try await withTemporaryDirectory(
            subdirectories: [
                "InternalData",
                "HiddenVolume",
                "NetworkShare",
                "ExternalSSD",
                "NonEjectableExternalHDD",
                "FlashDrive",
                "BuiltInSDCard",
                "IndeterminateExternal"
            ]
        ) { root in
            let candidates = [
                VolumeAttributes(
                    url: URL(fileURLWithPath: "/", isDirectory: true),
                    displayName: "Macintosh HD",
                    isLocal: true,
                    isInternal: true,
                    isRemovable: false,
                    isEjectable: false,
                    isBrowsable: true,
                    isRootFileSystem: true
                ),
                VolumeAttributes(
                    url: root.appending(path: "InternalData", directoryHint: .isDirectory),
                    displayName: "Internal Data",
                    isLocal: true,
                    isInternal: true,
                    isRemovable: false,
                    isEjectable: false,
                    isBrowsable: true,
                    isRootFileSystem: false
                ),
                VolumeAttributes(
                    url: root.appending(path: "HiddenVolume", directoryHint: .isDirectory),
                    displayName: "Preboot",
                    isLocal: true,
                    isInternal: false,
                    isRemovable: true,
                    isEjectable: true,
                    isBrowsable: false,
                    isRootFileSystem: false
                ),
                VolumeAttributes(
                    url: root.appending(path: "NetworkShare", directoryHint: .isDirectory),
                    displayName: "NAS",
                    isLocal: false,
                    isInternal: false,
                    isRemovable: false,
                    isEjectable: true,
                    isBrowsable: true,
                    isRootFileSystem: false
                ),
                VolumeAttributes(
                    url: root.appending(path: "ExternalSSD", directoryHint: .isDirectory),
                    displayName: "Samsung T7",
                    isLocal: true,
                    isInternal: false,
                    isRemovable: false,
                    isEjectable: true,
                    isBrowsable: true,
                    isRootFileSystem: false
                ),
                VolumeAttributes(
                    url: root.appending(path: "NonEjectableExternalHDD", directoryHint: .isDirectory),
                    displayName: "Archive Dock",
                    isLocal: true,
                    isInternal: false,
                    isRemovable: false,
                    isEjectable: false,
                    isBrowsable: true,
                    isRootFileSystem: false
                ),
                VolumeAttributes(
                    url: root.appending(path: "FlashDrive", directoryHint: .isDirectory),
                    displayName: "Installer USB",
                    isLocal: true,
                    isInternal: false,
                    isRemovable: true,
                    isEjectable: true,
                    isBrowsable: true,
                    isRootFileSystem: false
                ),
                VolumeAttributes(
                    url: root.appending(path: "BuiltInSDCard", directoryHint: .isDirectory),
                    displayName: "EOS_DIGITAL",
                    isLocal: true,
                    isInternal: true,
                    isRemovable: true,
                    isEjectable: true,
                    isBrowsable: true,
                    isRootFileSystem: false
                ),
                VolumeAttributes(
                    url: root.appending(path: "IndeterminateExternal", directoryHint: .isDirectory),
                    displayName: "Bridge Drive",
                    isLocal: true,
                    isInternal: nil,
                    isRemovable: false,
                    isEjectable: true,
                    isBrowsable: true,
                    isRootFileSystem: false
                )
            ]

            let normalized = MountedVolume.normalize(candidates)
            #expect(normalized.map(\.displayName) == [
                "Archive Dock",
                "Bridge Drive",
                "EOS_DIGITAL",
                "Installer USB",
                "Samsung T7"
            ])

            let byName = Dictionary(uniqueKeysWithValues: normalized.map { ($0.displayName, $0) })
            #expect(byName["Archive Dock"]?.isEjectable == false)
            #expect(byName["Archive Dock"]?.kind == .externalDrive)
            #expect(byName["Samsung T7"]?.isEjectable == true)
            #expect(byName["Samsung T7"]?.kind == .externalDrive)
            #expect(byName["Installer USB"]?.isEjectable == true)
            #expect(byName["Installer USB"]?.kind == .removableMedia)
            #expect(byName["EOS_DIGITAL"]?.isEjectable == true)
            #expect(byName["EOS_DIGITAL"]?.kind == .removableMedia)
            #expect(byName["Bridge Drive"]?.isEjectable == true)

            let restrictedAllowed = MountedVolume.normalize(candidates, allowHidden: true)
            #expect(restrictedAllowed.contains { $0.displayName == "Preboot" })
        }
    }

    @Test func volumeScopeRestrictsEnumerationAndBlocksEjectionOutsideAllowedRoot() async throws {
        try await withTemporaryDirectory(subdirectories: ["Allowed/DriveA", "Outside/RealDrive"]) { root in
            let allowedRoot = root.appending(path: "Allowed", directoryHint: .isDirectory)
            let allowedDrive = allowedRoot.appending(path: "DriveA", directoryHint: .isDirectory)
            let outsideDrive = root.appending(path: "Outside/RealDrive", directoryHint: .isDirectory)

            #expect(VolumeScope(environment: [:]) == .all)
            #expect(VolumeScope(environment: [VolumeScope.environmentKey: ""]) == .none)
            #expect(VolumeScope(environment: [VolumeScope.environmentKey: "   "]) == .none)

            let restricted = VolumeScope(environment: [VolumeScope.environmentKey: allowedRoot.path])
            #expect(restricted.contains(allowedDrive))
            #expect(!restricted.contains(outsideDrive))
            #expect(!VolumeScope.none.contains(allowedDrive))

            let outsideVolume = try #require(MountedVolume.classify(VolumeAttributes(
                url: outsideDrive,
                displayName: "RealDrive",
                isLocal: true,
                isInternal: false,
                isRemovable: true,
                isEjectable: true,
                isBrowsable: true,
                isRootFileSystem: false
            )))

            let blocked = await MountedVolumes.systemEject(outsideVolume, scope: restricted)
            #expect(ejectError(blocked) == .outsideAllowedScope(outsideVolume.url))

            let noneResult = await MountedVolumes.systemEject(outsideVolume, scope: .none)
            #expect(ejectError(noneResult) == .outsideAllowedScope(outsideVolume.url))
        }
    }

    @Test func hotplugAndReconnectionKeepMultipleVolumesWithoutDuplicatesOrChangingNavigation() async throws {
        try await withTemporaryDirectory(subdirectories: ["Local", "Volumes/DriveA", "Volumes/DriveB", "Volumes/Same1", "Volumes/Same2"]) { root in
            let local = root.appending(path: "Local", directoryHint: .isDirectory)
            let fileA = local.appending(path: "a.txt")
            let fileB = local.appending(path: "b.txt")
            try Data().write(to: fileA)
            try Data().write(to: fileB)

            let driveA = mockVolume(at: root.appending(path: "Volumes/DriveA", directoryHint: .isDirectory), name: "Studio SSD")
            let driveB = mockVolume(at: root.appending(path: "Volumes/DriveB", directoryHint: .isDirectory), name: "Camera Card", isRemovable: true)
            let sameOne = mockVolume(at: root.appending(path: "Volumes/Same1", directoryHint: .isDirectory), name: "UNTITLED", isRemovable: true)
            let sameTwo = mockVolume(at: root.appending(path: "Volumes/Same2", directoryHint: .isDirectory), name: "UNTITLED", isRemovable: true)

            let session = BrowserSession()
            defer { session.close() }
            await session.visit(local).value
            session.selection = [fileB]

            let driveAAttributes = VolumeAttributes(
                url: driveA.url,
                displayName: driveA.displayName,
                isLocal: true,
                isInternal: false,
                isRemovable: false,
                isEjectable: true,
                isBrowsable: true,
                isRootFileSystem: false
            )
            let driveBAttributes = VolumeAttributes(
                url: driveB.url,
                displayName: driveB.displayName,
                isLocal: true,
                isInternal: false,
                isRemovable: true,
                isEjectable: true,
                isBrowsable: true,
                isRootFileSystem: false
            )
            let sameOneAttributes = VolumeAttributes(
                url: sameOne.url,
                displayName: sameOne.displayName,
                isLocal: true,
                isInternal: false,
                isRemovable: true,
                isEjectable: true,
                isBrowsable: true,
                isRootFileSystem: false
            )
            let sameTwoAttributes = VolumeAttributes(
                url: sameTwo.url,
                displayName: sameTwo.displayName,
                isLocal: true,
                isInternal: false,
                isRemovable: true,
                isEjectable: true,
                isBrowsable: true,
                isRootFileSystem: false
            )

            let current = OSAllocatedUnfairLock(initialState: [driveAAttributes])
            let center = NotificationCenter()
            let manager = MountedVolumes(
                scope: .restricted(rootPath: MountedVolumes.canonicalPath(for: root.appending(path: "Volumes", directoryHint: .isDirectory))),
                notificationCenter: center,
                enumerate: { _ in
                    MountedVolume.normalize(current.withLock { $0 })
                },
                ejectVolume: { _, _ in .success(()) }
            )
            defer { manager.stop() }

            await manager.start()?.value
            #expect(manager.volumes == [driveA])
            #expect(session.directory == local.standardizedFileURL)
            #expect(session.selection == [fileB])

            current.withLock { $0 = [driveBAttributes, driveAAttributes, driveAAttributes, sameTwoAttributes, sameOneAttributes] }
            center.post(name: NSWorkspace.didMountNotification, object: nil, userInfo: [
                NSWorkspace.volumeURLUserInfoKey: driveB.url,
                NSWorkspace.localizedVolumeNameUserInfoKey: driveB.displayName
            ])
            try await waitUntil { manager.volumes.count == 4 }
            #expect(manager.volumes.map(\.displayName) == ["Camera Card", "Studio SSD", "UNTITLED", "UNTITLED"])

            current.withLock { $0 = [driveBAttributes] }
            center.post(name: NSWorkspace.didUnmountNotification, object: nil, userInfo: [
                NSWorkspace.volumeURLUserInfoKey: driveA.url,
                NSWorkspace.localizedVolumeNameUserInfoKey: driveA.displayName
            ])
            try await waitUntil { manager.volumes == [driveB] }

            current.withLock { $0 = [driveAAttributes, driveBAttributes] }
            center.post(name: NSWorkspace.didMountNotification, object: nil, userInfo: [
                NSWorkspace.volumeURLUserInfoKey: driveA.url,
                NSWorkspace.localizedVolumeNameUserInfoKey: driveA.displayName
            ])
            try await waitUntil { manager.volumes.count == 2 }
            #expect(manager.volumes.map(\.displayName) == ["Camera Card", "Studio SSD"])
            #expect(session.directory == local.standardizedFileURL)
            #expect(session.selection == [fileB])
            #expect(!session.canGoBack)
        }
    }

    @Test func ejectFailureRetainsMountedVolumeAndReportsErrorWithoutNavigating() async throws {
        try await withTemporaryDirectory(subdirectories: ["Volumes/DriveA"]) { root in
            let driveURL = root.appending(path: "Volumes/DriveA", directoryHint: .isDirectory)
            let fileURL = driveURL.appending(path: "locked.txt")
            try Data("busy".utf8).write(to: fileURL)

            let drive = mockVolume(at: driveURL, name: "Busy Drive")
            let nonEjectable = mockVolume(at: driveURL, name: "Fixed External", isEjectable: false)

            let session = BrowserSession()
            defer { session.close() }
            await session.visit(driveURL).value
            session.selection = [fileURL]

            let manager = MountedVolumes(
                scope: .restricted(rootPath: MountedVolumes.canonicalPath(for: root.appending(path: "Volumes", directoryHint: .isDirectory))),
                notificationCenter: NotificationCenter(),
                enumerate: { _ in [drive] },
                ejectVolume: { volume, _ in
                    .failure(.failed(volumeName: volume.displayName, reason: "The volume is in use."))
                }
            )
            defer { manager.stop() }
            await manager.refresh().value

            let nonEjectableResult = await manager.eject(nonEjectable)
            #expect(ejectError(nonEjectableResult) == .notEjectable("Fixed External"))

            let result = await manager.eject(drive)
            #expect(ejectError(result) == .failed(volumeName: "Busy Drive", reason: "The volume is in use."))
            #expect(manager.volumes == [drive])
            #expect(!manager.isEjecting(drive))
            #expect(!session.isUnavailable)
            #expect(session.directory == driveURL.standardizedFileURL)
            #expect(session.selection == [fileURL])

            if case let .failure(error) = result {
                session.reportEjectFailure(volume: drive, reason: error.localizedDescription)
            }
            #expect(session.operationFailures.count == 1)
            #expect(session.operationFailures.first?.kind == .eject(name: "Busy Drive", reason: "The volume is in use."))
        }
    }

    @Test func ejectAndDisconnectMarkAffectedTabsUnavailableAcrossWindowsWhileKeepingOtherTabsUsable() async throws {
        try await withTemporaryDirectory(subdirectories: ["Local", "Volumes/DriveA/Nested", "Volumes/DriveB"], canonicalize: true) { root in
            let local = root.appending(path: "Local", directoryHint: .isDirectory)
            let driveAURL = root.appending(path: "Volumes/DriveA", directoryHint: .isDirectory)
            let nestedURL = driveAURL.appending(path: "Nested", directoryHint: .isDirectory)
            let driveBURL = root.appending(path: "Volumes/DriveB", directoryHint: .isDirectory)

            let localFile = local.appending(path: "stay.txt")
            let nestedFile = nestedURL.appending(path: "clip.mov")
            let driveBFile = driveBURL.appending(path: "keep.txt")
            try Data().write(to: localFile)
            try Data().write(to: nestedFile)
            try Data().write(to: driveBFile)

            let driveA = mockVolume(at: driveAURL, name: "Media SSD")
            let driveB = mockVolume(at: driveBURL, name: "Scratch Card", isRemovable: true)

            let windowOneTabs = BrowserTabs()
            let rootTab = windowOneTabs.active
            await rootTab.visit(local).value
            await rootTab.visit(driveAURL).value

            await windowOneTabs.open(at: local).value
            let localTab = windowOneTabs.active
            await localTab.visit(local).value
            localTab.selection = [localFile]

            let windowTwoNestedTab = BrowserSession()
            await windowTwoNestedTab.visit(nestedURL).value
            windowTwoNestedTab.selection = [nestedFile]
            windowTwoNestedTab.beginRename()
            #expect(windowTwoNestedTab.renameDraft != nil)

            let windowTwoOtherVolumeTab = BrowserSession()
            await windowTwoOtherVolumeTab.visit(driveBURL).value
            windowTwoOtherVolumeTab.selection = [driveBFile]

            defer {
                windowOneTabs.closeAll()
                windowTwoNestedTab.close()
                windowTwoOtherVolumeTab.close()
            }

            let current = OSAllocatedUnfairLock(initialState: [driveA, driveB])
            let manager = MountedVolumes(
                scope: .restricted(rootPath: MountedVolumes.canonicalPath(for: root.appending(path: "Volumes", directoryHint: .isDirectory))),
                notificationCenter: NotificationCenter(),
                enumerate: { _ in current.withLock { $0 } },
                ejectVolume: { _, _ in
                    current.withLock { $0 = [driveB] }
                    return .success(())
                }
            )
            defer { manager.stop() }
            await manager.refresh().value
            #expect(manager.volumes == [driveA, driveB])

            let ejectResult = await manager.eject(driveA)
            #expect(ejectError(ejectResult) == nil)
            #expect(manager.volumes == [driveB])

            #expect(rootTab.isUnavailable)
            #expect(rootTab.unavailableVolume == BrowserSession.UnavailableVolume(
                volumeURL: driveA.url,
                volumeName: "Media SSD",
                directory: driveAURL.standardizedFileURL
            ))
            #expect(rootTab.directory == driveAURL.standardizedFileURL)
            #expect(rootTab.rows.isEmpty)
            #expect(rootTab.selection.isEmpty)
            #expect(rootTab.canGoBack)
            #expect(!rootTab.canPerform(.newFolder, on: rootTab.commandTargets))
            #expect(!rootTab.canPerform(.find, on: rootTab.commandTargets))
            #expect(!rootTab.canPerform(.pasteFiles, on: rootTab.commandTargets))
            #expect(!rootTab.canPerform(.properties, on: rootTab.commandTargets))
            #expect(rootTab.canPerform(.back, on: rootTab.commandTargets))
            #expect(rootTab.canPerform(.refresh, on: rootTab.commandTargets))

            #expect(windowTwoNestedTab.isUnavailable)
            #expect(windowTwoNestedTab.unavailableVolume?.volumeName == "Media SSD")
            #expect(windowTwoNestedTab.renameDraft == nil)
            #expect(windowTwoNestedTab.rows.isEmpty)

            #expect(!localTab.isUnavailable)
            #expect(localTab.directory == local.standardizedFileURL)
            #expect(localTab.selection == [localFile])
            #expect(localTab.canPerform(.newFolder, on: localTab.commandTargets))

            #expect(!windowTwoOtherVolumeTab.isUnavailable)
            #expect(windowTwoOtherVolumeTab.directory == driveBURL.standardizedFileURL)
            #expect(windowTwoOtherVolumeTab.selection == [driveBFile])
            #expect(windowTwoOtherVolumeTab.canPerform(.newFolder, on: windowTwoOtherVolumeTab.commandTargets))

            windowOneTabs.select(rootTab)
            await windowOneTabs.open(at: local).value
            #expect(windowOneTabs.active.directory == local.standardizedFileURL)
            #expect(!windowOneTabs.active.isUnavailable)

            await rootTab.back()?.value
            #expect(!rootTab.isUnavailable)
            #expect(rootTab.directory == local.standardizedFileURL)
            #expect(rootTab.rows.map(\.name) == ["stay.txt"])

            await windowTwoNestedTab.refreshCurrentFolder()?.value
            #expect(!windowTwoNestedTab.isUnavailable)
            #expect(windowTwoNestedTab.rows.map(\.name) == ["clip.mov"])
        }
    }

    @Test func unexpectedDisconnectNotificationMarksSearchingAndRemovedDirectoryTabsUnavailableAndIgnoresOutOfScopeUnmounts() async throws {
        try await withTemporaryDirectory(subdirectories: ["Allowed/DriveA/Sub", "Outside/RealDrive"]) { root in
            let allowedRoot = root.appending(path: "Allowed", directoryHint: .isDirectory)
            let driveAURL = allowedRoot.appending(path: "DriveA", directoryHint: .isDirectory)
            let subURL = driveAURL.appending(path: "Sub", directoryHint: .isDirectory)
            let outsideURL = root.appending(path: "Outside/RealDrive", directoryHint: .isDirectory)
            try Data().write(to: subURL.appending(path: "photo.jpg"))
            try Data().write(to: outsideURL.appending(path: "keep.txt"))

            let affectedSession = BrowserSession()
            let outsideSession = BrowserSession()
            defer {
                affectedSession.close()
                outsideSession.close()
            }

            await affectedSession.visit(subURL).value
            affectedSession.beginSearch()
            await affectedSession.updateSearch("photo")?.value
            #expect(affectedSession.search != nil)

            await outsideSession.visit(outsideURL).value
            #expect(outsideSession.rows.map(\.name) == ["keep.txt"])

            let center = NotificationCenter()
            let manager = MountedVolumes(
                scope: .restricted(rootPath: MountedVolumes.canonicalPath(for: allowedRoot)),
                notificationCenter: center,
                enumerate: { _ in [] },
                ejectVolume: { _, _ in .success(()) }
            )
            defer { manager.stop() }
            await manager.start()?.value

            center.post(name: NSWorkspace.didUnmountNotification, object: nil, userInfo: [
                NSWorkspace.volumeURLUserInfoKey: outsideURL,
                NSWorkspace.localizedVolumeNameUserInfoKey: "RealDrive"
            ])
            try await Task.sleep(for: .milliseconds(80))
            #expect(!outsideSession.isUnavailable)

            try FileManager.default.removeItem(at: driveAURL)
            center.post(name: NSWorkspace.didUnmountNotification, object: nil, userInfo: [
                NSWorkspace.volumeURLUserInfoKey: driveAURL,
                NSWorkspace.localizedVolumeNameUserInfoKey: "SD Card"
            ])
            try await waitUntil { affectedSession.isUnavailable }
            #expect(affectedSession.unavailableVolume?.volumeName == "SD Card")
            #expect(affectedSession.search == nil)
            #expect(affectedSession.rows.isEmpty)
            #expect(!outsideSession.isUnavailable)
        }
    }

    @Test func coalescedVolumeRefreshesConvergeToLatestStateWithoutStaleOverwrite() async throws {
        try await withTemporaryDirectory(subdirectories: ["Volumes/DriveA", "Volumes/DriveB"]) { root in
            let driveA = mockVolume(at: root.appending(path: "Volumes/DriveA", directoryHint: .isDirectory), name: "DriveA")
            let driveB = mockVolume(at: root.appending(path: "Volumes/DriveB", directoryHint: .isDirectory), name: "DriveB")

            let gate = AsyncValueGate<[MountedVolume]>()
            let latest = AsyncValueGate<[MountedVolume]>()
            let calls = OSAllocatedUnfairLock(initialState: 0)
            let manager = MountedVolumes(
                scope: .restricted(rootPath: MountedVolumes.canonicalPath(for: root.appending(path: "Volumes", directoryHint: .isDirectory))),
                notificationCenter: NotificationCenter(),
                enumerate: { _ in
                    let attempt = calls.withLock { count -> Int in
                        count += 1
                        return count
                    }
                    if attempt == 1 {
                        return await gate.hold([driveA])
                    }
                    return await latest.hold([driveB])
                },
                ejectVolume: { _, _ in .success(()) }
            )
            defer { manager.stop() }

            let firstRefresh = manager.refresh()
            await gate.waitUntilHeld()
            let coalescedRefresh = manager.refresh()
            await gate.release()
            await latest.waitUntilHeld()
            #expect(manager.volumes.isEmpty)
            await latest.release()
            await firstRefresh.value
            await coalescedRefresh.value

            #expect(calls.withLock { $0 } == 2)
            #expect(manager.volumes == [driveB])
        }
    }

    @Test func displayNamePrefersLocalizedVolumeNameAndFallsBackCleanly() {
        #expect(MountedVolumes.resolvedDisplayName(
            volumeLocalizedName: "Backup SSD",
            localizedName: "Fallback",
            volumeName: "RAW",
            fallbackPath: "/Volumes/RAW",
            fallbackComponent: "RAW"
        ) == "Backup SSD")
        #expect(MountedVolumes.resolvedDisplayName(
            volumeLocalizedName: "",
            localizedName: "Camera Card",
            volumeName: "CARD",
            fallbackPath: "/Volumes/CARD",
            fallbackComponent: "CARD"
        ) == "Camera Card")
        #expect(MountedVolumes.resolvedDisplayName(
            volumeLocalizedName: nil,
            localizedName: nil,
            volumeName: "UNTITLED",
            fallbackPath: "/Volumes/UNTITLED",
            fallbackComponent: "UNTITLED"
        ) == "UNTITLED")
        #expect(MountedVolumes.resolvedDisplayName(
            volumeLocalizedName: nil,
            localizedName: nil,
            volumeName: nil,
            fallbackPath: "/Volumes/USB",
            fallbackComponent: "USB"
        ) == "USB")
    }

    private func ejectError(_ result: Result<Void, VolumeEjectError>) -> VolumeEjectError? {
        switch result {
        case .success:
            nil
        case let .failure(error):
            error
        }
    }

    private func mockVolume(
        at url: URL,
        name: String,
        isRemovable: Bool = false,
        isEjectable: Bool = true
    ) -> MountedVolume {
        let attributes = VolumeAttributes(
            url: url,
            displayName: name,
            isLocal: true,
            isInternal: false,
            isRemovable: isRemovable,
            isEjectable: isEjectable,
            isBrowsable: true,
            isRootFileSystem: false
        )
        return MountedVolume.classify(attributes)!
    }
}
