import Foundation
import Observation

@MainActor
@Observable
final class BrowserSession: Identifiable {
    typealias ReadDirectory = @Sendable (URL) async throws -> [FileEntry]
    typealias SortRows = @Sendable ([FileEntry], EntrySort) async -> [FileEntry]
    typealias ScanSearch = @Sendable (URL, String, @escaping @Sendable (SearchReader.Batch) async -> Void) async -> Void
    typealias RunTransfer = @Sendable (TransferJob) -> AsyncStream<TransferEvent>
    typealias RunTrash = @Sendable ([URL]) async -> [TrashResult]

    struct FolderMetadata: Equatable, Sendable {
        let modified: Date?
        let created: Date?
        let permissions: Int?
    }

    @MainActor
    @Observable
    final class ListingStore {
        private(set) var rows: [FileEntry]
        private(set) var rowsRevision = UUID()
        private(set) var selection: Set<URL>
        private(set) var selectedEntry: FileEntry?
        @ObservationIgnored private(set) var listing: FileListing

        init(_ listing: FileListing = FileListing()) {
            self.listing = listing
            rows = listing.rows
            selection = listing.selection
            selectedEntry = listing.selectedEntry
        }

        func select(_ urls: Set<URL>) {
            let previousSelection = selection
            let previousEntry = selectedEntry
            listing.select(urls)
            if listing.selection != previousSelection { selection = listing.selection }
            if listing.selectedEntry != previousEntry { selectedEntry = listing.selectedEntry }
        }

        func reorder(_ sortedRows: [FileEntry]) {
            listing.reorder(sortedRows)
            rowsRevision = UUID()
            rows = listing.rows
        }

        func replaceRows(_ newRows: [FileEntry], restoring urls: Set<URL>) {
            let previousSelection = selection
            let previousEntry = selectedEntry
            listing.replaceRows(newRows, restoring: urls)
            rowsRevision = UUID()
            rows = listing.rows
            if listing.selection != previousSelection { selection = listing.selection }
            if listing.selectedEntry != previousEntry { selectedEntry = listing.selectedEntry }
        }

        func applyMerge(_ merged: [FileEntry], incoming batch: [FileEntry], restoring pending: inout Set<URL>) {
            let previousSelection = selection
            let previousEntry = selectedEntry
            listing.applyMerge(merged, incoming: batch, restoring: &pending)
            rowsRevision = UUID()
            rows = listing.rows
            if listing.selection != previousSelection { selection = listing.selection }
            if listing.selectedEntry != previousEntry { selectedEntry = listing.selectedEntry }
        }
    }

    @MainActor
    struct Snapshot {
        let directory: URL
        let canonicalPath: String
        let store: ListingStore

        var listing: FileListing { store.listing }
        var rows: [FileEntry] { store.rows }
    }

    struct UnavailableVolume: Equatable, Sendable {
        let volumeURL: URL
        let volumeName: String
        let directory: URL

        var title: String { "“\(volumeName)” is unavailable" }
        var message: String {
            "This location was disconnected or ejected. Choose another location or reconnect “\(volumeName)” to browse it again."
        }
    }

    @MainActor
    struct Search {
        var query = ""
        let store = ListingStore()
        var skippedFolders: [SearchReader.SkippedFolder] = []
        var isSearching = false

        var listing: FileListing { store.listing }
        var rows: [FileEntry] { store.rows }
    }

    struct OperationFailure: Identifiable {
        enum Kind: Equatable {
            case application(FileApplicationAction, reason: String)
            case clipboard(operation: TransferOperation)
            case createFolder(name: String, reason: FileNameFailure)
            case eject(name: String, reason: String)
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
        let commitsOnFocusLoss: Bool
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

        init(entry: FileEntry, commitsOnFocusLoss: Bool = false) {
            source = entry.url
            text = entry.name
            self.commitsOnFocusLoss = commitsOnFocusLoss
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
        var canonicalPath: String?
        var watcher: FolderWatcher?
        var needsReload = false
        var hasExternalChange = false
    }

    private struct FolderRefresh {
        struct Options {
            var pendingRename: RenameDraft?
            var reportsErrors = false
            var allowsDuringRename = false
            var isManualRefresh = false

