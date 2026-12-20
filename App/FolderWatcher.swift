import CoreServices
import Foundation
import os

final class FolderWatcher: Sendable {
    typealias EventID = FSEventStreamEventId
    typealias ResolvePath = @Sendable (URL) -> String

    private struct StreamRef: @unchecked Sendable {
        let value: FSEventStreamRef
    }

    private final class Handler: @unchecked Sendable {
        private struct State {
            var isCancelled = false
            var watchedPath = ""
            var watchedPrefix = ""
            var onChange: (@MainActor @Sendable () -> Void)?
        }

        private let state: OSAllocatedUnfairLock<State>

        init(onChange: @escaping @MainActor @Sendable () -> Void) {
            state = OSAllocatedUnfairLock(initialState: State(onChange: onChange))
        }

        var isCancelled: Bool {
            state.withLock(\.isCancelled)
        }

        func configure(watchedPath: String) -> Bool {
            state.withLock { state in
                guard !state.isCancelled else { return false }
                state.watchedPath = watchedPath
                state.watchedPrefix = watchedPath == "/" ? "/" : watchedPath + "/"
                return true
            }
        }

        func cancel() {
            state.withLock {
                $0.isCancelled = true
                $0.onChange = nil
            }
        }

        func handle(eventPaths: [String], eventFlags: UnsafePointer<FSEventStreamEventFlags>, count: Int) {
            let snapshot = state.withLock { state -> (String, String, (@MainActor @Sendable () -> Void))? in
                guard !state.isCancelled, let onChange = state.onChange else { return nil }
                return (state.watchedPath, state.watchedPrefix, onChange)
            }
            guard let (watchedPath, watchedPrefix, onChange) = snapshot else { return }
            guard hasRelevantEvent(
                paths: eventPaths,
                flags: eventFlags,
                count: count,
                watchedPath: watchedPath,
                watchedPrefix: watchedPrefix
            ) else { return }
            Task { @MainActor [weak self] in
                guard let self, !self.isCancelled else { return }
                onChange()
            }
        }

        private func hasRelevantEvent(
            paths: [String],
            flags: UnsafePointer<FSEventStreamEventFlags>,
            count: Int,
            watchedPath: String,
            watchedPrefix: String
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
                if isWatchedOrDirectChild(paths[index], watchedPath: watchedPath, watchedPrefix: watchedPrefix) {
                    return true
                }
            }
            return false
        }

        private func isWatchedOrDirectChild(
            _ rawPath: String,
            watchedPath: String,
            watchedPrefix: String
        ) -> Bool {
            let path = FolderWatcher.normalizePath(rawPath)
            if path == watchedPath { return true }
            guard path.hasPrefix(watchedPrefix) else { return false }
            let child = path.dropFirst(watchedPrefix.count)
            return !child.isEmpty && !child.contains("/")
        }
    }

    private struct StreamState: @unchecked Sendable {
        var isCancelled = false
        var isStarted = false
        var stream: StreamRef?
        var readyContinuations: [CheckedContinuation<Void, Never>] = []
    }

    private static let setupQueue = DispatchQueue(
        label: "local.fileexplorer.folder-watcher-setup",
        qos: .utility,
        attributes: .concurrent
    )
    private static let queue = DispatchQueue(label: "local.fileexplorer.folder-watcher", qos: .utility)

    private let handler: Handler
    private let streamState = OSAllocatedUnfairLock(initialState: StreamState())

    static func currentEventID() -> EventID {
        let id = FSEventsGetCurrentEventId()
        return id == 0 ? EventID(kFSEventStreamEventIdSinceNow) : id
    }

    static func start(
        directory: URL,
        latency: CFTimeInterval = 0.1,
        resolvePath: @escaping ResolvePath = FolderWatcher.canonicalPath(for:),
        onChange: @escaping @MainActor @Sendable () -> Void
    ) async -> FolderWatcher {
        let watcher = FolderWatcher(
            directory: directory,
            since: EventID(kFSEventStreamEventIdSinceNow),
            latency: latency,
            resolvePath: resolvePath,
            onChange: onChange
        )
        await watcher.waitUntilReady()
        return watcher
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

    init(
        directory: URL,
        since eventID: EventID? = nil,
        latency: CFTimeInterval = 0.1,
        resolvePath: @escaping ResolvePath = FolderWatcher.canonicalPath(for:),
        onChange: @escaping @MainActor @Sendable () -> Void
    ) {
        let handler = Handler(onChange: onChange)
        let streamState = self.streamState
        let sinceWhen = eventID ?? Self.currentEventID()
        self.handler = handler

        Self.setupQueue.async {
            guard !handler.isCancelled else {
                Self.finishSetup(streamState: streamState)
                return
            }
            let resolvedPath = resolvePath(directory)
            guard !handler.isCancelled else {
                Self.finishSetup(streamState: streamState)
                return
            }
            Self.queue.async {
                Self.startStream(
                    resolvedPath: resolvedPath,
                    sinceWhen: sinceWhen,
                    latency: latency,
                    handler: handler,
                    streamState: streamState
                )
            }
        }
    }

    private static func startStream(
        resolvedPath: String,
        sinceWhen: EventID,
        latency: CFTimeInterval,
        handler: Handler,
        streamState: OSAllocatedUnfairLock<StreamState>
    ) {
        defer { finishSetup(streamState: streamState) }
        guard handler.configure(watchedPath: resolvedPath) else { return }
        guard !streamState.withLock(\.isCancelled) else { return }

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

        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [resolvedPath] as CFArray,
            sinceWhen,
            latency,
            flags
        ) else { return }

        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return
        }

        let streamRef = StreamRef(value: created)
        let cancelled = streamState.withLock { state -> Bool in
            if state.isCancelled { return true }
            state.stream = streamRef
            return false
        }
        if cancelled {
            teardown(streamRef.value)
        }
    }

    private static func finishSetup(streamState: OSAllocatedUnfairLock<StreamState>) {
        let continuations = streamState.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.isStarted = true
            let pending = state.readyContinuations
            state.readyContinuations.removeAll()
            return pending
        }
        for continuation in continuations {
            continuation.resume()
        }
    }

    private static func teardown(_ stream: FSEventStreamRef) {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    func waitUntilReady() async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let shouldResume = streamState.withLock { state -> Bool in
                    if state.isStarted || state.isCancelled { return true }
                    state.readyContinuations.append(continuation)
                    return false
                }
                if shouldResume {
                    continuation.resume()
                }
            }
        } onCancel: {
            cancel()
        }
    }

    func cancel() {
        handler.cancel()
        let (taken, continuations) = streamState.withLock { state -> (StreamRef?, [CheckedContinuation<Void, Never>]) in
            state.isCancelled = true
            let stream = state.stream
            state.stream = nil
            let pending = state.readyContinuations
            state.readyContinuations.removeAll()
            return (stream, pending)
        }
        for continuation in continuations {
            continuation.resume()
        }
        guard let taken else { return }
        Self.queue.async {
            Self.teardown(taken.value)
        }
    }

    deinit {
        cancel()
    }
}
