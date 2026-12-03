import Darwin
import Foundation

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

enum TransferOutcome: Equatable, Sendable {
    case transferred
    case failure(TransferFailure)
}

struct TransferResult: Equatable, Sendable {
    let source: URL
    let outcome: TransferOutcome
}

enum FileOperations {
    private static let queue = DispatchQueue(label: "local.fileexplorer.transfer", qos: .userInitiated)

    static func transfer(
        _ batch: TransferBatch,
        onSameVolume: @escaping @Sendable (dev_t, dev_t) -> Bool = { $0 == $1 }
    ) -> AsyncStream<TransferResult> {
        AsyncStream { continuation in
            queue.async {
                let inputs = batch.sources.map { source in
                    (source, Result { try fileInfo(at: source, followingSymlinks: false) })
                }
                for (source, input) in inputs {
                    let outcome: TransferOutcome
                    switch input {
                    case let .success(info): outcome = transfer(source, info: info, in: batch, onSameVolume: onSameVolume)
                    case let .failure(error): outcome = .failure(.filesystem(error.localizedDescription))
                    }
                    continuation.yield(TransferResult(source: source, outcome: outcome))
                }
                continuation.finish()
            }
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

    private static func transfer(
        _ source: URL,
        info sourceInfo: stat,
        in batch: TransferBatch,
        onSameVolume: (dev_t, dev_t) -> Bool
    ) -> TransferOutcome {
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
                return try copy(source, into: directory, published: published, sameFolder: sameFolder, directoryHint: directoryHint)
            case .move:
                if sameFolder { return .failure(.nameCollision) }
                return try renameExclusively(source, to: published) ? .transferred : .failure(.nameCollision)
            }
        } catch let error as POSIXError where batch.operation == .move && error.code == .EXDEV {
            return .failure(.crossVolume)
        } catch {
            return .failure(.filesystem(error.localizedDescription))
        }
    }

    private static func copy(
        _ source: URL,
        into directory: URL,
        published: URL,
        sameFolder: Bool,
        directoryHint: URL.DirectoryHint
    ) throws -> TransferOutcome {
        let staging = directory.appending(path: ".file-explorer-copy-\(UUID())", directoryHint: .isDirectory)
        try staging.withUnsafeFileSystemRepresentation { path in
            guard let path else { throw POSIXError(.EINVAL) }
            guard mkdir(path, 0o700) == 0 else { throw posixError(errno) }
        }
        defer { try? FileManager.default.removeItem(at: staging) }

        let staged = staging.appending(path: "item")
        try FileManager.default.copyItem(at: source, to: staged)
        if !sameFolder {
            return try renameExclusively(staged, to: published) ? .transferred : .failure(.nameCollision)
        }

        let isDirectory = directoryHint == .isDirectory
        let isPackage = isDirectory && (try? source.resourceValues(forKeys: [.isPackageKey]).isPackage) == true
        let pathExtension = isDirectory && !isPackage ? "" : source.pathExtension
        let name = pathExtension.isEmpty ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
        let nameExtension = pathExtension.isEmpty ? "" : ".\(pathExtension)"
        var number = 1
        while true {
            let suffix = number == 1 ? " - copy" : " - copy \(number)"
            let duplicate = directory.appending(path: name + suffix + nameExtension, directoryHint: directoryHint)
            if try renameExclusively(staged, to: duplicate) { return .transferred }
            number += 1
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
