import Darwin
import Foundation
import os

enum TransferOperation: Sendable {
    case copy, move
}

struct TransferBatch: Sendable {
    let operation: TransferOperation
    let sources: [URL]
    let destination: URL
}

enum TransferFailure: Equatable, Sendable {
    case nameCollision
    case destinationInsideSource
    case crossVolume
    case replacementSourceChanged
    case replacementDestinationChanged
    case replacementRecovery(URL)
    case filesystem(String)
}

private struct FileIdentity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let generation: UInt32
    let birth: FileTime

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        generation = info.st_gen
        birth = FileTime(info.st_birthtimespec)
    }
}

private struct FileTime: Equatable, Sendable {
    let seconds: Int
    let nanoseconds: Int

    init(_ time: timespec) {
        seconds = time.tv_sec
        nanoseconds = time.tv_nsec
    }
}

private struct FileVersion: Equatable, Sendable {
    let identity: FileIdentity
    let modification: FileTime
    let size: off_t
    let mode: mode_t
    let owner: uid_t
    let group: gid_t
    let flags: UInt32
    let links: nlink_t

    init(_ info: stat) {
        identity = FileIdentity(info)
        modification = FileTime(info.st_mtimespec)
        size = info.st_size
        mode = info.st_mode
        owner = info.st_uid
        group = info.st_gid
        flags = info.st_flags
        links = info.st_nlink
    }
}

struct CopyReplacement: Equatable, Identifiable, Sendable {
    let id = UUID()
    let source: URL
    let destination: URL
    fileprivate let directoryIdentity: FileIdentity
    fileprivate let sourceVersion: FileVersion
    fileprivate let sourceChangeTime: FileTime
    fileprivate let destinationVersion: FileVersion
    fileprivate let destinationChangeTime: FileTime

    fileprivate init(source: URL, destination: URL, directory: stat, sourceInfo: stat, destinationInfo: stat) {
        self.source = source
        self.destination = destination
        directoryIdentity = FileIdentity(directory)
        sourceVersion = FileVersion(sourceInfo)
        sourceChangeTime = FileTime(sourceInfo.st_ctimespec)
        destinationVersion = FileVersion(destinationInfo)
        destinationChangeTime = FileTime(destinationInfo.st_ctimespec)
    }
}

enum FileNameFailure: Error, Equatable, Sendable {
    case emptyName
    case invalidCharacter
    case reservedName
    case nameCollision
    case filesystem(String)

    var description: String {
        switch self {
        case .emptyName: "Enter a name."
        case .invalidCharacter: "Names can’t contain a slash or a null character."
        case .reservedName: "“.” and “..” are reserved names."
        case .nameCollision: "That name already exists in this folder."
        case let .filesystem(reason): reason
        }
    }
}

struct TrashResult: Equatable, Sendable {
    let source: URL
    let failure: String?
}

enum TransferOutcome: Equatable, Sendable {
    case transferred
    case replacementRequired(CopyReplacement)
    case failure(TransferFailure)
}

struct TransferResult: Equatable, Sendable {
    let source: URL
    let outcome: TransferOutcome
}

enum TransferProgress: Equatable, Sendable {
    case indeterminate
    case bytes(copied: Int64, total: Int64)
    case items(moved: Int, total: Int)
}

enum TransferEvent: Sendable {
    case started(at: ContinuousClock.Instant)
    case prepared(totalBytes: Int64?, progress: TransferProgress)
    case progress(TransferProgress)
    case itemFinished(TransferResult)
}

struct TransferJob: Sendable {
    private enum State: Sendable {
        case queued, running, canceling, finished
    }

    let id = UUID()
    let batch: TransferBatch
    fileprivate let replacement: CopyReplacement?
    private let state = OSAllocatedUnfairLock(initialState: State.queued)

    init(_ batch: TransferBatch) {
        self.batch = batch
        replacement = nil
    }

    init(replacing replacement: CopyReplacement) {
        batch = TransferBatch(operation: .copy, sources: [replacement.source], destination: replacement.destination)
        self.replacement = replacement
    }

    var isActive: Bool {
        state.withLock { $0 == .running || $0 == .canceling }
    }

