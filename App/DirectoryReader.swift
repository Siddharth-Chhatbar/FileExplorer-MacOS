import Foundation
import UniformTypeIdentifiers

struct FileEntry: Identifiable, Sendable {
    let url: URL
    let name: String
    let isFolder: Bool
    let isRegularFile: Bool
    let kind: String
    let size: Int?
    let modified: Date?

    var id: URL { url }
}

enum DirectoryReader {
    static func read(_ directory: URL) async throws -> [FileEntry] {
        let worker = Task.detached(priority: .userInitiated) {
            try entries(in: directory)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private static func entries(in directory: URL) throws -> [FileEntry] {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
            .contentModificationDateKey
        ]
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: Array(keys),
            options: .skipsHiddenFiles
        )

        var kindsByExtension: [String: String] = [:]
        return try urls.map { url in
            try Task.checkCancellation()
            let metadata = try? url.resourceValues(forKeys: keys)
            let isFolder = metadata?.isDirectory == true
                && metadata?.isSymbolicLink != true
                && (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) != true
            let kind: String
            if isFolder {
                kind = "Folder"
            } else if metadata?.isSymbolicLink == true {
                kind = "Symbolic Link"
            } else {
                let fileExtension = url.pathExtension.lowercased()
                if fileExtension.isEmpty {
                    kind = "File"
                } else if let cached = kindsByExtension[fileExtension] {
                    kind = cached
                } else {
                    kind = UTType(filenameExtension: fileExtension)?.localizedDescription ?? "File"
                    kindsByExtension[fileExtension] = kind
                }
            }
            return FileEntry(
                url: url,
                name: url.lastPathComponent,
                isFolder: isFolder,
                isRegularFile: metadata?.isRegularFile == true && metadata?.isSymbolicLink != true,
                kind: kind,
                size: isFolder ? nil : metadata?.fileSize,
                modified: metadata?.contentModificationDate
            )
        }
    }
}
