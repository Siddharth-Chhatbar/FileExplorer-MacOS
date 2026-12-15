import Foundation
import Observation

enum EntryColumn: Sendable {
    case name, modified, kind, size
}

enum BrowseLayout: Hashable, RawRepresentable {
    enum IconSize: String, CaseIterable {
        case small, medium, large
    }

    case details
    case icons(IconSize)

    init?(rawValue: String) {
        if rawValue == "details" {
            self = .details
        } else if let size = IconSize(rawValue: rawValue) {
            self = .icons(size)
        } else {
            return nil
        }
    }

    var rawValue: String {
        switch self {
        case .details: "details"
        case .icons(let size): size.rawValue
        }
    }
}

struct EntrySort: SortComparator, Sendable {
    var column: EntryColumn = .name
    var order: SortOrder = .forward

    func compare(_ left: FileEntry, _ right: FileEntry) -> ComparisonResult {
        if left.isFolder != right.isFolder {
            return left.isFolder ? .orderedAscending : .orderedDescending
        }
        let primary: ComparisonResult
        switch column {
        case .name: primary = left.name.localizedStandardCompare(right.name)
        case .modified: primary = compare(left.modified, right.modified)
        case .kind: primary = left.kind.localizedStandardCompare(right.kind)
        case .size: primary = compare(left.size, right.size)
        }
        if primary != .orderedSame {
            if order == .forward { return primary }
            return primary == .orderedAscending ? .orderedDescending : .orderedAscending
        }
        if column != .name {
            let name = left.name.localizedStandardCompare(right.name)
            if name != .orderedSame { return name }
        }
        return compare(left.url.absoluteString, right.url.absoluteString)
    }

    private func compare<Value: Comparable>(_ left: Value?, _ right: Value?) -> ComparisonResult {
        switch (left, right) {
        case let (left?, right?):
            if left < right { return .orderedAscending }
            if right < left { return .orderedDescending }
            return .orderedSame
        case (nil, _?): return .orderedAscending
        case (_?, nil): return .orderedDescending
        case (nil, nil): return .orderedSame
        }
    }

    func merging(_ incoming: [FileEntry], into sorted: [FileEntry]) -> [FileEntry] {
        let incoming = incoming.sorted(using: self)
        var merged: [FileEntry] = []
        merged.reserveCapacity(sorted.count + incoming.count)
        var index = sorted.startIndex
        for entry in incoming {
            while index < sorted.endIndex, compare(sorted[index], entry) == .orderedAscending {
                merged.append(sorted[index])
                index += 1
            }
            merged.append(entry)
        }
        merged.append(contentsOf: sorted[index...])
        return merged
    }
}

@MainActor
@Observable
final class BrowserSession: Identifiable {
    typealias ReadDirectory = @Sendable (URL) async throws -> [FileEntry]
    typealias SortRows = @Sendable ([FileEntry], EntrySort) async -> [FileEntry]
    typealias ScanSearch = @Sendable (URL, String, @escaping @Sendable (SearchReader.Batch) async -> Void) async -> Void
    typealias RunTransfer = @Sendable (TransferJob) -> AsyncStream<TransferEvent>
    typealias RunTrash = @Sendable ([URL]) async -> [TrashResult]

    struct Snapshot {
        let directory: URL
        var listing: FileListing
    }

    struct Search {
        var query = ""
        var listing = FileListing()
        var skippedFolders: [SearchReader.SkippedFolder] = []
        var isSearching = false
    }

    struct OperationFailure: Identifiable {
        enum Kind: Equatable {
            case application(FileApplicationAction, reason: String)
            case clipboard(operation: TransferOperation)
            case createFolder(name: String, reason: FileNameFailure)
            case paste(operation: TransferOperation, destination: URL, reason: TransferFailure)
            case renameRefresh(destination: URL, reason: String)
            case refresh(reason: String)
            case trash(reason: String)
        }

        let id = UUID()
        let source: URL
        let kind: Kind
    }

    @Observable
    final class RenameDraft {
        struct ExtensionChange: Equatable {
            let id = UUID()
            let name: String
        }

        enum State {
            case editing(FileNameFailure?)
            case awaitingConfirmation(ExtensionChange)
            case submitting
            case renamed(URL)
        }

        let source: URL
        let initialSelection: NSRange
        fileprivate let initialExtension: String?
        private(set) var text: String
        private(set) var failureID = UUID()
        fileprivate var state: State = .editing(nil)