            mutating func merge(_ other: Self) {
                if let rename = other.pendingRename { pendingRename = rename }
                if other.reportsErrors { reportsErrors = true }
                if other.allowsDuringRename { allowsDuringRename = true }
                if other.isManualRefresh { isManualRefresh = true }
            }
        }

        let directory: URL
        let task: Task<Void, Never>
        var needsReload = false
        var pending: Options

        mutating func takePending() -> Options {
            let current = pending
            needsReload = false
            pending = Options()
            return current
        }
    }

    private struct SearchRequest {
        let id: UUID
        let task: Task<Void, Never>
        var selectionToRestore: Set<URL>
    }

    @MainActor
    private struct DelayedReveal {
        private var task: Task<Void, Never>?

        mutating func schedule(until deadline: ContinuousClock.Instant, perform reveal: @escaping @MainActor () -> Void) {
            task?.cancel()
            task = Task {
                do { try await ContinuousClock().sleep(until: deadline) } catch { return }
                guard !Task.isCancelled else { return }
                reveal()
            }
        }

        mutating func cancel() {
            task?.cancel()
            task = nil
        }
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
    @ObservationIgnored private var refresh: FolderRefresh?
    @ObservationIgnored private var folderWatcher: FolderWatcher?
    @ObservationIgnored private var folderMetadata: FolderMetadata?
    @ObservationIgnored private var hasPendingFolderChange = false
    @ObservationIgnored private var searchRequest: SearchRequest?
    @ObservationIgnored private var activeTransfer: ActiveTransfer?
    @ObservationIgnored private var transferReveal = DelayedReveal()
    @ObservationIgnored private var trashReveal = DelayedReveal()
    private(set) var isClosed = false
    private(set) var snapshot: Snapshot?
    private(set) var unavailableVolume: UnavailableVolume?
    private(set) var search: Search?
    private(set) var error: NavigationError?
    private(set) var sort = EntrySort()
    var browseLayout: BrowseLayout = .details {
        didSet {
            if browseLayout != oldValue { resetTypeSelect() }
        }
    }
    @ObservationIgnored private var typeSelectBuffer = TypeSelectBuffer()
    private(set) var operationFailures: [OperationFailure] = []
    private(set) var transferPresentation: TransferPresentation?
    private(set) var renameDraft: RenameDraft?
    private var pendingFolderCreationID: UUID?
    private(set) var isTrashing = false
    private(set) var showsTrashProgress = false
    private(set) var itemScope = UUID()
    private(set) var metadataGeneration = 0
    private(set) var folderMetadataGeneration = 0
    private var runningTransfers = 0
    private var pendingCopyReplacements: [PendingCopyReplacement] = []

    var isCreatingFolder: Bool { pendingFolderCreationID != nil }

    private var activeStore: ListingStore? { search?.store ?? snapshot?.store }
    var listing: FileListing { activeStore?.listing ?? FileListing() }

    var selection: Set<URL> {
        get { activeStore?.selection ?? [] }
        set {
            guard newValue != selection else { return }
            resetTypeSelect()
            applySelection(newValue)
        }
    }

    private func applySelection(_ urls: Set<URL>) {
        if let search {
            search.store.select(urls)
            searchRequest?.selectionToRestore.removeAll()
        } else {
            snapshot?.store.select(urls)
        }
    }

    func isTypeSelectActive(at now: ContinuousClock.Instant = .now) -> Bool {
        typeSelectBuffer.isActive(at: now)
    }

    func resetTypeSelect() {
        typeSelectBuffer.reset()
    }

    @discardableResult
    func clearTypeSelect(at now: ContinuousClock.Instant = .now) -> Bool {
        let active = typeSelectBuffer.isActive(at: now)
        typeSelectBuffer.reset()
        return active
    }

    @discardableResult
    func typeSelect(
        _ characters: String,
        preferredCurrent: URL? = nil,
        at now: ContinuousClock.Instant = .now
    ) -> URL? {
        guard renameDraft == nil, !characters.isEmpty else { return nil }
        let activePrefix = typeSelectBuffer.activeText(at: now)
        let current = preferredCurrent.flatMap { listing.selection.contains($0) ? $0 : nil } ?? listing.firstSelectedURL
        guard let match = listing.typeSelectMatch(appending: characters, to: activePrefix, after: current) else {
            typeSelectBuffer.reset()
            return nil
        }
        typeSelectBuffer.update(match.prefix, at: now)
        let url = listing.rows[match.index].url
        if selection != [url] { applySelection([url]) }
        return url
    }

