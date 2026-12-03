import Darwin
import Foundation

struct CopyBatch: Sendable {
    let sources: [URL]
    let destination: URL
}

enum CopyFailure: Equatable, Sendable {
    case nameCollision
    case destinationInsideSource
    case filesystem(String)
}

enum CopyOutcome: Equatable, Sendable {
    case copied
    case failure(CopyFailure)
}

struct CopyResult: Equatable, Sendable {
    let source: URL
    let outcome: CopyOutcome
}

enum FileOperations {
    private static let queue = DispatchQueue(label: "local.fileexplorer.copy", qos: .userInitiated)

    static func copy(_ batch: CopyBatch) -> AsyncStream<CopyResult> {
        AsyncStream { continuation in
            queue.async {
                let inputs = batch.sources.map { source in
                    (source, Result { try fileInfo(at: source, followingSymlinks: false) })
                }
                for (source, input) in inputs {
                    let outcome: CopyOutcome
                    switch input {
                    case let .success(info): outcome = copy(source, info: info, into: batch.destination)
                    case let .failure(error): outcome = .failure(.filesystem(error.localizedDescription))
                    }
                    continuation.yield(CopyResult(source: source, outcome: outcome))
                }
                continuation.finish()
            }
        }
    }

    private static func copy(_ source: URL, info sourceInfo: stat, into destination: URL) -> CopyOutcome {
        do {
            let directory = try resolvedDirectory(destination)
            let isDirectory = sourceInfo.st_mode & S_IFMT == S_IFDIR
            if isDirectory, try contains(directory, inside: sourceInfo) {
                return .failure(.destinationInsideSource)
            }

            let parent = try fileInfo(at: source.deletingLastPathComponent(), followingSymlinks: true)
            let destinationInfo = try fileInfo(at: directory, followingSymlinks: true)
            let sameFolder = sameFile(parent, destinationInfo)
            let directoryHint: URL.DirectoryHint = isDirectory ? .isDirectory : .notDirectory
            let published = directory.appending(path: source.lastPathComponent, directoryHint: directoryHint)
            if !sameFolder {
                do {
                    _ = try fileInfo(at: published, followingSymlinks: false)
                    return .failure(.nameCollision)
                } catch let error as POSIXError where error.code == .ENOENT {}
            }

            let staging = directory.appending(path: ".file-explorer-copy-\(UUID())", directoryHint: .isDirectory)
            try staging.withUnsafeFileSystemRepresentation { path in
                guard let path else { throw POSIXError(.EINVAL) }
                guard mkdir(path, 0o700) == 0 else { throw posixError(errno) }
            }
            defer { try? FileManager.default.removeItem(at: staging) }

            let staged = staging.appending(path: "item")
            try FileManager.default.copyItem(at: source, to: staged)
            if !sameFolder {
                return try publish(staged, at: published) ? .copied : .failure(.nameCollision)
            }

            let isPackage = isDirectory && (try? source.resourceValues(forKeys: [.isPackageKey]).isPackage) == true
            let pathExtension = isDirectory && !isPackage ? "" : source.pathExtension
            let name = pathExtension.isEmpty ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
            let nameExtension = pathExtension.isEmpty ? "" : ".\(pathExtension)"
            var number = 1
            while true {
                let suffix = number == 1 ? " - copy" : " - copy \(number)"
                let duplicate = directory.appending(path: name + suffix + nameExtension, directoryHint: directoryHint)
                if try publish(staged, at: duplicate) { return .copied }
                number += 1
            }
        } catch {
            return .failure(.filesystem(error.localizedDescription))
        }
    }

    private static func publish(_ staged: URL, at published: URL) throws -> Bool {
        try staged.withUnsafeFileSystemRepresentation { stagedPath in
            try published.withUnsafeFileSystemRepresentation { publishedPath in
                guard let stagedPath, let publishedPath else { throw POSIXError(.EINVAL) }
                if renameatx_np(AT_FDCWD, stagedPath, AT_FDCWD, publishedPath, UInt32(RENAME_EXCL)) == 0 {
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
