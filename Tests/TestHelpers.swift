import Foundation
import Testing

@MainActor
func waitUntil(
    timeout: Duration = .seconds(5),
    condition: @MainActor () -> Bool
) async throws {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        if ContinuousClock.now >= deadline {
            Issue.record("Timed out waiting for condition")
            return
        }
        try await Task.sleep(for: .milliseconds(20))
    }
}

func withTemporaryDirectory(
    isolation: isolated (any Actor)? = #isolation,
    subdirectories: [String] = [],
    resolvingSymlinks: Bool = false,
    canonicalize: Bool = false,
    _ body: (URL) async throws -> Void
) async throws {
    let manager = FileManager.default
    let base = resolvingSymlinks ? manager.temporaryDirectory.resolvingSymlinksInPath() : manager.temporaryDirectory
    let root = base.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? manager.removeItem(at: root) }
    if subdirectories.isEmpty {
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
    } else {
        for directory in subdirectories {
            try manager.createDirectory(at: root.appending(path: directory), withIntermediateDirectories: true)
        }
    }
    let directory: URL
    if canonicalize {
        let path = try #require(root.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)
        directory = URL(fileURLWithPath: path, isDirectory: true)
    } else {
        directory = root
    }
    try await body(directory)
}

actor AsyncValueGate<Value: Sendable> {
    private var pending: CheckedContinuation<Value, Never>?
    private var started: CheckedContinuation<Void, Never>?
    private var value: Value?

    func hold(_ value: Value) async -> Value {
        await withCheckedContinuation { continuation in
            self.value = value
            pending = continuation
            started?.resume()
            started = nil
        }
    }

    func waitUntilHeld() async {
        if pending != nil { return }
        await withCheckedContinuation { started = $0 }
    }

    func release() {
        guard let value else { return }
        pending?.resume(returning: value)
        pending = nil
        self.value = nil
    }
}