    var copyReplacement: CopyReplacement? {
        runningTransfers == 0 ? pendingCopyReplacements.first?.request : nil
    }
    var directory: URL? { snapshot?.directory ?? unavailableVolume?.directory }
    var canonicalDirectoryPath: String? { snapshot?.canonicalPath }
    var isUnavailable: Bool { unavailableVolume != nil }
    private var hasAvailableDirectory: Bool { directory != nil && !isUnavailable }
    var rows: [FileEntry] { activeStore?.rows ?? [] }
    var rowsRevision: UUID? { activeStore?.rowsRevision }
    var visibleLayout: BrowseLayout { search == nil ? browseLayout : .details }
    var canGoBack: Bool { cursor > 0 }
    var canGoForward: Bool { cursor + 1 < history.count }
    var parent: URL? {
        guard let directory, directory.path != "/" else { return nil }
        return directory.deletingLastPathComponent()
    }

    var selectedEntry: FileEntry? { activeStore?.selectedEntry }
    var commandTargets: CommandTargets {
        guard let store = activeStore else { return CommandTargets(entries: []) }
        if store.selection.count > 1 {
            _ = store.rows
            return CommandTargets(listing: store.listing)
        }
        return CommandTargets(entries: store.selectedEntry.map { [$0] } ?? [])
    }

    func canPerform(_ action: ExplorerAction, on targets: CommandTargets) -> Bool {
        switch action {
        case .back: canGoBack
        case .forward: canGoForward
        case .parent: parent != nil
        case .editPath, .newTab, .closeTab, .toggleSidebar, .toggleDetailsPane: true
        case .refresh: directory != nil
        case .find, .pasteFiles, .copyCurrentFolderPath: hasAvailableDirectory
        case .clearSearch: search != nil
        case .open, .rename: !isUnavailable && renameDraft == nil && targets.single != nil
        case .quickLook: !isUnavailable && renameDraft == nil && targets.single?.isFolder == false
        case .trash: !isUnavailable && canMoveToTrash && targets.count > 0
        case .copyFiles, .cutFiles: !isUnavailable && targets.count > 0
        case .copyPath: !isUnavailable && (targets.count > 0 || directory != nil)
        case .newFolder: hasAvailableDirectory && !isClosed && !isCreatingFolder && renameDraft == nil
        case .properties: hasAvailableDirectory && renameDraft == nil
        case .share: hasAvailableDirectory && renameDraft == nil && !targets.shareableURLs.isEmpty
        case .openInTerminal, .openInCodeEditor: hasAvailableDirectory && targets.count <= 1
        case .addToFavorites: !isUnavailable && targets.single?.isFolder == true
        case .increaseDetailsSize, .decreaseDetailsSize: !isUnavailable && visibleLayout == .details && renameDraft == nil
        }
    }

    var selectedURLs: [URL] { commandTargets.urls }

    var canMoveToTrash: Bool { !isClosed && !isTrashing && renameDraft == nil }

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
        Self.openSessions.add(self)
    }

    func beginSearch() {
        guard hasAvailableDirectory, search == nil else { return }
        resetTypeSelect()
        clearRenameDraft()
        itemScope = UUID()
        search = Search()
    }

    @discardableResult
    func updateSearch(_ query: String) -> Task<Void, Never>? {
        guard let search, search.query != query else { return nil }
        clearRenameDraft()
        return startSearch(query, restoring: [])
    }