        var failure: FileNameFailure? {
            guard case let .editing(failure) = state else { return nil }
            return failure
        }

        var extensionChange: ExtensionChange? {
            guard case let .awaitingConfirmation(change) = state else { return nil }
            return change
        }

        var isEditing: Bool {
            if case .editing = state { return true }
            return false
        }

        var isSubmitting: Bool {
            switch state {
            case .submitting, .renamed: true
            case .editing, .awaitingConfirmation: false
            }
        }

        init(entry: FileEntry) {
            source = entry.url
            text = entry.name
            let name = entry.name as NSString
            let fileExtension = name.pathExtension
            initialExtension = entry.isRegularFile ? fileExtension : nil
            let selection = entry.isRegularFile && !fileExtension.isEmpty ? name.deletingPathExtension : entry.name
            initialSelection = NSRange(location: 0, length: selection.utf16.count)
        }

        func edit(_ text: String) {
            guard isEditing else { return }
            self.text = text
            if failure != nil { state = .editing(nil) }
        }

        fileprivate func reportFailure(_ failure: FileNameFailure) {
            failureID = UUID()
            state = .editing(failure)
        }
    }

    struct TransferPresentation {
        let jobID: UUID
        let operation: TransferOperation
        var progress: TransferProgress
        var isCanceling = false

        static func visibilityDelay(totalBytes: Int64?) -> Duration {
            if let totalBytes, totalBytes > 500_000_000 { return .milliseconds(500) }
            return .seconds(2)
        }
    }

    enum NavigationError: Equatable {
        case accessDenied(URL)
        case message(String)

        init(readError: any Error, directory: URL) {
            let error = readError as NSError
            switch (error.domain, error.code) {
            case (NSCocoaErrorDomain, CocoaError.fileReadNoPermission.rawValue),
                 (NSPOSIXErrorDomain, Int(POSIXErrorCode.EACCES.rawValue)),
                 (NSPOSIXErrorDomain, Int(POSIXErrorCode.EPERM.rawValue)):
                self = .accessDenied(directory)
            default:
                self = .message(error.localizedDescription)
            }
        }

        var description: String {
            switch self {
            case let .accessDenied(directory):
                "Access to “\(directory.lastPathComponent)” was denied. Check folder permissions or review Full Disk Access."
            case let .message(message):
                message
            }
        }
    }

    private struct ActiveTransfer {
        let job: TransferJob
        let startedAt: ContinuousClock.Instant
        var progress: TransferProgress = .indeterminate
    }

    private struct PendingCopyReplacement {
        let request: CopyReplacement
        let runTransfer: RunTransfer
    }

    private enum Destination {
        case visit(URL)
        case history(Int)
    }

    private struct NavigationLoad {
        let directory: URL
        let task: Task<Void, Never>
        var needsReload = false
    }

    private struct SearchRequest {
        let id: UUID
        let task: Task<Void, Never>
        var selectionToRestore: Set<URL>
    }

    private static let openSessions = NSHashTable<BrowserSession>.weakObjects()

    private enum ListingTarget { case folder, search }

    @ObservationIgnored private var sorts: [ListingTarget: Task<Void, Never>] = [:]
    private let sortRows: SortRows
    private let readDirectory: ReadDirectory
    private let scanSearch: ScanSearch
    private let recentHistory: RecentHistory?
    private var history: [URL] = []
    private var cursor = 0
    @ObservationIgnored private var load: NavigationLoad?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var searchRequest: SearchRequest?
    @ObservationIgnored private var activeTransfer: ActiveTransfer?
    @ObservationIgnored private var revealTransfer: Task<Void, Never>?
    @ObservationIgnored private var revealTrash: Task<Void, Never>?
    private(set) var snapshot: Snapshot?
    private(set) var search: Search?
    private(set) var error: NavigationError?
    private(set) var sort = EntrySort()
    var browseLayout: BrowseLayout = .details
    private(set) var operationFailures: [OperationFailure] = []
    private(set) var transferPresentation: TransferPresentation?
    private(set) var renameDraft: RenameDraft?
    private(set) var isTrashing = false
    private(set) var showsTrashProgress = false
    private(set) var itemScope = UUID()
    private var runningTransfers = 0
    private var pendingCopyReplacements: [PendingCopyReplacement] = []

    var listing: FileListing { search?.listing ?? snapshot?.listing ?? FileListing() }

