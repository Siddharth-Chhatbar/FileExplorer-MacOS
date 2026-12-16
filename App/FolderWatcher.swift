import CoreServices
import Foundation
import os

final class FolderWatcher: Sendable {
    private final class Handler: @unchecked Sendable {
        private struct State {
            var isCancelled = false
            var onChange: (@MainActor @Sendable () -> Void)?
        }

        private let watchedPath: String
        private let watchedPrefix: String
        private let state: OSAllocatedUnfairLock<State>

        init(watchedPath: String, onChange: @escaping @MainActor @Sendable () -> Void) {
            self.watchedPath = watchedPath
            watchedPrefix = watchedPath == "/" ? "/" : watchedPath + "/"
            state = OSAllocatedUnfairLock(initialState: State(onChange: onChange))
        }

        var isCancelled: Bool {
            state.withLock(\.isCancelled)
        }

        func cancel() {
            state.withLock {
                $0.isCancelled = true
                $0.onChange = nil
            }
        }

        func handle(eventPaths: [String], eventFlags: UnsafePointer<FSEventStreamEventFlags>, count: Int) {
            guard hasRelevantEvent(paths: eventPaths, flags: eventFlags, count: count) else { return }
            guard let onChange = state.withLock({ $0.isCancelled ? nil : $0.onChange }) else { return }
            Task { @MainActor [weak self] in
                guard let self, !self.isCancelled else { return }
                onChange()
            }
        }

        private func hasRelevantEvent(
            paths: [String],
            flags: UnsafePointer<FSEventStreamEventFlags>,
            count: Int
        ) -> Bool {
            let ignored = FSEventStreamEventFlags(
                kFSEventStreamEventFlagHistoryDone | kFSEventStreamEventFlagEventIdsWrapped
            )
            let rescan = FSEventStreamEventFlags(
                kFSEventStreamEventFlagMustScanSubDirs
                    | kFSEventStreamEventFlagUserDropped
                    | kFSEventStreamEventFlagKernelDropped
                    | kFSEventStreamEventFlagRootChanged
                    | kFSEventStreamEventFlagMount
                    | kFSEventStreamEventFlagUnmount
            )
            for index in 0..<count {
                let flag = flags[index]
                if flag != 0, (flag & ~ignored) == 0 { continue }
                if (flag & rescan) != 0 { return true }
                if isWatchedOrDirectChild(paths[index]) { return true }
            }
            return false
        }

        private func isWatchedOrDirectChild(_ rawPath: String) -> Bool {
            let path = Self.normalizePath(rawPath)
            if path == watchedPath { return true }
            guard path.hasPrefix(watchedPrefix) else { return false }
            let child = path.dropFirst(watchedPrefix.count)
            return !child.isEmpty && !child.contains("/")
        }

        static func canonicalPath(for directory: URL) -> String {
            let raw = directory.standardizedFileURL.path
            if let resolved = realpath(raw, nil) {
                defer { free(resolved) }
                return normalizePath(String(cString: resolved))
            }
            return normalizePath(directory.resolvingSymlinksInPath().standardizedFileURL.path)
        }

        static func normalizePath(_ path: String) -> String {
            guard path.count > 1, path.hasSuffix("/") else { return path }
            var trimmed = path[...]
            while trimmed.count > 1, trimmed.last == "/" {
                trimmed = trimmed.dropLast()
            }
            return String(trimmed)
        }
    }

    private struct StreamState: @unchecked Sendable {
        var stream: FSEventStreamRef?
    }

    private static let queue = DispatchQueue(label: "local.fileexplorer.folder-watcher", qos: .utility)

    private let handler: Handler
    private let streamState: OSAllocatedUnfairLock<StreamState>

    init(directory: URL, latency: CFTimeInterval = 0.1, onChange: @escaping @MainActor @Sendable () -> Void) {
        let resolvedPath = Handler.canonicalPath(for: directory)
        let handler = Handler(watchedPath: resolvedPath, onChange: onChange)
        self.handler = handler

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(handler).toOpaque(),
            retain: { info in
                info.map { UnsafeRawPointer(Unmanaged<Handler>.fromOpaque($0).retain().toOpaque()) }
            },
            release: { info in
                if let info { Unmanaged<Handler>.fromOpaque(info).release() }
            },
            copyDescription: nil
        )

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagWatchRoot
        )

        let callback: FSEventStreamCallback = { _, info, numEvents, eventPaths, eventFlags, _ in
            guard let info else { return }
            let handler = Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue()
            guard let paths = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue() as? [String] else {
                return
            }
            handler.handle(eventPaths: paths, eventFlags: eventFlags, count: min(numEvents, paths.count))
        }

        let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [resolvedPath] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            flags
        )

        if let created {
            FSEventStreamSetDispatchQueue(created, Self.queue)
            if FSEventStreamStart(created) {
                streamState = OSAllocatedUnfairLock(initialState: StreamState(stream: created))
            } else {
                FSEventStreamInvalidate(created)
                FSEventStreamRelease(created)
                streamState = OSAllocatedUnfairLock(initialState: StreamState(stream: nil))
            }
        } else {
            streamState = OSAllocatedUnfairLock(initialState: StreamState(stream: nil))
        }
    }

    func cancel() {
        handler.cancel()
        let taken = streamState.withLock { state -> StreamState in
            defer { state.stream = nil }
            return state
        }
        guard let stream = taken.stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    deinit {
        cancel()
    }
}