    var isCanceling: Bool {
        state.withLock { $0 == .canceling }
    }

    @discardableResult
    func cancel() -> Bool {
        state.withLock {
            guard $0 == .running else { return false }
            $0 = .canceling
            return true
        }
    }

    fileprivate func start() {
        state.withLock { $0 = .running }
    }

    fileprivate func finish() {
        state.withLock { $0 = .finished }
    }

    fileprivate func checkCancellation() throws {
        if isCanceling { throw CancellationError() }
    }
}

enum FileOperations {
    private static let queue = DispatchQueue(label: "local.fileexplorer.transfer", qos: .userInitiated)
    private struct WriteState {
        var pending = 0
        var updating = false
    }
    private static let writes = OSAllocatedUnfairLock(initialState: WriteState())
    private static let updatingMessage = "File Explorer is installing an update."

    static func reserveForAppUpdate() -> Bool {
        writes.withLock { state in
            guard state.pending == 0, !state.updating else { return false }
            state.updating = true
            return true
        }
    }

    static func finishAppUpdate() {
        writes.withLock { $0.updating = false }
    }

    private static func beginWrite() -> Bool {
        writes.withLock { state in
            guard !state.updating else { return false }
            state.pending += 1
            return true
        }
    }

    private static func finishWrite() {
        writes.withLock { $0.pending -= 1 }
    }

    static func trash(
        _ sources: [URL],
        moveItem: @escaping @Sendable (URL) throws -> Void = {
            try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
        }
    ) async -> [TrashResult] {
        guard beginWrite() else { return sources.map { TrashResult(source: $0, failure: updatingMessage) } }
        defer { finishWrite() }
        return await withCheckedContinuation { continuation in
            queue.async {
                let results = sources.map { source in
                    do {
                        try moveItem(source)
                        return TrashResult(source: source, failure: nil)
                    } catch {
                        return TrashResult(source: source, failure: error.localizedDescription)
                    }
                }
                continuation.resume(returning: results)
            }
        }
    }

