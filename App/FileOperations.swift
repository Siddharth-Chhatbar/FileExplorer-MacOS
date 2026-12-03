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
    case filesystem(String)
}

enum RenameFailure: Error, Equatable, Sendable {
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

enum TransferOutcome: Equatable, Sendable {
    case transferred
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
    private let state = OSAllocatedUnfairLock(initialState: State.queued)

    init(_ batch: TransferBatch) {
        self.batch = batch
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

    static func rename(_ source: URL, to name: String) async -> Result<URL, RenameFailure> {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: renameItem(source, to: name))
            }
        }
    }

    static func invalidRenameName(_ name: String) -> RenameFailure? {
        guard !name.isEmpty else { return .emptyName }
        guard !name.utf8.contains(0), !name.utf8.contains(47) else { return .invalidCharacter }
        guard name != ".", name != ".." else { return .reservedName }
        return nil
    }

    private static func renameItem(_ source: URL, to name: String) -> Result<URL, RenameFailure> {
        if let failure = invalidRenameName(name) { return .failure(failure) }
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
        observe: (@Sendable (TransferEvent) -> Void)? = nil
    ) -> AsyncStream<TransferEvent> {
        AsyncStream { continuation in
            queue.async {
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
                        switch input {
                        case let .success(info):
                            outcome = try transfer(source, info: info, job: job, onSameVolume: onSameVolume, reportBytes: progress.addBytes)
                        case let .failure(error):
                            outcome = .failure(.filesystem(error.localizedDescription))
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

        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        var complete = true
        guard let contents = FileManager.default.enumerator(at: source, includingPropertiesForKeys: Array(keys), errorHandler: { _, _ in
            complete = false
            return false
        }) else { return nil }

        var total: Int64 = 0
        for case let item as URL in contents {
            guard !job.isCanceling, let values = try? item.resourceValues(forKeys: keys) else { return nil }
            if values.isSymbolicLink == true || values.isDirectory == true { continue }
            guard values.isRegularFile == true, let size = values.fileSize else { return nil }
            let (sum, overflow) = total.addingReportingOverflow(Int64(size))
            if overflow { return nil }
            total = sum
        }
        return complete ? total : nil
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
                    _ = try fileInfo(at: published, followingSymlinks: false)
                    return .failure(.nameCollision)
                } catch let error as POSIXError where error.code == .ENOENT {}
            }

            switch batch.operation {
            case .copy:
                return try copy(source, into: directory, published: published, sameFolder: sameFolder, directoryHint: directoryHint, job: job, reportBytes: reportBytes)
            case .move:
                if sameFolder { return .failure(.nameCollision) }
                try job.checkCancellation()
                return try renameExclusively(source, to: published) ? .transferred : .failure(.nameCollision)
            }
        } catch let error as POSIXError where batch.operation == .move && error.code == .EXDEV {
            return .failure(.crossVolume)
        }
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

            var flags = COPYFILE_ALL | COPYFILE_EXCL | COPYFILE_NOFOLLOW | COPYFILE_DATA_SPARSE
            if recursive { flags |= COPYFILE_RECURSIVE }
            try source.withUnsafeFileSystemRepresentation { sourcePath in
                try destination.withUnsafeFileSystemRepresentation { destinationPath in
                    guard let sourcePath, let destinationPath else { throw POSIXError(.EINVAL) }
                    let status = copyfile(sourcePath, destinationPath, state, UInt32(flags))
                    let code = errno
                    try job.checkCancellation()
                    if let callbackError { throw posixError(callbackError) }
                    guard status == 0 else { throw posixError(code) }
                }
            }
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