    var selection: Set<URL> {
        get { listing.selection }
        set {
            guard newValue != selection else { return }
            if search == nil {
                snapshot?.listing.select(newValue)
            } else {
                search?.listing.select(newValue)
                searchRequest?.selectionToRestore.removeAll()
            }
        }
    }

    var copyReplacement: CopyReplacement? {
        runningTransfers == 0 ? pendingCopyReplacements.first?.request : nil
    }
    var directory: URL? { snapshot?.directory }
    var rows: [FileEntry] { listing.rows }
    var visibleLayout: BrowseLayout { search == nil ? browseLayout : .details }
    var canGoBack: Bool { cursor > 0 }
    var canGoForward: Bool { cursor + 1 < history.count }
    var parent: URL? {
        guard let directory, directory.path != "/" else { return nil }
        return directory.deletingLastPathComponent()
    }

    var selectedEntry: FileEntry? { listing.selectedEntry }
    var commandTargets: CommandTargets { CommandTargets(listing: listing) }

    func canPerform(_ action: ExplorerAction, on targets: CommandTargets) -> Bool {
        switch action {
        case .back: canGoBack
        case .forward: canGoForward
        case .parent: parent != nil
        case .editPath, .newTab, .closeTab, .toggleSidebar: true
        case .find, .pasteFiles, .copyCurrentFolderPath, .refresh: directory != nil
        case .clearSearch: search != nil
        case .open, .rename: renameDraft == nil && targets.single != nil
        case .quickLook: renameDraft == nil && targets.single?.isFolder == false
        case .trash: canMoveToTrash && targets.count > 0
        case .copyFiles, .cutFiles: targets.count > 0
        case .copyPath: targets.count > 0 || directory != nil
        case .newFolder: directory != nil && renameDraft == nil
        case .openInTerminal, .openInCodeEditor: directory != nil && targets.count <= 1
        case .addToFavorites: targets.single?.isFolder == true
        case .increaseDetailsSize, .decreaseDetailsSize: visibleLayout == .details && renameDraft == nil
        }
    }

    var selectedURLs: [URL] { commandTargets.urls }

    var canMoveToTrash: Bool { !isTrashing && renameDraft == nil }

    var canMoveSelectionToTrash: Bool {
        canMoveToTrash && !selection.isEmpty
    }

    init(
        readDirectory: @escaping ReadDirectory = DirectoryReader.read,
        scanSearch: @escaping ScanSearch = SearchReader.scan,
        sortRows: @escaping SortRows = { rows, sort in
            await Task.detached(priority: Task.currentPriority) {
                rows.sorted(using: sort)
            }.value
        },
        recentHistory: RecentHistory? = nil
    ) {
        self.sortRows = sortRows
        self.scanSearch = scanSearch
        self.readDirectory = readDirectory
        self.recentHistory = recentHistory
    }

    func beginSearch() {
        guard directory != nil, search == nil else { return }
        cancelRename()
        itemScope = UUID()
        search = Search()
    }

    @discardableResult
    func updateSearch(_ query: String) -> Task<Void, Never>? {
        guard let search, search.query != query else { return nil }
        cancelRename()
        return startSearch(query, restoring: [])
    }

    func submitSearch(repeating query: String? = nil) {
        if let query, search != nil {
            cancelRename()
            _ = startSearch(query, restoring: [])
        }
        guard let search else { return }
        recentHistory?.recordSearch(search.query)
        if search.listing.selection.isEmpty, let first = search.listing.rows.first {
            selection = [first.url]
        }
    }

    @discardableResult
    func endSearch(promoteFolderSort: Bool = true) -> Task<Void, Never>? {
        guard search != nil else { return nil }
        cancelRename()
        itemScope = UUID()
        searchRequest?.task.cancel()
        searchRequest = nil
        sorts.removeValue(forKey: .search)?.cancel()
        search = nil
        if promoteFolderSort, let folderSort = sorts[.folder] {
            Task.detached(priority: .userInitiated) { await folderSort.value }
        }
        return sorts[.folder]
    }

    private func startSearch(_ query: String, restoring selectionToRestore: Set<URL>) -> Task<Void, Never>? {
        itemScope = UUID()
        searchRequest?.task.cancel()
        searchRequest = nil
        sorts.removeValue(forKey: .search)?.cancel()
        search = Search(query: query)
        guard !query.isEmpty, let directory else { return nil }
        search?.isSearching = true
        let id = UUID()
        let task = Task { [weak self, scanSearch] in
            await scanSearch(directory, query) { [weak self] batch in
                await self?.receive(batch, fromSearch: id)
            }
            guard let self, searchRequest?.id == id, !Task.isCancelled else { return }
            search?.isSearching = false
            searchRequest = nil
        }
        searchRequest = SearchRequest(id: id, task: task, selectionToRestore: selectionToRestore)
        return task
    }