    static func rename(_ source: URL, to name: String) async -> Result<URL, FileNameFailure> {
        guard beginWrite() else { return .failure(.filesystem(updatingMessage)) }
        defer { finishWrite() }
        return await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: renameItem(source, to: name))
            }
        }
    }

    static let defaultNewFolderName = "New folder"

    static func createNewFolder(in directory: URL) async -> Result<URL, FileNameFailure> {
        guard beginWrite() else { return .failure(.filesystem(updatingMessage)) }
        defer { finishWrite() }
        return await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: createNewFolderOnDisk(in: directory))
            }
        }
    }

    private static func createNewFolderOnDisk(in directory: URL) -> Result<URL, FileNameFailure> {
        let base: URL
        do {
            base = try resolvedDirectory(directory)
        } catch {
            return .failure(.filesystem(error.localizedDescription))
        }
        var attempt = 1
        while true {
            let name = attempt == 1 ? defaultNewFolderName : "\(defaultNewFolderName) (\(attempt))"
            let destination = base.appending(component: name, directoryHint: .isDirectory)
            let code: Int32 = destination.withUnsafeFileSystemRepresentation { path in
                guard let path else { return EINVAL }
                return mkdir(path, 0o777) == 0 ? 0 : errno
            }
            if code == 0 { return .success(destination) }
            guard code == EEXIST else { return .failure(.filesystem(posixError(code).localizedDescription)) }
            attempt += 1
        }
    }

    static func invalidFileName(_ name: String) -> FileNameFailure? {
        guard !name.isEmpty else { return .emptyName }
        guard !name.utf8.contains(0), !name.utf8.contains(47) else { return .invalidCharacter }
        guard name != ".", name != ".." else { return .reservedName }
        return nil
    }

    private static func renameItem(_ source: URL, to name: String) -> Result<URL, FileNameFailure> {
        if let failure = invalidFileName(name) { return .failure(failure) }
        do {
            if source.lastPathComponent.utf8.elementsEqual(name.utf8) {
                _ = try fileInfo(at: source, followingSymlinks: false)
                return .success(source)
            }
            let destination = source.deletingLastPathComponent().appending(
                component: name,
                directoryHint: source.hasDirectoryPath ? .isDirectory : .notDirectory
            )
            guard try renameExclusively(source, to: destination) else { return .failure(.nameCollision) }
            return .success(destination)
        } catch {
            return .failure(.filesystem(error.localizedDescription))
        }
    }

    static func transfer(
        _ job: TransferJob,
        onSameVolume: @escaping @Sendable (dev_t, dev_t) -> Bool = { $0 == $1 },
        observe: (@Sendable (TransferEvent) -> Void)? = nil,
        beforeReplacementPublication: (@Sendable () -> Void)? = nil
    ) -> AsyncStream<TransferEvent> {
        AsyncStream { continuation in
            guard beginWrite() else {
                for source in job.batch.sources {
                    continuation.yield(.itemFinished(TransferResult(source: source, outcome: .failure(.filesystem(updatingMessage)))))
                }
                job.finish()
                continuation.finish()
                return
            }
            queue.async {
                defer { finishWrite() }
                func emit(_ event: TransferEvent) {
                    continuation.yield(event)
                    observe?(event)
                }

                job.start()
                defer {
                    job.finish()
                    continuation.finish()
                }

                emit(.started(at: .now))
                let batch = job.batch
                let inputs = batch.sources.map { source in
                    (source, Result {
                        try job.checkCancellation()
                        return try fileInfo(at: source, followingSymlinks: false)
                    })
                }
                let totalBytes = totalBytes(for: inputs, job: job)
                let progress = ProgressReporter(operation: batch.operation, totalBytes: totalBytes, totalItems: inputs.count, emit: emit)
                guard !job.isCanceling else { return }
                emit(.prepared(totalBytes: totalBytes, progress: progress.value))

                for (source, input) in inputs {
                    do {
                        try job.checkCancellation()
                        let outcome: TransferOutcome
                        if let replacement = job.replacement {
                            outcome = try replace(replacement, job: job, reportBytes: progress.addBytes, beforePublication: beforeReplacementPublication)
                        } else {
                            switch input {
                            case let .success(info):
                                outcome = try transfer(source, info: info, job: job, onSameVolume: onSameVolume, reportBytes: progress.addBytes)
                            case let .failure(error):
                                outcome = .failure(.filesystem(error.localizedDescription))
                            }
                        }
                        if batch.operation == .move, outcome == .transferred { progress.itemMoved() }
                        emit(.itemFinished(TransferResult(source: source, outcome: outcome)))
                    } catch is CancellationError {
                        break
                    } catch {
                        emit(.itemFinished(TransferResult(source: source, outcome: .failure(.filesystem(error.localizedDescription)))))
                    }
                }
            }
        }
    }

    private final class ProgressReporter {
        private let operation: TransferOperation
        private let totalItems: Int
        private let emit: (TransferEvent) -> Void
        private var totalBytes: Int64?
        private var copiedBytes: Int64 = 0
        private var movedItems: Int = 0
        private var nextUpdate: ContinuousClock.Instant?
        private var lastReported: TransferProgress?

        init(operation: TransferOperation, totalBytes: Int64?, totalItems: Int, emit: @escaping (TransferEvent) -> Void) {
            self.operation = operation
            self.totalBytes = totalBytes
            self.totalItems = totalItems
            self.emit = emit
        }

        var value: TransferProgress {
            if operation == .move { return .items(moved: movedItems, total: totalItems) }
            guard let totalBytes, totalBytes > 0 else { return .indeterminate }
            return .bytes(copied: copiedBytes, total: totalBytes)
        }

        func addBytes(_ count: Int64) {
            guard let totalBytes else { return }
            let (sum, overflow) = copiedBytes.addingReportingOverflow(count)
            if overflow || sum > totalBytes {
                self.totalBytes = nil
                publish(force: true)
            } else {
                copiedBytes = sum
                publish()
            }
        }

        func itemMoved() {
            movedItems += 1
            publish()
        }

        private func publish(force: Bool = false) {
            let now = ContinuousClock.now
            if !force, let nextUpdate, now < nextUpdate { return }
            let value = value
            guard value != lastReported else { return }
            lastReported = value
            nextUpdate = now + .milliseconds(100)
            emit(.progress(value))
        }
    }

    private static func totalBytes(for inputs: [(URL, Result<stat, Error>)], job: TransferJob) -> Int64? {
        var total: Int64 = 0
        for (source, input) in inputs {
            guard !job.isCanceling, let info = try? input.get(),
                  let size = byteCount(at: source, info: info, job: job) else { return nil }
            let (sum, overflow) = total.addingReportingOverflow(size)
            if overflow { return nil }
            total = sum
        }
        return total
    }

    private static func byteCount(at source: URL, info: stat, job: TransferJob) -> Int64? {
        switch info.st_mode & S_IFMT {
        case S_IFREG: return info.st_size
        case S_IFLNK: return 0
        case S_IFDIR where job.batch.operation == .copy: break
        default: return nil
        }

        return regularFileSize(in: source, isCancelled: { job.isCanceling })
    }

    static func regularFileSize(
        in directory: URL,
        skipNonRegularFiles: Bool = false,
        isCancelled: () -> Bool = { false }
    ) -> Int64? {
        guard !isCancelled() else { return nil }
        return directory.withUnsafeFileSystemRepresentation { rootPath in
            guard let rootPath, let pathCopy = strdup(rootPath) else { return nil }
            defer { free(pathCopy) }
            var paths: [UnsafeMutablePointer<CChar>?] = [pathCopy, nil]
            guard let tree = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return nil }
            defer { fts_close(tree) }

            var total: Int64 = 0
            errno = 0
            while let node = fts_read(tree) {
                guard !isCancelled() else { return nil }
                let info = Int32(node.pointee.fts_info)
                if node.pointee.fts_level == 0 {
                    if info == FTS_DNR || info == FTS_ERR || info == FTS_NS { return nil }
                    continue
                }
                switch info {
                case FTS_D, FTS_DP, FTS_SL, FTS_SLNONE:
                    continue
                case FTS_F:
                    guard let statPointer = node.pointee.fts_statp else { return nil }
                    let (sum, overflow) = total.addingReportingOverflow(Int64(statPointer.pointee.st_size))
                    if overflow { return nil }
                    total = sum
                case FTS_DEFAULT:
                    if skipNonRegularFiles { continue }
                    return nil
                case FTS_DNR, FTS_ERR, FTS_NS, FTS_DC:
                    return nil
                default:
                    continue
                }
            }
            if errno != 0 { return nil }
            return !isCancelled() ? total : nil
        }
    }

    static func matchingDirectoryPaths(_ candidates: Set<URL>, affected: Set<URL>) async -> Set<String> {
        let paths = Set(affected.map(\.path))
        let aliases = candidates.filter { !paths.contains($0.path) }
        guard !aliases.isEmpty else { return paths }

        return await Task.detached(priority: .userInitiated) {
            let directories = affected.compactMap { try? fileInfo(at: $0, followingSymlinks: true) }
            return paths.union(aliases.compactMap { url in
                guard let info = try? fileInfo(at: url, followingSymlinks: true),
                      directories.contains(where: { sameFile(info, $0) }) else { return nil }
                return url.path
            })
        }.value
    }

    static func matchingSearchRoots(_ roots: Set<URL>, affected: Set<URL>) async -> Set<URL> {
        guard !roots.isEmpty else { return [] }
        return await Task.detached(priority: .userInitiated) {
            let paths = affected.map(\.pathComponents)
            let resolvedPaths = affected.compactMap { try? resolvedDirectory($0).pathComponents }
            return roots.filter { root in
                if paths.contains(where: { $0.starts(with: root.pathComponents) }) { return true }
                guard let resolvedRoot = try? resolvedDirectory(root).pathComponents else { return false }
                return resolvedPaths.contains { $0.starts(with: resolvedRoot) }
            }
        }.value
    }

    private static func transfer(
        _ source: URL,
        info sourceInfo: stat,
        job: TransferJob,
        onSameVolume: (dev_t, dev_t) -> Bool,
        reportBytes: @escaping (Int64) -> Void
    ) throws -> TransferOutcome {
        let batch = job.batch
        do {
            let directory = try resolvedDirectory(batch.destination)
            let parent = try fileInfo(at: source.deletingLastPathComponent(), followingSymlinks: true)
            let destinationInfo = try fileInfo(at: directory, followingSymlinks: true)
            if batch.operation == .move,
               !onSameVolume(parent.st_dev, destinationInfo.st_dev) || !onSameVolume(sourceInfo.st_dev, destinationInfo.st_dev) {
                return .failure(.crossVolume)
            }

            let isDirectory = sourceInfo.st_mode & S_IFMT == S_IFDIR
            if isDirectory, try contains(directory, inside: sourceInfo) {
                return .failure(.destinationInsideSource)
            }

            let sameFolder = sameFile(parent, destinationInfo)
            let directoryHint: URL.DirectoryHint = isDirectory ? .isDirectory : .notDirectory
            let published = directory.appending(path: source.lastPathComponent, directoryHint: directoryHint)
            if !sameFolder {
                do {
                    let existing = try fileInfo(at: published, followingSymlinks: false)
                    return collision(source, info: sourceInfo, batch: batch, directory: destinationInfo, existing: existing)
                } catch let error as POSIXError where error.code == .ENOENT {}
            }

            switch batch.operation {
            case .copy:
                let outcome = try copy(source, into: directory, published: published, sameFolder: sameFolder, directoryHint: directoryHint, job: job, reportBytes: reportBytes)
                if outcome == .failure(.nameCollision), let existing = try? fileInfo(at: published, followingSymlinks: false) {
                    return collision(source, info: sourceInfo, batch: batch, directory: destinationInfo, existing: existing)
                }
                return outcome
            case .move:
                if sameFolder { return .failure(.nameCollision) }
                try job.checkCancellation()
                return try renameExclusively(source, to: published) ? .transferred : .failure(.nameCollision)
            }
        } catch let error as POSIXError where batch.operation == .move && error.code == .EXDEV {
            return .failure(.crossVolume)
        }
    }

    private static func collision(_ source: URL, info: stat, batch: TransferBatch, directory: stat, existing: stat) -> TransferOutcome {
        guard batch.operation == .copy, info.st_mode & S_IFMT == S_IFREG, existing.st_mode & S_IFMT == S_IFREG else {
            return .failure(.nameCollision)
        }
        return .replacementRequired(CopyReplacement(
            source: source, destination: batch.destination, directory: directory,
            sourceInfo: info, destinationInfo: existing
        ))
    }

    private static func copy(
        _ source: URL,
        into directory: URL,
        published: URL,
        sameFolder: Bool,
        directoryHint: URL.DirectoryHint,
        job: TransferJob,
        reportBytes: @escaping (Int64) -> Void
    ) throws -> TransferOutcome {
        try job.checkCancellation()
        let staging = directory.appending(path: ".file-explorer-copy-\(UUID())", directoryHint: .isDirectory)
        try staging.withUnsafeFileSystemRepresentation { path in
            guard let path else { throw POSIXError(.EINVAL) }
            guard mkdir(path, 0o700) == 0 else { throw posixError(errno) }
        }
        defer { removeStaging(staging) }

        let staged = staging.appending(path: "item")
        let isDirectory = directoryHint == .isDirectory
        let copy = StagedCopy(job: job, reportBytes: reportBytes)
        try copy.write(source, to: staged, recursive: isDirectory)
        try job.checkCancellation()
        if !sameFolder {
            return try renameExclusively(staged, to: published) ? .transferred : .failure(.nameCollision)
        }

        let isPackage = isDirectory && (try? source.resourceValues(forKeys: [.isPackageKey]).isPackage) == true
        let pathExtension = isDirectory && !isPackage ? "" : source.pathExtension
        let name = pathExtension.isEmpty ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
        let nameExtension = pathExtension.isEmpty ? "" : ".\(pathExtension)"
        var number = 1
        while true {
            let suffix = number == 1 ? " - copy" : " - copy \(number)"
            let duplicate = directory.appending(path: name + suffix + nameExtension, directoryHint: directoryHint)
            try job.checkCancellation()
            if try renameExclusively(staged, to: duplicate) { return .transferred }
            number += 1
        }
    }

    private static func replace(
        _ replacement: CopyReplacement,
        job: TransferJob,
        reportBytes: @escaping (Int64) -> Void,
        beforePublication: (() -> Void)?
    ) throws -> TransferOutcome {
        func sourceMatches(_ info: stat?) -> Bool {
            guard let info else { return false }
            return FileVersion(info) == replacement.sourceVersion && FileTime(info.st_ctimespec) == replacement.sourceChangeTime
        }

        func directoryMatches() -> Bool {
            guard let info = try? fileInfo(at: replacement.destination, followingSymlinks: true) else { return false }
            return FileIdentity(info) == replacement.directoryIdentity
        }

        let name = replacement.source.lastPathComponent
        guard sourceMatches(try? fileInfo(at: replacement.source, followingSymlinks: false)) else {
            return .failure(.replacementSourceChanged)
        }
        guard directoryMatches() else { return .failure(.replacementDestinationChanged) }
        let source = try openFile(replacement.source, flags: O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        defer { close(source) }
        let directory = try openFile(replacement.destination, flags: O_RDONLY | O_DIRECTORY)
        defer { close(directory) }

        func destinationMatches() -> Bool {
            guard let info = try? entryInfo(in: directory, name: name) else { return false }
            return FileVersion(info) == replacement.destinationVersion && FileTime(info.st_ctimespec) == replacement.destinationChangeTime
        }

        guard sourceMatches(try descriptorInfo(source)) else { return .failure(.replacementSourceChanged) }
        guard FileIdentity(try descriptorInfo(directory)) == replacement.directoryIdentity,
              directoryMatches(), destinationMatches() else {
            return .failure(.replacementDestinationChanged)
        }
        try job.checkCancellation()
        let stagingName = ".file-explorer-copy-\(UUID())"
        guard mkdirat(directory, stagingName, 0o700) == 0 else { throw posixError(errno) }
        let staging = openat(directory, stagingName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard staging >= 0 else { throw posixError(errno) }
        defer { close(staging) }
        let stagingIdentity = FileIdentity(try descriptorInfo(staging))
        defer {
            if let info = try? entryInfo(in: directory, name: stagingName), FileIdentity(info) == stagingIdentity {
                _ = unlinkat(directory, stagingName, AT_REMOVEDIR)
            }
        }
        let item = "item"
        let staged = openat(staging, item, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard staged >= 0 else { throw posixError(errno) }
        defer { close(staged) }
        var ownsStagedEntry = true
        defer {
            if ownsStagedEntry {
                removeStagedFile(staged, in: staging, name: item)
            }
        }

        try StagedCopy(job: job, reportBytes: reportBytes).write(from: source, to: staged)
        guard sourceMatches(try descriptorInfo(source)),
              sourceMatches(try? fileInfo(at: replacement.source, followingSymlinks: false)) else {
            return .failure(.replacementSourceChanged)
        }
        guard directoryMatches(), destinationMatches() else { return .failure(.replacementDestinationChanged) }
        let stagedVersion = FileVersion(try descriptorInfo(staged))
        guard let stagedInfo = try? entryInfo(in: staging, name: item), FileVersion(stagedInfo) == stagedVersion else {
            return .failure(.replacementDestinationChanged)
        }

        beforePublication?()
        try job.checkCancellation()
        do {
            try swapEntries(in: staging, item, with: name, in: directory)
        } catch let error as POSIXError {
            guard directoryMatches(), destinationMatches() else { return .failure(.replacementDestinationChanged) }
            throw error
        }
        ownsStagedEntry = false

        let displaced = try? entryInfo(in: staging, name: item)
        let published = try? entryInfo(in: directory, name: name)
        if let displaced, let published, directoryMatches(),
           FileVersion(published) == stagedVersion, FileVersion(displaced) == replacement.destinationVersion {
            if let current = try? entryInfo(in: staging, name: item),
               FileVersion(current) == replacement.destinationVersion,
               FileTime(current.st_ctimespec) == FileTime(displaced.st_ctimespec),
               unlinkat(staging, item, 0) == 0 {
                return .transferred
            }
        } else if let published,
                  FileVersion(published) == stagedVersion,
                  (try? swapEntries(in: staging, item, with: name, in: directory)) != nil,
                  let restored = try? entryInfo(in: staging, name: item),
                  FileVersion(restored) == stagedVersion {
            ownsStagedEntry = true
            return .failure(.replacementDestinationChanged)
        }
        let recovery = (descriptorPath(staging) ?? replacement.destination.appending(path: stagingName))
            .appending(path: item)
        return .failure(.replacementRecovery(recovery))
    }

    private static func swapEntries(in staging: Int32, _ item: String, with name: String, in directory: Int32) throws {
        guard renameatx_np(staging, item, directory, name, UInt32(RENAME_SWAP)) == 0 else { throw posixError(errno) }
    }

    private static func removeStagedFile(_ descriptor: Int32, in staging: Int32, name: String) {
        guard let original = try? descriptorInfo(descriptor),
              let info = try? entryInfo(in: staging, name: name),
              sameFile(info, original), info.st_nlink == 1 else { return }
        if unlinkat(staging, name, 0) == 0 { return }

        let removableFlags = UInt32(UF_IMMUTABLE | UF_APPEND)
        guard let current = try? descriptorInfo(descriptor),
              current.st_nlink == 1, current.st_flags & removableFlags != 0,
              fchflags(descriptor, current.st_flags & ~removableFlags) == 0,
              let remaining = try? entryInfo(in: staging, name: name),
              sameFile(remaining, original) else { return }
        _ = unlinkat(staging, name, 0)
    }

    private static func openFile(_ url: URL, flags: Int32) throws -> Int32 {
        try url.withUnsafeFileSystemRepresentation { path in
            guard let path else { throw POSIXError(.EINVAL) }
            let descriptor = open(path, flags)
            guard descriptor >= 0 else { throw posixError(errno) }
            return descriptor
        }
    }

    private static func descriptorPath(_ descriptor: Int32) -> URL? {
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        return path.withUnsafeMutableBufferPointer { buffer in
            guard let base = buffer.baseAddress, fcntl(descriptor, F_GETPATH, base) == 0 else { return nil }
            return URL(fileURLWithFileSystemRepresentation: base, isDirectory: true, relativeTo: nil)
        }
    }

    private static func descriptorInfo(_ descriptor: Int32) throws -> stat {
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw posixError(errno) }
        return info
    }

    private static func entryInfo(in directory: Int32, name: String) throws -> stat {
        var info = stat()
        guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw posixError(errno) }
        return info
    }

    private static func removeStaging(_ staging: URL) {
        let manager = FileManager.default
        do {
            try manager.removeItem(at: staging)
        } catch {
            try? makeStagingRemovable(staging)
            try? manager.removeItem(at: staging)
        }
    }

    private static func makeStagingRemovable(_ item: URL) throws {
        let info = try fileInfo(at: item, followingSymlinks: false)
        let isDirectory = info.st_mode & S_IFMT == S_IFDIR
        try item.withUnsafeFileSystemRepresentation { path in
            guard let path else { throw POSIXError(.EINVAL) }
            let removableFlags = UInt32(UF_IMMUTABLE | UF_APPEND)
            if info.st_flags & removableFlags != 0, lchflags(path, info.st_flags & ~removableFlags) != 0 {
                throw posixError(errno)
            }
            if isDirectory, fchmodat(AT_FDCWD, path, info.st_mode | S_IRWXU, AT_SYMLINK_NOFOLLOW) != 0 {
                throw posixError(errno)
            }
        }
        if isDirectory {
            for child in try FileManager.default.contentsOfDirectory(at: item, includingPropertiesForKeys: nil) {
                try makeStagingRemovable(child)
            }
        }
    }

    private final class StagedCopy {
        let job: TransferJob
        let reportBytes: (Int64) -> Void
        var copiedInFile: Int64 = 0
        var callbackError: Int32?

        init(job: TransferJob, reportBytes: @escaping (Int64) -> Void) {
            self.job = job
            self.reportBytes = reportBytes
        }

        func write(_ source: URL, to destination: URL, recursive: Bool) throws {
            var flags = COPYFILE_ALL | COPYFILE_EXCL | COPYFILE_NOFOLLOW | COPYFILE_DATA_SPARSE
            if recursive { flags |= COPYFILE_RECURSIVE }
            try write { state in
                try source.withUnsafeFileSystemRepresentation { sourcePath in
                    try destination.withUnsafeFileSystemRepresentation { destinationPath in
                        guard let sourcePath, let destinationPath else { throw POSIXError(.EINVAL) }
                        return copyfile(sourcePath, destinationPath, state, UInt32(flags))
                    }
                }
            }
        }

        func write(from source: Int32, to destination: Int32) throws {
            try write { state in
                fcopyfile(source, destination, state, UInt32(COPYFILE_ALL | COPYFILE_DATA_SPARSE))
            }
        }

        private func write(_ copyFile: (copyfile_state_t) throws -> Int32) throws {
            guard let state = copyfile_state_alloc() else { throw POSIXError(.ENOMEM) }
            defer { copyfile_state_free(state) }

            let callback: copyfile_callback_t = { kind, stage, state, _, _, pointer in
                guard let state, let pointer else { return COPYFILE_QUIT }
                let copy = Unmanaged<StagedCopy>.fromOpaque(pointer).takeUnretainedValue()
                return copy.status(kind: kind, stage: stage, state: state)
            }
            guard copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self)) == 0,
                  copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(self).toOpaque()) == 0 else {
                throw posixError(errno)
            }

            let status = try copyFile(state)
            let code = errno
            try job.checkCancellation()
            if let callbackError { throw posixError(callbackError) }
            guard status == 0 else { throw posixError(code) }
        }

        private func status(kind: Int32, stage: Int32, state: copyfile_state_t) -> Int32 {
            let code = errno
            if job.isCanceling { return COPYFILE_QUIT }
            if stage == COPYFILE_ERR {
                callbackError = code == 0 ? EIO : code
                return COPYFILE_QUIT
            }
            if kind == COPYFILE_RECURSE_FILE, stage == COPYFILE_START {
                copiedInFile = 0
            }
            if kind == COPYFILE_COPY_DATA, stage == COPYFILE_PROGRESS {
                var copied: off_t = 0
                if copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied) == 0, copied > copiedInFile {
                    let delta = copied - copiedInFile
                    copiedInFile = copied
                    reportBytes(delta)
                }
            }
            return job.isCanceling ? COPYFILE_QUIT : COPYFILE_CONTINUE
        }
    }

    private static func renameExclusively(_ source: URL, to destination: URL) throws -> Bool {
        try source.withUnsafeFileSystemRepresentation { sourcePath in
            try destination.withUnsafeFileSystemRepresentation { destinationPath in
                guard let sourcePath, let destinationPath else { throw POSIXError(.EINVAL) }
                if renameatx_np(AT_FDCWD, sourcePath, AT_FDCWD, destinationPath, UInt32(RENAME_EXCL)) == 0 {
                    return true
                }
                let code = errno
                if code == EEXIST { return false }
                throw posixError(code)
            }
        }
    }

    private static func resolvedDirectory(_ url: URL) throws -> URL {
        try url.withUnsafeFileSystemRepresentation { path in
            guard let path else { throw POSIXError(.EINVAL) }
            guard let resolved = realpath(path, nil) else { throw posixError(errno) }
            defer { free(resolved) }
            return URL(fileURLWithFileSystemRepresentation: resolved, isDirectory: true, relativeTo: nil)
        }
    }

    private static func contains(_ directory: URL, inside source: stat) throws -> Bool {
        var ancestor = directory
        while true {
            let info = try fileInfo(at: ancestor, followingSymlinks: true)
            if sameFile(info, source) { return true }
            guard ancestor.path != "/" else { return false }
            ancestor.deleteLastPathComponent()
        }
    }

    private static func sameFile(_ left: stat, _ right: stat) -> Bool {
        left.st_dev == right.st_dev && left.st_ino == right.st_ino
    }

    private static func fileInfo(at url: URL, followingSymlinks: Bool) throws -> stat {
        try url.withUnsafeFileSystemRepresentation { path in
            guard let path else { throw POSIXError(.EINVAL) }
            var info = stat()
            let status = followingSymlinks ? stat(path, &info) : lstat(path, &info)
            guard status == 0 else { throw posixError(errno) }
            return info
        }
    }

    private static func posixError(_ code: Int32) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
}