    func submitSearch(repeating query: String? = nil) {
        if let query, search != nil {
            clearRenameDraft()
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
        resetTypeSelect()
        clearRenameDraft()
        itemScope = UUID()
        searchRequest?.task.cancel()
        searchRequest = nil
        sorts.removeValue(forKey: .search)?.cancel()
        search = nil
        if promoteFolderSort {
            if let folderSort = sorts[.folder] {
                Task.detached(priority: .userInitiated) { await folderSort.value }
            }
            if let refreshTask = flushPendingFolderChange() {
                return refreshTask
            }
        }
        return sorts[.folder]
    }

    private func startSearch(_ query: String, restoring selectionToRestore: Set<URL>) -> Task<Void, Never>? {
        resetTypeSelect()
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
            search.store.applyMerge(merged, incoming: batch.rows, restoring: &request.selectionToRestore)
            searchRequest = request
            if !batch.skippedFolders.isEmpty {
                search.skippedFolders.append(contentsOf: batch.skippedFolders)
                self.search = search
            }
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

    @discardableResult
    func refreshCurrentFolder() -> Task<Void, Never>? {
        guard let directory else { return nil }
        if isUnavailable {
            return visit(directory)
        }
        let tasks = refresh(afterChanging: [directory.path], searchRoots: [directory], isManualRefresh: true)
        guard !tasks.isEmpty else { return nil }
        return Task {
            for task in tasks { await task.value }
        }
    }

    func metadataGeneration(for subject: DetailsPaneSubject) -> Int {
        switch subject {
        case .folder: folderMetadataGeneration
        case .single, .multiple: metadataGeneration
        }
    }

    func invalidateSelectionMetadata() {
        guard !isClosed else { return }
        metadataGeneration += 1
    }

    @discardableResult
    func createNewFolder(
        create: @escaping @Sendable (URL) async -> Result<URL, FileNameFailure> = {
            await FileOperations.createNewFolder(in: $0)
        }
    ) -> Task<Void, Never>? {
        guard hasAvailableDirectory, let directory, !isClosed, !isCreatingFolder, renameDraft == nil else { return nil }
        if search != nil { endSearch(promoteFolderSort: false) }
        resetTypeSelect()
        let creationID = UUID()
        let scope = itemScope
        pendingFolderCreationID = creationID
        return Task { [weak self] in
            defer {
                if self?.pendingFolderCreationID == creationID {
                    self?.pendingFolderCreationID = nil
                }
            }
            switch await create(directory) {
            case let .success(createdURL):
                await Self.refreshOpenSessions(afterChanging: [directory])
                guard let self,
                      !isClosed,
                      pendingFolderCreationID == creationID,
                      itemScope == scope,
                      self.directory == directory,
                      search == nil,
                      renameDraft == nil,
                      let entry = listing.singleEntry(in: [createdURL]), entry.isFolder else { return }
                selection = [entry.url]
                renameDraft = RenameDraft(entry: entry, commitsOnFocusLoss: true)
            case let .failure(reason):
                guard let self,
                      !isClosed,
                      pendingFolderCreationID == creationID,
                      itemScope == scope,
                      self.directory == directory else { return }
                operationFailures.append(OperationFailure(
                    source: directory,
                    kind: .createFolder(name: FileOperations.defaultNewFolderName, reason: reason)
                ))
            }
        }
    }

    func cancelNavigation() {
        cancelPendingLoad()
        flushPendingFolderChange()
    }

    private func cancelPendingLoad() {
        itemScope = UUID()
        load?.watcher?.cancel()
        load?.task.cancel()
        load = nil
        error = nil
    }

    func close() {
        isClosed = true
        pendingFolderCreationID = nil
        Self.openSessions.remove(self)
        resetTypeSelect()
        folderWatcher?.cancel()
        folderWatcher = nil
        hasPendingFolderChange = false
        for task in sorts.values { task.cancel() }
        sorts.removeAll()
        cancelPendingLoad()
        endSearch(promoteFolderSort: false)
        refresh?.task.cancel()
        refresh = nil
        clearRenameDraft()
        clearTransferPresentation()
        clearTrashPresentation()
        pendingCopyReplacements.removeAll()
    }

    func beginRename() {
        guard !isUnavailable, renameDraft == nil, let entry = selectedEntry else { return }
        resetTypeSelect()
        renameDraft = RenameDraft(entry: entry)
    }

    func cancelRename() {
        guard renameDraft != nil else { return }
        clearRenameDraft()
        flushPendingFolderChange()
    }

    private func clearRenameDraft() {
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
        guard !isClosed else { return }
        operationFailures.append(contentsOf: sources.map { OperationFailure(source: $0, kind: .clipboard(operation: operation)) })
    }

    func reportApplicationFailure(_ action: FileApplicationAction, file: URL, scope: UUID, error: Error) {
        guard itemScope == scope, !isClosed else { return }
        operationFailures.append(OperationFailure(source: file, kind: .application(action, reason: error.localizedDescription)))
    }

    func reportEjectFailure(volume: MountedVolume, reason: String) {
        guard !isClosed else { return }
        operationFailures.append(OperationFailure(source: volume.url, kind: .eject(name: volume.displayName, reason: reason)))
    }

    static func handleVolumeRemoval(volumeURL: URL, volumeName: String, canonicalVolumePath: String) {
        for session in openSessions.allObjects {
            session.markUnavailableIfAffected(
                volumeURL: volumeURL,
                volumeName: volumeName,
                canonicalVolumePath: canonicalVolumePath
            )
        }
    }

    func markUnavailableIfAffected(volumeURL: URL, volumeName: String, canonicalVolumePath: String) {
        guard !isClosed else { return }
        let snapshotAffected = snapshot.map {
            MountedVolumes.isPath($0.canonicalPath, insideVolume: canonicalVolumePath)
        } ?? false
        let loadAffected: Bool
        if let load {
            let loadPath = load.canonicalPath ?? load.directory.standardizedFileURL.path
            loadAffected = MountedVolumes.isPath(loadPath, insideVolume: canonicalVolumePath)
                || MountedVolumes.isPath(load.directory.standardizedFileURL.path, insideVolume: volumeURL.standardizedFileURL.path)
        } else {
            loadAffected = false
        }
        guard snapshotAffected || loadAffected else { return }

        if loadAffected {
            let pendingDirectory = load?.directory
            cancelPendingLoad()
            if !snapshotAffected {
                if snapshot == nil, let pendingDirectory {
                    applyUnavailable(volumeURL: volumeURL, volumeName: volumeName, directory: pendingDirectory)
                } else {
                    error = .message("“\(volumeName)” is unavailable.")
                }
                return
            }
        }

        if let currentDirectory = snapshot?.directory {
            applyUnavailable(volumeURL: volumeURL, volumeName: volumeName, directory: currentDirectory)
        }
    }

    private func applyUnavailable(volumeURL: URL, volumeName: String, directory: URL) {
        let next = UnavailableVolume(volumeURL: volumeURL, volumeName: volumeName, directory: directory)
        if unavailableVolume == next, rows.isEmpty, selection.isEmpty { return }
        resetTypeSelect()
        pendingFolderCreationID = nil
        folderWatcher?.cancel()
        folderWatcher = nil
        hasPendingFolderChange = false
        refresh?.task.cancel()
        refresh = nil
        for task in sorts.values { task.cancel() }
        sorts.removeAll()
        endSearch(promoteFolderSort: false)
        clearRenameDraft()
        snapshot?.store.replaceRows([], restoring: [])
        error = nil
        unavailableVolume = next
        itemScope = UUID()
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
        guard !isUnavailable, canMoveToTrash, !entries.isEmpty else { return nil }
        let sources = entries.map(\.url)
        isTrashing = true
        scheduleTrashPresentation(for: entries)
        return Task { [weak self] in
            defer { self?.isTrashing = false }
            let results = await runTrash(sources)
            self?.clearTrashPresentation()
            let affected = Set(sources.lazy.map { $0.deletingLastPathComponent() })
            await Self.refreshOpenSessions(afterChanging: affected)
            if let self, !isClosed {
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
        trashReveal.schedule(until: ContinuousClock.now + .milliseconds(500)) { [weak self] in
            guard let self, isTrashing, !isClosed else { return }
            showsTrashProgress = true
        }
    }

    private func clearTrashPresentation() {
        trashReveal.cancel()
        showsTrashProgress = false
    }

    @discardableResult
    func paste(
        from clipboard: FileClipboard,
        runTransfer: @escaping RunTransfer = { FileOperations.transfer($0) }
    ) -> Task<Void, Never>? {
        guard hasAvailableDirectory, let directory, !isClosed else { return nil }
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
        guard !isUnavailable, !isClosed, !sources.isEmpty, renameDraft == nil else { return nil }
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
                if let self, !isClosed, !failures.isEmpty {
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
        guard !isClosed else { return }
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
        let job = activeTransfer.job
        let deadline = activeTransfer.startedAt + TransferPresentation.visibilityDelay(totalBytes: totalBytes)
        transferReveal.schedule(until: deadline) { [weak self] in
            guard let self, !isClosed, let activeTransfer = self.activeTransfer,
                  activeTransfer.job.id == job.id, job.isActive else { return }
            transferPresentation = TransferPresentation(jobID: job.id, operation: job.batch.operation, progress: activeTransfer.progress)
        }
    }

    private func clearTransferPresentation() {
        transferReveal.cancel()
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
        resetTypeSelect()
        self.sort = sort
        if search != nil { scheduleSort(.search, priority: .userInitiated) }
        scheduleSort(.folder, priority: search == nil ? .userInitiated : .utility)
        return sorts[visible]
    }

    private func scheduleSort(_ target: ListingTarget, priority: TaskPriority) {
        guard sorts[target] == nil else { return }
        let rows = target == .folder ? snapshot?.store.listing.rows : search?.store.listing.rows
        guard let rows, rows.count > 1 else { return }
        sorts[target] = Task(priority: priority) { [weak self] in
            guard let self, let sorted = try? await self.sortedRows(rows) else { return }
            switch target {
            case .folder: snapshot?.store.reorder(sorted)
            case .search: search?.store.reorder(sorted)
            }
            sorts[target] = nil
        }
    }

    private func navigate(to destination: Destination, historyGeneration: Int? = nil) -> Task<Void, Never> {
        guard !isClosed else { return Task {} }
        resetTypeSelect()
        cancelPendingLoad()
        endSearch(promoteFolderSort: false)
        clearRenameDraft()
        let url: URL
        switch destination {
        case let .visit(directory): url = directory
        case let .history(index): url = history[index]
        }

        let request = Task { [weak self] in
            async let resolvedPath = Self.resolveCanonicalPath(for: url)
            let watcher = await FolderWatcher.start(directory: url) { [weak self] in
                self?.handleExternalChange(in: url)
            }
            let canonicalPath = await resolvedPath
            guard let self, !Task.isCancelled, !isClosed else {
                watcher.cancel()
                return
            }
            load?.canonicalPath = canonicalPath
            load?.watcher = watcher
            while !Task.isCancelled {
                load?.needsReload = false
                load?.hasExternalChange = false
                do {
                    async let folderMetadata = Self.readFolderMetadata(at: url)
                    let sorted = try await readSortedRows(in: url)
                    let metadata = await folderMetadata
                    guard !Task.isCancelled, !isClosed else {
                        watcher.cancel()
                        return
                    }
                    if load?.needsReload == true {
                        continue
                    }
                    let needsFollowupRefresh = load?.hasExternalChange == true
                    completeNavigation(
                        to: destination,
                        url: url,
                        canonicalPath: canonicalPath,
                        rows: sorted,
                        folderMetadata: metadata,
                        watcher: watcher
                    )
                    if let historyGeneration {
                        recentHistory?.recordLocation(url, after: historyGeneration)
                    }
                    if needsFollowupRefresh {
                        _ = refreshListing(in: url)
                    }
                } catch {
                    watcher.cancel()
                    guard !Task.isCancelled else { return }
                    load = nil
                    if unavailableVolume?.directory != url {
                        self.error = NavigationError(readError: error, directory: url)
                    }
                    flushPendingFolderChange()
                }
                return
            }
            watcher.cancel()
        }
        load = NavigationLoad(directory: url, task: request)
        return request
    }

    private func completeNavigation(
        to destination: Destination,
        url: URL,
        canonicalPath: String,
        rows: [FileEntry],
        folderMetadata: FolderMetadata?,
        watcher: FolderWatcher
    ) {
        resetTypeSelect()
        itemScope = UUID()
        pendingFolderCreationID = nil
        load = nil
        refresh?.task.cancel()
        refresh = nil
        hasPendingFolderChange = false
        endSearch(promoteFolderSort: false)
        clearRenameDraft()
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
        self.folderMetadata = folderMetadata
        unavailableVolume = nil
        error = nil
        snapshot = Snapshot(directory: url, canonicalPath: canonicalPath, store: ListingStore(FileListing(rows: rows)))
        folderWatcher?.cancel()
        folderWatcher = watcher
    }

    private static func resolveCanonicalPath(for directory: URL) async -> String {
        await Task.detached(priority: Task.currentPriority) {
            MountedVolumes.canonicalPath(for: directory)
        }.value
    }

    private func handleExternalChange(in watchedDirectory: URL) {
        guard !isClosed else { return }
        if load?.directory == watchedDirectory {
            load?.hasExternalChange = true
            return
        }
        guard !isUnavailable, directory == watchedDirectory else { return }
        if renameDraft != nil || search != nil {
            hasPendingFolderChange = true
            return
        }
        _ = refreshListing(in: watchedDirectory)
    }

    @discardableResult
    private func flushPendingFolderChange() -> Task<Void, Never>? {
        guard hasPendingFolderChange, !isClosed, !isUnavailable, search == nil, renameDraft == nil, load == nil, let directory else {
            return nil
        }
        hasPendingFolderChange = false
        return refreshListing(in: directory)
    }

    private func refresh(
        afterChanging affectedPaths: Set<String>,
        searchRoots: Set<URL>,
        isManualRefresh: Bool = false
    ) -> [Task<Void, Never>] {
        guard !isClosed else { return [] }
        if let pendingDirectory = load?.directory, affectedPaths.contains(pendingDirectory.path) {
            load?.needsReload = true
        }
        guard !isUnavailable, let destination = directory else { return [] }

        var requests: [Task<Void, Never>] = []
        if affectedPaths.contains(destination.path) {
            let options = FolderRefresh.Options(
                pendingRename: renameDraft,
                reportsErrors: true,
                allowsDuringRename: true,
                isManualRefresh: isManualRefresh
            )
            requests.append(refreshListing(in: destination, options: options))
        }
        if searchRoots.contains(destination), let search, !search.query.isEmpty {
            var restore = search.listing.selection.union(searchRequest?.selectionToRestore ?? [])
            if let draft = renameDraft, case let .renamed(renamedURL) = draft.state {
                if restore.remove(draft.source) != nil { restore.insert(renamedURL) }
                clearRenameDraft()
            }
            if let request = startSearch(search.query, restoring: restore) {
                requests.append(request)
            }
        }
        return requests
    }

    private func refreshListing(in destination: URL, options: FolderRefresh.Options = .init()) -> Task<Void, Never> {
        if var active = refresh, active.directory == destination {
            active.needsReload = true
            active.pending.merge(options)
            refresh = active
            return active.task
        }
        refresh?.task.cancel()
        let request = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, !isClosed, directory == destination else { return }
                let pass = refresh?.takePending() ?? FolderRefresh.Options(allowsDuringRename: true)
                hasPendingFolderChange = false
                do {
                    async let freshFolderMetadata = Self.readFolderMetadata(at: destination)
                    let entries = try await readDirectory(destination)
                    let folderMetadata = await freshFolderMetadata
                    guard !Task.isCancelled, !isClosed, directory == destination else { return }
                    if !pass.allowsDuringRename, renameDraft != nil {
                        if deferRefreshForRename(in: destination) { continue }
                        return
                    }
                    let existing = snapshot?.store.listing.rows
                    let comparison = await Self.compareRefresh(
                        entries,
                        against: existing,
                        checkContent: pass.pendingRename == nil
                    )
                    guard !Task.isCancelled, !isClosed, directory == destination else { return }
                    let folderMetadataChanged = folderMetadata != self.folderMetadata
                    if comparison == .unchanged {
                        self.folderMetadata = folderMetadata
                        bumpMetadataGenerations(
                            invalidateAll: pass.isManualRefresh,
                            folderChanged: folderMetadataChanged
                        )
                        if refresh?.needsReload != true, let folderSort = sorts[.folder] {
                            await folderSort.value
                        }
                    } else {
                        let rows = try await sortedRows(entries)
                        guard !Task.isCancelled, !isClosed, directory == destination else { return }
                        if !pass.allowsDuringRename, renameDraft != nil {
                            if deferRefreshForRename(in: destination) { continue }
                            return
                        }
                        sorts.removeValue(forKey: .folder)?.cancel()
                        var restore = snapshot?.store.listing.selection ?? []
                        if let draft = pass.pendingRename, case let .renamed(renamedURL) = draft.state {
                            if restore.remove(draft.source) != nil { restore.insert(renamedURL) }
                            if renameDraft === draft { clearRenameDraft() }
                        }
                        snapshot?.store.replaceRows(rows, restoring: restore)
                        self.folderMetadata = folderMetadata
                        bumpMetadataGenerations(
                            invalidateAll: pass.isManualRefresh,
                            folderChanged: folderMetadataChanged || comparison == .membershipChanged
                        )
                    }
                } catch {
                    guard !Task.isCancelled, !isClosed, directory == destination else { return }
                    let reason = error.localizedDescription
                    if let draft = pass.pendingRename, renameDraft === draft, case let .renamed(renamedURL) = draft.state {
                        operationFailures.append(OperationFailure(source: draft.source, kind: .renameRefresh(destination: renamedURL, reason: reason)))
                        clearRenameDraft()
                    } else if pass.reportsErrors {
                        operationFailures.append(OperationFailure(source: destination, kind: .refresh(reason: reason)))
                    }
                }
                if refresh?.needsReload == true || (hasPendingFolderChange && renameDraft == nil && search == nil) {
                    continue
                }
                if refresh?.directory == destination { refresh = nil }
                return
            }
        }
        refresh = FolderRefresh(directory: destination, task: request, pending: options)
        return request
    }

    private func deferRefreshForRename(in destination: URL) -> Bool {
        if refresh?.needsReload == true { return true }
        hasPendingFolderChange = true
        if refresh?.directory == destination { refresh = nil }
        return false
    }

    private func bumpMetadataGenerations(invalidateAll: Bool, folderChanged: Bool) {
        if invalidateAll {
            metadataGeneration += 1
            folderMetadataGeneration += 1
        } else if folderChanged {
            folderMetadataGeneration += 1
        }
    }

    func breadcrumbItems(in folder: URL) async throws -> [FileEntry] {
        let entries = try await readDirectory(folder)
        try Task.checkCancellation()
        let rows = await sortRows(entries, EntrySort())
        try Task.checkCancellation()
        return rows
    }

    private static func readFolderMetadata(at directory: URL) async -> FolderMetadata? {
        await Task.detached(priority: Task.currentPriority) {
            var freshURL = directory
            freshURL.removeAllCachedResourceValues()
            let values = try? freshURL.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
            let attributes = try? FileManager.default.attributesOfItem(atPath: directory.path)
            let modified = values?.contentModificationDate ?? (attributes?[.modificationDate] as? Date)
            let created = values?.creationDate ?? (attributes?[.creationDate] as? Date)
            let permissions = (attributes?[.posixPermissions] as? NSNumber)?.intValue
            guard modified != nil || created != nil || permissions != nil else { return nil }
            return FolderMetadata(modified: modified, created: created, permissions: permissions)
        }.value
    }

    private enum RefreshComparison: Sendable {
        case unchanged
        case metadataChanged
        case membershipChanged
    }

    private static func compareRefresh(
        _ incoming: [FileEntry],
        against existing: [FileEntry]?,
        checkContent: Bool
    ) async -> RefreshComparison {
        guard let existing, incoming.count == existing.count else { return .membershipChanged }
        let compare: @Sendable () -> RefreshComparison = {
            if checkContent, incoming == existing { return .unchanged }
            var remaining = Dictionary<URL, FileEntry>(minimumCapacity: existing.count)
            for entry in existing {
                remaining[entry.url] = entry
            }
            if remaining.count != existing.count {
                guard Set(incoming.lazy.map(\.url)) == Set(existing.lazy.map(\.url)) else {
                    return .membershipChanged
                }
                return checkContent && Set(incoming) == Set(existing) ? .unchanged : .metadataChanged
            }
            var contentChanged = !checkContent
            for entry in incoming {
                guard let prior = remaining.removeValue(forKey: entry.url) else {
                    return .membershipChanged
                }
                if !contentChanged, prior != entry {
                    contentChanged = true
                }
            }
            guard remaining.isEmpty else { return .membershipChanged }
            return contentChanged ? .metadataChanged : .unchanged
        }
        if incoming.count <= 64 { return compare() }
        return await Task.detached(priority: Task.currentPriority, operation: compare).value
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

    init(listing: FileListing) {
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
    var shareableURLs: [URL] {
        let entries = self.entries
        guard !entries.isEmpty, entries.allSatisfy({ !$0.isFolder }) else { return [] }
        return entries.map(\.url)
    }

    func forAction(_ action: ExplorerAction) -> Self {
        if let clicked, action == .copyPath || ExplorerAction.developmentActions.contains(action) {
            return Self(entries: [clicked])
        }
        return self
    }
}