    private func receive(_ batch: SearchReader.Batch, fromSearch id: UUID) async {
        while searchRequest?.id == id, !Task.isCancelled {
            if let sorting = sorts[.search] {
                await sorting.value
                continue
            }
            guard let rows = search?.listing.rows else { return }
            let requested = sort
            let merged: [FileEntry]
            if batch.rows.isEmpty {
                merged = rows
            } else if rows.isEmpty && batch.rows.count == 1 {
                merged = batch.rows
            } else {
                merged = await Task.detached(priority: .userInitiated) {
                    requested.merging(batch.rows, into: rows)
                }.value
            }
            guard var request = searchRequest, request.id == id, var search, !Task.isCancelled else { return }
            guard requested == sort, sorts[.search] == nil else { continue }
            search.listing.applyMerge(merged, incoming: batch.rows, restoring: &request.selectionToRestore)
            search.skippedFolders.append(contentsOf: batch.skippedFolders)
            searchRequest = request
            self.search = search
            return
        }
    }

    @discardableResult
    func visit(_ directory: URL) -> Task<Void, Never> {
        navigate(to: .visit(directory.standardizedFileURL))
    }

    @discardableResult
    func visit(path: String) -> Task<Void, Never>? {
        let expanded = (path as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else {
            cancelNavigation()
            error = .message("Enter an absolute path or a path starting with ~.")
            return nil
        }
        let directory = URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
        return navigate(to: .visit(directory), historyGeneration: recentHistory?.clearGeneration)
    }

    @discardableResult
    func back() -> Task<Void, Never>? {
        guard canGoBack else { return nil }
        return navigate(to: .history(cursor - 1))
    }

    @discardableResult
    func forward() -> Task<Void, Never>? {
        guard canGoForward else { return nil }
        return navigate(to: .history(cursor + 1))
    }

    func refreshCurrentFolder() {
        guard let directory else { return }
        _ = refresh(afterChanging: [directory.path], searchRoots: [directory])
    }

    @discardableResult
    func createFolder(named name: String) -> Task<Void, Never>? {
        guard let directory, Self.openSessions.contains(self) else { return nil }
        let scope = itemScope
        return Task { [weak self] in
            switch await FileOperations.createFolder(named: name, in: directory) {
            case .success:
                await Self.refreshOpenSessions(afterChanging: [directory])
            case let .failure(reason):
                guard let self, itemScope == scope, Self.openSessions.contains(self) else { return }
                operationFailures.append(OperationFailure(source: directory, kind: .createFolder(name: name, reason: reason)))
            }
        }
    }

    func cancelNavigation() {
        itemScope = UUID()
        load?.task.cancel()
        load = nil
        error = nil
    }

    func cancelReads() {
        Self.openSessions.remove(self)
        for task in sorts.values { task.cancel() }
        sorts.removeAll()
        cancelNavigation()
        endSearch(promoteFolderSort: false)
        refresh?.cancel()
        cancelRename()
        clearTransferPresentation()
        clearTrashPresentation()
        pendingCopyReplacements.removeAll()
    }

    func beginRename() {
        guard renameDraft == nil, let entry = selectedEntry else { return }
        renameDraft = RenameDraft(entry: entry)
    }

    func cancelRename() {
        renameDraft = nil
    }

    @discardableResult
    func submitRename(_ draft: RenameDraft) -> Task<Void, Never>? {
        guard renameDraft === draft, draft.isEditing else { return nil }
        let name = draft.text
        if let failure = FileOperations.invalidFileName(name) {
            draft.reportFailure(failure)
            return nil
        }
        if let initialExtension = draft.initialExtension,
           !initialExtension.utf8.elementsEqual((name as NSString).pathExtension.utf8) {
            draft.state = .awaitingConfirmation(RenameDraft.ExtensionChange(name: name))
            return nil
        }
        return performRename(draft, to: name)
    }

    func cancelExtensionChange(_ change: RenameDraft.ExtensionChange) {
        guard let draft = renameDraft, draft.extensionChange == change else { return }
        draft.state = .editing(nil)
    }

    func dismissRenameFailure(_ draft: RenameDraft, id: UUID) {
        guard renameDraft === draft, draft.failureID == id, draft.failure != nil else { return }
        draft.state = .editing(nil)
    }

    @discardableResult
    func confirmExtensionChange(_ change: RenameDraft.ExtensionChange) -> Task<Void, Never>? {
        guard let draft = renameDraft, draft.extensionChange == change else { return nil }
        return performRename(draft, to: change.name)
    }

    private func performRename(_ draft: RenameDraft, to name: String) -> Task<Void, Never>? {
        guard directory != nil else { return nil }
        draft.state = .submitting
        return Task { [weak self] in
            let result = await FileOperations.rename(draft.source, to: name)
            switch result {
            case let .failure(reason):
                if self?.renameDraft === draft { draft.reportFailure(reason) }
            case let .success(destination):
                if self?.renameDraft === draft { draft.state = .renamed(destination) }
                await Self.refreshOpenSessions(afterChanging: [draft.source.deletingLastPathComponent()])
            }
        }
    }

    func reportClipboardFailure(for sources: [URL], operation: TransferOperation) {
        operationFailures.append(contentsOf: sources.map { OperationFailure(source: $0, kind: .clipboard(operation: operation)) })
    }

    func reportApplicationFailure(_ action: FileApplicationAction, file: URL, scope: UUID, error: Error) {
        guard itemScope == scope, Self.openSessions.contains(self) else { return }
        operationFailures.append(OperationFailure(source: file, kind: .application(action, reason: error.localizedDescription)))
    }

    @discardableResult
    func moveSelectionToTrash(
        runTrash: @escaping RunTrash = { await FileOperations.trash($0) }
    ) -> Task<Void, Never>? {
        guard canMoveSelectionToTrash else { return nil }
        return moveToTrash(commandTargets.entries, runTrash: runTrash)
    }

    @discardableResult
    func moveToTrash(
        _ entries: [FileEntry],
        runTrash: @escaping RunTrash = { await FileOperations.trash($0) }
    ) -> Task<Void, Never>? {
        guard canMoveToTrash, !entries.isEmpty else { return nil }
        let sources = entries.map(\.url)
        isTrashing = true
        scheduleTrashPresentation(for: entries)
        return Task { [weak self] in
            defer { self?.isTrashing = false }
            let results = await runTrash(sources)
            self?.clearTrashPresentation()
            let affected = Set(sources.lazy.map { $0.deletingLastPathComponent() })
            await Self.refreshOpenSessions(afterChanging: affected)
            if let self, Self.openSessions.contains(self) {
                operationFailures.append(contentsOf: results.compactMap { result in
                    result.failure.map { OperationFailure(source: result.source, kind: .trash(reason: $0)) }
                })
            }
        }
    }

    private func scheduleTrashPresentation(for entries: [FileEntry]) {
        var remaining = 500_000_000
        for entry in entries where entry.isRegularFile {
            guard let size = entry.size, size > 0 else { continue }
            remaining -= min(remaining, size)
            if remaining == 0 { break }
        }
        guard remaining == 0 else { return }
        revealTrash = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(500))
            } catch { return }
            guard !Task.isCancelled, let self, isTrashing, Self.openSessions.contains(self) else { return }
            showsTrashProgress = true
        }
    }

    private func clearTrashPresentation() {
        revealTrash?.cancel()
        revealTrash = nil
        showsTrashProgress = false
    }

    @discardableResult
    func paste(
        from clipboard: FileClipboard,
        runTransfer: @escaping RunTransfer = { FileOperations.transfer($0) }
    ) -> Task<Void, Never>? {
        guard let directory else { return nil }
        let batch: TransferBatch
        let finishMove: (FileClipboard, FileClipboard.Move)?
        switch clipboard.beginPaste() {
        case let .copy(sources):
            batch = TransferBatch(operation: .copy, sources: sources, destination: directory)
            finishMove = nil
        case let .move(move):
            batch = TransferBatch(operation: .move, sources: move.sources, destination: directory)
            finishMove = (clipboard, move)
        }
        guard !batch.sources.isEmpty else { return nil }
        return performTransfer(TransferJob(batch), runTransfer: runTransfer, finishMove: finishMove)
    }

    @discardableResult
    func moveFiles(_ sources: [URL], into directory: URL) -> Task<Void, Never>? {
        guard !sources.isEmpty, renameDraft == nil else { return nil }
        let batch = TransferBatch(operation: .move, sources: sources, destination: directory)
        return performTransfer(TransferJob(batch), runTransfer: { FileOperations.transfer($0) })
    }

    @discardableResult
    func resolveCopyReplacement(_ request: CopyReplacement, replace: Bool) -> Task<Void, Never>? {
        guard let pending = pendingCopyReplacements.first, pending.request.id == request.id else { return nil }
        pendingCopyReplacements.removeFirst()
        guard replace else { return nil }
        return performTransfer(TransferJob(replacing: pending.request), runTransfer: pending.runTransfer)
    }

    private func performTransfer(
        _ job: TransferJob,
        runTransfer: @escaping RunTransfer,
        finishMove: (FileClipboard, FileClipboard.Move)? = nil
    ) -> Task<Void, Never> {
        runningTransfers += 1
        let events = runTransfer(job)
        return Task { [weak self] in
            var succeeded: Set<URL> = []
            var failures: [OperationFailure] = []
            for await event in events {
                if case let .itemFinished(result) = event {
                    switch result.outcome {
                    case .transferred:
                        succeeded.insert(result.source)
                    case let .failure(reason):
                        failures.append(OperationFailure(
                            source: result.source,
                            kind: .paste(operation: job.batch.operation, destination: job.batch.destination, reason: reason)
                        ))
                    case .replacementRequired:
                        break
                    }
                }
                self?.receive(event, for: job, runTransfer: runTransfer)
            }

            if self?.activeTransfer?.job.id == job.id { self?.clearTransferPresentation() }
            self?.runningTransfers -= 1
            defer {
                if let self, Self.openSessions.contains(self), !failures.isEmpty {
                    operationFailures.append(contentsOf: failures)
                }
            }
            var changed: Set<URL> = [job.batch.destination]
            if let (clipboard, move) = finishMove {
                clipboard.finish(move, succeeded: succeeded)
            }
            if job.batch.operation == .move {
                guard !succeeded.isEmpty else { return }
                changed.formUnion(succeeded.lazy.map { $0.deletingLastPathComponent() })
            }
            await Self.refreshOpenSessions(afterChanging: changed)
        }
    }

    private static func refreshOpenSessions(afterChanging directories: Set<URL>) async {
        let sessions = openSessions.allObjects
        let openDirectories = Set(sessions.flatMap { session in
            [session.directory, session.load?.directory].compactMap { $0 }
        })
        let searchRoots = Set(sessions.compactMap { session in
            session.search?.query.isEmpty == false ? session.directory : nil
        })
        async let changedPaths = FileOperations.matchingDirectoryPaths(openDirectories, affected: directories)
        async let changedSearchRoots = FileOperations.matchingSearchRoots(searchRoots, affected: directories)
        let (paths, roots) = await (changedPaths, changedSearchRoots)
        let refreshes = openSessions.allObjects.flatMap { $0.refresh(afterChanging: paths, searchRoots: roots) }
        for refresh in refreshes { await refresh.value }
    }

    func cancelTransfer(_ jobID: UUID) {
        guard transferPresentation?.jobID == jobID, let activeTransfer,
              activeTransfer.job.id == jobID, activeTransfer.job.cancel() else { return }
        transferPresentation?.isCanceling = true
    }

    private func receive(_ event: TransferEvent, for job: TransferJob, runTransfer: @escaping RunTransfer) {
        guard Self.openSessions.contains(self) else { return }
        switch event {
        case let .started(startedAt):
            guard job.isActive else { return }
            clearTransferPresentation()
            activeTransfer = ActiveTransfer(job: job, startedAt: startedAt)
            scheduleTransferPresentation(totalBytes: nil)
        case let .prepared(totalBytes, progress):
            guard activeTransfer?.job.id == job.id else { return }
            updateTransferProgress(progress)
            if transferPresentation == nil { scheduleTransferPresentation(totalBytes: totalBytes) }
        case let .progress(progress):
            guard activeTransfer?.job.id == job.id else { return }
            updateTransferProgress(progress)
        case let .itemFinished(result):
            if case let .replacementRequired(request) = result.outcome {
                pendingCopyReplacements.append(PendingCopyReplacement(request: request, runTransfer: runTransfer))
            }
        }
    }

    private func updateTransferProgress(_ progress: TransferProgress) {
        activeTransfer?.progress = progress
        if transferPresentation?.progress != progress { transferPresentation?.progress = progress }
    }

    private func scheduleTransferPresentation(totalBytes: Int64?) {
        guard let activeTransfer else { return }
        revealTransfer?.cancel()
        let job = activeTransfer.job
        let deadline = activeTransfer.startedAt + TransferPresentation.visibilityDelay(totalBytes: totalBytes)
        revealTransfer = Task { [weak self] in
            do {
                try await ContinuousClock().sleep(until: deadline)
            } catch { return }
            guard let self, let activeTransfer = self.activeTransfer,
                  activeTransfer.job.id == job.id, job.isActive else { return }
            transferPresentation = TransferPresentation(jobID: job.id, operation: job.batch.operation, progress: activeTransfer.progress)
        }
    }

    private func clearTransferPresentation() {
        revealTransfer?.cancel()
        revealTransfer = nil
        activeTransfer = nil
        if transferPresentation != nil { transferPresentation = nil }
    }

    func dismissOperationFailures(_ ids: Set<UUID>) {
        operationFailures.removeAll { ids.contains($0.id) }
    }

    @discardableResult
    func applySort(_ sort: EntrySort) -> Task<Void, Never>? {
        let visible: ListingTarget = search == nil ? .folder : .search
        guard self.sort != sort else { return sorts[visible] }
        self.sort = sort
        if search != nil { scheduleSort(.search, priority: .userInitiated) }
        scheduleSort(.folder, priority: search == nil ? .userInitiated : .utility)
        return sorts[visible]
    }

    private func scheduleSort(_ target: ListingTarget, priority: TaskPriority) {
        guard sorts[target] == nil else { return }
        let rows = target == .folder ? snapshot?.listing.rows : search?.listing.rows
        guard let rows, rows.count > 1 else { return }
        sorts[target] = Task(priority: priority) { [weak self] in
            guard let self, let sorted = try? await self.sortedRows(rows) else { return }
            switch target {
            case .folder: snapshot?.listing.reorder(sorted)
            case .search: search?.listing.reorder(sorted)
            }
            sorts[target] = nil
        }
    }

    private func navigate(to destination: Destination, historyGeneration: Int? = nil) -> Task<Void, Never> {
        Self.openSessions.add(self)
        cancelNavigation()
        endSearch(promoteFolderSort: false)
        cancelRename()
        let url: URL
        switch destination {
        case let .visit(directory): url = directory
        case let .history(index): url = history[index]
        }

        let request = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                do {
                    let sorted = try await readSortedRows(in: url)
                    if load?.needsReload == true {
                        load?.needsReload = false
                        continue
                    }
                    completeNavigation(to: destination, url: url, rows: sorted)
                    if let historyGeneration {
                        recentHistory?.recordLocation(url, after: historyGeneration)
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    load = nil
                    self.error = NavigationError(readError: error, directory: url)
                }
                return
            }
        }
        load = NavigationLoad(directory: url, task: request)
        return request
    }

    private func completeNavigation(to destination: Destination, url: URL, rows: [FileEntry]) {
        itemScope = UUID()
        load = nil
        refresh?.cancel()
        endSearch(promoteFolderSort: false)
        cancelRename()
        switch destination {
        case .visit where directory != url:
            if !history.isEmpty { history.removeSubrange((cursor + 1)...) }
            history.append(url)
            cursor = history.count - 1
        case let .history(index):
            cursor = index
        case .visit:
            break
        }

        sorts.removeValue(forKey: .folder)?.cancel()
        snapshot = Snapshot(directory: url, listing: FileListing(rows: rows))
    }

    private func refresh(afterChanging affectedPaths: Set<String>, searchRoots: Set<URL>) -> [Task<Void, Never>] {
        guard Self.openSessions.contains(self) else { return [] }
        if let pendingDirectory = load?.directory, affectedPaths.contains(pendingDirectory.path) {
            load?.needsReload = true
        }
        guard let destination = directory else { return [] }

        var requests: [Task<Void, Never>] = []
        if affectedPaths.contains(destination.path) {
            requests.append(refreshListing(in: destination, pendingRename: renameDraft))
        }
        if searchRoots.contains(destination), let search, !search.query.isEmpty {
            var restore = search.listing.selection.union(searchRequest?.selectionToRestore ?? [])
            if let draft = renameDraft, case let .renamed(renamedURL) = draft.state {
                if restore.remove(draft.source) != nil { restore.insert(renamedURL) }
                cancelRename()
            }
            if let request = startSearch(search.query, restoring: restore) {
                requests.append(request)
            }
        }
        return requests
    }

    private func refreshListing(in destination: URL, pendingRename: RenameDraft?) -> Task<Void, Never> {
        refresh?.cancel()
        let request = Task { [weak self] in
            guard let self else { return }
            do {
                let rows = try await readSortedRows(in: destination)
                guard directory == destination else { return }
                sorts.removeValue(forKey: .folder)?.cancel()
                var restore = snapshot?.listing.selection ?? []
                if let draft = pendingRename, case let .renamed(renamedURL) = draft.state {
                    if restore.remove(draft.source) != nil { restore.insert(renamedURL) }
                    if renameDraft === draft { cancelRename() }
                }
                snapshot?.listing.replaceRows(rows, restoring: restore)
            } catch {
                guard !Task.isCancelled, directory == destination else { return }
                let reason = error.localizedDescription
                if let draft = pendingRename, renameDraft === draft, case let .renamed(renamedURL) = draft.state {
                    operationFailures.append(OperationFailure(source: draft.source, kind: .renameRefresh(destination: renamedURL, reason: reason)))
                    cancelRename()
                } else {
                    operationFailures.append(OperationFailure(source: destination, kind: .refresh(reason: reason)))
                }
            }
        }
        refresh = request
        return request
    }

    func breadcrumbItems(in folder: URL) async throws -> [FileEntry] {
        let entries = try await readDirectory(folder)
        try Task.checkCancellation()
        let rows = await sortRows(entries, EntrySort())
        try Task.checkCancellation()
        return rows
    }

    private func readSortedRows(in directory: URL) async throws -> [FileEntry] {
        try await sortedRows(readDirectory(directory))
    }

    private func sortedRows(_ entries: [FileEntry]) async throws -> [FileEntry] {
        try Task.checkCancellation()
        while true {
            let requested = sort
            let rows = await sortRows(entries, requested)
            try Task.checkCancellation()
            if requested == sort { return rows }
        }
    }
}

struct CommandTargets {
    private let listing: FileListing?
    private let resolved: [FileEntry]
    private let clicked: FileEntry?

    init(entries: [FileEntry], clickedURL: URL? = nil) {
        listing = nil
        resolved = entries
        clicked = clickedURL.flatMap { url in entries.first { $0.url == url } }
    }

    fileprivate init(listing: FileListing) {
        if listing.selection.count > 1 {
            self.listing = listing
            resolved = []
        } else {
            self.listing = nil
            resolved = listing.selectedEntry.map { [$0] } ?? []
        }
        clicked = nil
    }

    var count: Int { listing?.selection.count ?? resolved.count }
    var single: FileEntry? { resolved.count == 1 ? resolved.first : nil }
    var entries: [FileEntry] {
        guard let listing else { return resolved }
        return listing.entries(matching: listing.selection) ?? []
    }
    var urls: [URL] { entries.map(\.url) }

    func forAction(_ action: ExplorerAction) -> Self {
        if let clicked, action == .copyPath || ExplorerAction.developmentActions.contains(action) {
            return Self(entries: [clicked])
        }
        return self
    }
}

@MainActor
@Observable
final class BrowserTabs {
    struct CommandScope: Equatable {
        let activation: UUID
        let items: UUID
    }

    private(set) var activation = UUID()
    var commandScope: CommandScope { CommandScope(activation: activation, items: active.itemScope) }

    private let makeSession: () -> BrowserSession
    private var activeIndex = 0
    private(set) var sessions: [BrowserSession]

    var active: BrowserSession { sessions[activeIndex] }

    init(makeSession: @escaping () -> BrowserSession = { BrowserSession() }) {
        self.makeSession = makeSession
        sessions = [makeSession()]
    }

    @discardableResult
    func open(at fallback: URL) -> Task<Void, Never> {
        let directory = active.directory ?? fallback
        let session = makeSession()
        sessions.append(session)
        activeIndex = sessions.count - 1
        activation = UUID()
        return session.visit(directory)
    }

    func select(_ session: BrowserSession) {
        if session !== active, let index = sessions.firstIndex(where: { $0 === session }) {
            activation = UUID()
            activeIndex = index
        }
    }

    func close(_ session: BrowserSession) -> Bool {
        guard let index = sessions.firstIndex(where: { $0 === session }) else { return true }
        guard sessions.count > 1 else { return false }
        if session === active { activation = UUID() }
        sessions.remove(at: index)
        if index < activeIndex { activeIndex -= 1 }
        activeIndex = min(activeIndex, sessions.count - 1)
        session.cancelReads()
        return true
    }

    func closeActive() -> Bool { close(active) }

    func closeAll() {
        activation = UUID()
        for session in sessions { session.cancelReads() }
    }
}
