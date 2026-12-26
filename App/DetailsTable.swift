import AppKit
import Carbon.HIToolbox
import SwiftUI

enum DetailsSize: Int {
    case small, standard, large, extraLarge

    var fontSize: CGFloat? {
        switch self {
        case .small: 12
        case .standard: nil
        case .large: 15
        case .extraLarge: 17
        }
    }

    var font: Font? { fontSize.map { .system(size: $0) } }
    var nsFont: NSFont { .systemFont(ofSize: fontSize ?? NSFont.systemFontSize) }

    var iconSize: CGFloat {
        switch self {
        case .small: 14
        case .standard: 16
        case .large: 20
        case .extraLarge: 24
        }
    }

    var rowHeight: CGFloat { iconSize + 10 }

    func adjusted(by step: Int) -> Self? { Self(rawValue: rawValue + step) }
}

struct DetailsSizeMenuItems: View {
    let canPerform: (ExplorerAction) -> Bool
    let perform: (ExplorerAction) -> Void

    var body: some View {
        ForEach(ExplorerAction.detailsSizeActions, id: \.self) { action in
            Button(action.title) { perform(action) }
                .disabled(!canPerform(action))
        }
    }

    @MainActor
    func append(to menu: NSMenu) {
        menu.autoenablesItems = false
        for action in ExplorerAction.detailsSizeActions {
            let item = ActionMenuItem(title: action.title) { perform(action) }
            item.isEnabled = canPerform(action)
            menu.addItem(item)
        }
    }
}

private final class ActionMenuItem: NSMenuItem {
    private let perform: () -> Void

    init(title: String, perform: @escaping () -> Void) {
        self.perform = perform
        super.init(title: title, action: #selector(invoke(_:)), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError() }
    @objc private func invoke(_ sender: NSMenuItem) { perform() }
}

enum DetailsColumn: String {
    case name, containingFolder, modified, kind, size

    var identifier: NSUserInterfaceItemIdentifier { NSUserInterfaceItemIdentifier(rawValue) }

    var spec: (title: String, min: CGFloat, ideal: CGFloat, sort: EntryColumn?) {
        switch self {
        case .name: ("Name", 128, 220, .name)
        case .containingFolder: ("Containing Folder", 128, 180, nil)
        case .modified: ("Date Modified", 140, 152, .modified)
        case .kind: ("Type", 80, 144, .kind)
        case .size: ("Size", 64, 84, .size)
        }
    }

    init(sortColumn: EntryColumn) {
        switch sortColumn {
        case .name: self = .name
        case .modified: self = .modified
        case .kind: self = .kind
        case .size: self = .size
        }
    }
}

@MainActor
final class DetailsTableState {
    var columnWidths: [DetailsColumn: CGFloat] = [:]
    private var scrollOffsets: [BrowserSession.ID: (directory: URL, origin: CGPoint)] = [:]
    weak var tableView: DetailsTable.OutlineView?

    func saveScroll(_ origin: CGPoint, for sessionID: BrowserSession.ID, directory: URL) {
        scrollOffsets[sessionID] = (directory, origin)
    }

    func savedScroll(for sessionID: BrowserSession.ID, directory: URL) -> CGPoint? {
        guard let saved = scrollOffsets[sessionID], saved.directory == directory else { return nil }
        return saved.origin
    }

    func removeScroll(for sessionID: BrowserSession.ID) { scrollOffsets.removeValue(forKey: sessionID) }
    func setMarqueeActive(_ active: Bool) { tableView?.setMarqueeActive(active) }
    func clearHover() { tableView?.clearHover() }
}

struct DetailsTable: View {
    nonisolated static let compactColumnThreshold: CGFloat = 560
    static let hoverColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? .systemBlue.withAlphaComponent(0.20)
            : .systemBlue.withAlphaComponent(0.10)
    }

    let session: BrowserSession
    let size: DetailsSize
    let pendingCut: Set<URL>
    let state: DetailsTableState
    let focusRequest: UUID?
    let previewedSelection: URL?
    let mayTakeFocus: () -> Bool
    let focusChanged: (Bool) -> Void
    let contextActions: (Set<URL>, URL?) -> FileContextActions?
    let sizeActions: DetailsSizeMenuItems
    let activate: (FileEntry) -> Void

    var body: some View {
        let rows = session.rows
        let selection = session.selection
        let draft = session.renameDraft
        let isTypeSelectActive = session.isTypeSelectActive()
        Representable(
            owner: self,
            snapshot: Snapshot(
                sessionID: session.id,
                rows: rows,
                rowsRevision: session.rowsRevision,
                selection: selection,
                selectedURL: session.selectedEntry?.url,
                isTypeSelectActive: isTypeSelectActive,
                sort: session.sort,
                isSearching: session.search != nil,
                directory: session.directory,
                renameDraft: draft,
                isRenameEditing: draft?.isEditing ?? false,
                renameHasFailure: draft?.failure != nil,
                size: size,
                pendingCut: pendingCut,
                previewedSelection: previewedSelection
            )
        )
    }

    private struct Snapshot {
        let sessionID: BrowserSession.ID
        let rows: [FileEntry]
        let rowsRevision: UUID?
        let selection: Set<URL>
        let selectedURL: URL?
        let isTypeSelectActive: Bool
        let sort: EntrySort
        let isSearching: Bool
        let directory: URL?
        let renameDraft: BrowserSession.RenameDraft?
        let isRenameEditing: Bool
        let renameHasFailure: Bool
        let size: DetailsSize
        let pendingCut: Set<URL>
        let previewedSelection: URL?
    }

    @MainActor private static let abbreviatedDate: DateFormatter = {
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short; return f
    }()
    @MainActor private static let numericDate: DateFormatter = {
        let f = DateFormatter(); f.dateStyle = .short; f.timeStyle = .short; return f
    }()
    @MainActor private static let byteCount: ByteCountFormatter = {
        let f = ByteCountFormatter(); f.countStyle = .file; return f
    }()

    @MainActor
    fileprivate static func modifiedLabel(_ entry: FileEntry, compact: Bool) -> String {
        entry.modified.map { (compact ? numericDate : abbreviatedDate).string(from: $0) } ?? ""
    }

    @MainActor
    fileprivate static func sizeLabel(_ entry: FileEntry) -> String {
        entry.size.map { byteCount.string(fromByteCount: Int64($0)) } ?? ""
    }

    fileprivate static func containingFolderLabel(_ folder: URL, root: URL?) -> String {
        containingFolderLabel(folder, rootComponents: root?.pathComponents, rootName: root?.lastPathComponent ?? "")
    }

    private static func containingFolderLabel(_ folder: URL, rootComponents: [String]?, rootName: String) -> String {
        guard let rootComponents else { return folder.path }
        let folderComponents = folder.pathComponents
        guard folderComponents.starts(with: rootComponents) else { return folder.path }
        return ([rootName] + folderComponents.dropFirst(rootComponents.count)).joined(separator: " › ")
    }

    static func fitColumn(_ index: Int, in table: NSTableView, session: BrowserSession, size: DetailsSize, compact: Bool) {
        let column = table.tableColumns[index]
        guard let width = fittedColumnWidth(
            index,
            columnCount: table.numberOfColumns,
            rows: session.rows,
            isSearch: session.search != nil,
            root: session.directory,
            size: size,
            compact: compact
        ) else { return }
        column.width = min(column.maxWidth, max(column.minWidth, width))
    }

    static func fittedColumnWidth(
        _ index: Int,
        columnCount: Int,
        rows: [FileEntry],
        isSearch: Bool,
        root: URL?,
        size: DetailsSize,
        compact: Bool,
        measure: ((String) -> CGFloat)? = nil
    ) -> CGFloat? {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size.fontSize ?? NSFont.systemFontSize)
        ]
        let measureText = measure ?? { ($0 as NSString).size(withAttributes: attributes).width }
        var seenText: Set<String> = []
        var textWidth: CGFloat = 0

        func consider(_ text: String) {
            guard !text.isEmpty, seenText.insert(text).inserted else { return }
            textWidth = max(textWidth, measureText(text))
        }

        switch index {
        case 0:
            if isSearch {
                for entry in rows { consider(entry.name) }
            } else {
                for entry in rows where !entry.name.isEmpty {
                    textWidth = max(textWidth, measureText(entry.name))
                }
            }
        case 1 where isSearch:
            let rootComponents = root?.pathComponents
            let rootName = root?.lastPathComponent ?? ""
            var seenFolders: Set<URL> = []
            for entry in rows {
                let folder = entry.containingFolder
                guard seenFolders.insert(folder).inserted else { continue }
                consider(containingFolderLabel(folder, rootComponents: rootComponents, rootName: rootName))
            }
        case columnCount - 3:
            let style = Date.FormatStyle(date: compact ? .numeric : .abbreviated, time: .shortened)
            var seenMinutes: Set<Int64> = []
            for entry in rows {
                guard let modified = entry.modified else { continue }
                let minute = Int64(floor(modified.timeIntervalSinceReferenceDate / 60))
                guard seenMinutes.insert(minute).inserted else { continue }
                consider(modified.formatted(style))
            }
        case columnCount - 2:
            for entry in rows { consider(entry.kind) }
        case columnCount - 1:
            var seenSizes: Set<Int> = []
            for entry in rows {
                guard let fileSize = entry.size, seenSizes.insert(fileSize).inserted else { continue }
                consider(Int64(fileSize).formatted(.byteCount(style: .file)))
            }
        default:
            return nil
        }

        let iconWidth = index == 0 ? size.iconSize + 6 : 0
        return ceil(textWidth + iconWidth + 16)
    }

    private struct Representable: NSViewRepresentable {
        let owner: DetailsTable
        let snapshot: Snapshot

        func makeCoordinator() -> Coordinator { Coordinator(owner: owner, snapshot: snapshot) }
        func makeNSView(context: Context) -> ScrollView { context.coordinator.makeScrollView() }
        func updateNSView(_ view: ScrollView, context: Context) { context.coordinator.update(owner: owner, snapshot: snapshot) }
        static func dismantleNSView(_ view: ScrollView, coordinator: Coordinator) { coordinator.teardown() }
    }

    final class ScrollView: NSScrollView {
        var onLayout: (() -> Void)?
        override func layout() { super.layout(); onLayout?() }
    }

    final class HeaderView: NSTableHeaderView {
        var onDoubleClickDivider: ((Int) -> Void)?
        var onResizeColumn: ((Int) -> Void)?

        private func dividerColumn(at point: CGPoint) -> Int? {
            guard let tableView else { return nil }
            return tableView.tableColumns.indices.first { abs(point.x - headerRect(ofColumn: $0).maxX) <= 7 }
        }

        override func resetCursorRects() {
            super.resetCursorRects()
            guard let tableView else { return }
            for index in tableView.tableColumns.indices {
                let rect = headerRect(ofColumn: index)
                addCursorRect(CGRect(x: rect.maxX - 7, y: rect.minY, width: 14, height: rect.height), cursor: .columnResize)
            }
        }

        override func mouseDown(with event: NSEvent) {
            let origin = convert(event.locationInWindow, from: nil)
            if !event.modifierFlags.contains(.control), let tableView, let index = dividerColumn(at: origin) {
                if event.clickCount == 2 {
                    onDoubleClickDivider?(index)
                    return
                }
                let column = tableView.tableColumns[index]
                let startWidth = column.width
                let startX = event.locationInWindow.x
                guard let window else { return }
                while let next = window.nextEvent(
                    matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true
                ) {
                    if next.type == .leftMouseUp { break }
                    column.width = min(column.maxWidth, max(column.minWidth, startWidth + next.locationInWindow.x - startX))
                }
                onResizeColumn?(index)
                return
            }
            super.mouseDown(with: event)
        }
    }

    final class RowView: NSTableRowView {
        var isHovered = false { didSet { if oldValue != isHovered { updateAppearance() } } }
        var isMarqueePreview = false { didSet { if oldValue != isMarqueePreview { updateAppearance() } } }
        override var isSelected: Bool { didSet { if oldValue != isSelected { updateAppearance() } } }

        override func prepareForReuse() {
            super.prepareForReuse()
            isHovered = false
            isMarqueePreview = false
            updateAppearance()
        }

        func updateAppearance() {
            let preview = isMarqueePreview && isSelected
            let style: NSTableView.SelectionHighlightStyle = preview ? .none : .regular
            if selectionHighlightStyle != style { selectionHighlightStyle = style }
            let color: NSColor = (preview || (isHovered && !isSelected)) ? DetailsTable.hoverColor : .clear
            if backgroundColor != color { backgroundColor = color }
        }
    }

    final class OutlineView: NSOutlineView {
        var focusRequest: UUID?
        var mayTakeFocus: (() -> Bool)?
        var focusChanged: ((Bool) -> Void)?
        var onActivateSelected: (() -> Void)?
        var onContextMenu: ((NSEvent) -> NSMenu?)?
        var onTypeSelect: ((NSEvent) -> Bool)?
        private var appliedFocusRequest: UUID?
        private weak var hoveredRow: RowView?
        private var hoverArea: NSTrackingArea?
        private var hoverSuppressed = false
        private(set) var isMarqueeActive = false

        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); applyFocusRequest() }
        override func becomeFirstResponder() -> Bool { let ok = super.becomeFirstResponder(); if ok { publishFocus() }; return ok }
        override func resignFirstResponder() -> Bool { let ok = super.resignFirstResponder(); if ok { publishFocus() }; return ok }
        override func mouseEntered(with event: NSEvent) { updateHover() }
        override func mouseMoved(with event: NSEvent) { hoverSuppressed = false; updateHover() }
        override func mouseExited(with event: NSEvent) { clearHover() }
        override func menu(for event: NSEvent) -> NSMenu? { onContextMenu?(event) }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let hoverArea { removeTrackingArea(hoverArea) }
            let area = NSTrackingArea(
                rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved], owner: self
            )
            addTrackingArea(area)
            hoverArea = area
        }

        override func keyDown(with event: NSEvent) {
            let key = Int(event.keyCode)
            if key == kVK_UpArrow || key == kVK_DownArrow {
                hoverSuppressed = true
                clearHover()
                super.keyDown(with: event)
                return
            }
            if window?.attachedSheet == nil {
                if event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty,
                   key == kVK_Return || key == kVK_ANSI_KeypadEnter {
                    onActivateSelected?()
                    return
                }
                if onTypeSelect?(event) == true {
                    return
                }
            }
            super.keyDown(with: event)
        }

        func setMarqueeActive(_ active: Bool) {
            guard isMarqueeActive != active else { return }
            isMarqueeActive = active
            if active { clearHover() }
            enumerateAvailableRowViews { rowView, _ in (rowView as? RowView)?.isMarqueePreview = active }
            if !active { updateHover() }
        }

        func clearHover() {
            hoveredRow?.isHovered = false
            hoveredRow = nil
        }

        func updateHover() {
            guard let window, window.isKeyWindow, window.attachedSheet == nil,
                  !isHiddenOrHasHiddenAncestor, !hoverSuppressed, !isMarqueeActive else { return clearHover() }
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            guard visibleRect.contains(point) else { return clearHover() }
            let index = row(at: point)
            guard index >= 0, !isRowSelected(index),
                  let rowView = rowView(atRow: index, makeIfNecessary: false) as? RowView else { return clearHover() }
            if hoveredRow !== rowView { hoveredRow?.isHovered = false; hoveredRow = rowView }
            rowView.isHovered = true
        }

        func applyFocusRequest() {
            guard let focusRequest, appliedFocusRequest != focusRequest, let window else { return }
            appliedFocusRequest = focusRequest
            Task { @MainActor [weak self, weak window] in
                guard let self, let window, self.window === window,
                      self.focusRequest == focusRequest, window.attachedSheet == nil, mayTakeFocus?() == true else { return }
                if window.firstResponder === self { focusChanged?(true) } else { window.makeFirstResponder(self) }
            }
        }

        private func publishFocus() {
            Task { @MainActor [weak self] in
                guard let self else { return }
                focusChanged?(window?.firstResponder === self)
            }
        }
    }

    @MainActor
    private final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        private enum PendingScroll { case top, origin(CGPoint) }

        private var owner: DetailsTable
        private var snapshot: Snapshot
        private var applied: Snapshot?
        private weak var scrollView: ScrollView?
        private weak var tableView: OutlineView?
        private var lastSyncedSelection: Set<URL>?
        private var usesCompactColumns = false
        private var isSyncingSelection = false
        private var isSyncingSort = false
        private var isConfiguringColumns = false
        private var lastLayoutWidth: CGFloat = 0
        private var pendingScroll: PendingScroll?
        private var rowNumbers: [NSNumber] = []

        init(owner: DetailsTable, snapshot: Snapshot) {
            self.owner = owner
            self.snapshot = snapshot
        }

        private func ensureRowNumbers(_ count: Int) {
            if rowNumbers.count < count {
                rowNumbers.reserveCapacity(count)
                for idx in rowNumbers.count..<count {
                    rowNumbers.append(NSNumber(value: idx))
                }
            }
        }

        func makeScrollView() -> ScrollView {
            let table = OutlineView()
            table.style = .inset
            table.usesAlternatingRowBackgroundColors = false
            table.backgroundColor = .clear
            table.gridStyleMask = []
            table.columnAutoresizingStyle = .noColumnAutoresizing
            table.allowsColumnReordering = false
            table.allowsColumnResizing = true
            table.allowsColumnSelection = false
            table.allowsMultipleSelection = true
            table.allowsEmptySelection = true
            table.allowsTypeSelect = false
            table.usesAutomaticRowHeights = false
            table.indentationPerLevel = 0
            table.outlineTableColumn = nil
            table.autoresizingMask = [.width, .height]
            table.intercellSpacing = NSSize(width: 8, height: 0)
            table.rowHeight = snapshot.size.rowHeight
            table.dataSource = self
            table.delegate = self
            table.target = self
            table.doubleAction = #selector(handleDoubleClick)
            table.setAccessibilityLabel("Folder contents")
            table.setAccessibilityIdentifier("folder-contents")

            let header = HeaderView()
            header.onDoubleClickDivider = { [weak self] index in self?.fitColumn(at: index) }
            header.onResizeColumn = { [weak self] index in
                guard let self, let table = self.tableView, table.tableColumns.indices.contains(index) else { return }
                self.saveColumnWidth(table.tableColumns[index])
            }
            table.headerView = header
            table.onActivateSelected = { [weak self] in
                guard let self, let entry = self.owner.session.listing.singleEntry(in: self.owner.session.selection) else { return }
                self.owner.activate(entry)
            }
            table.onContextMenu = { [weak self] event in self?.buildContextMenu(for: event) }
            table.onTypeSelect = { [weak self] event in
                guard let self, let table = self.tableView,
                      let window = table.window, window.isKeyWindow,
                      !(window.firstResponder is NSTextView),
                      self.owner.session.renameDraft == nil,
                      let chars = event.typeSelectCharacters(acceptingSpace: self.owner.session.isTypeSelectActive()) else { return false }
                if let url = self.owner.session.typeSelect(chars), let index = self.owner.session.listing.index(of: url) {
                    table.scrollRowToVisible(index)
                }
                return true
            }

            let scroll = ScrollView()
            scroll.hasVerticalScroller = true
            scroll.hasHorizontalScroller = true
            scroll.autohidesScrollers = true
            scroll.drawsBackground = false
            scroll.documentView = table
            scroll.contentView.postsBoundsChangedNotifications = true
            scroll.onLayout = { [weak self] in self?.scrollViewDidLayout() }

            NotificationCenter.default.addObserver(
                self, selector: #selector(clipBoundsChanged),
                name: NSView.boundsDidChangeNotification, object: scroll.contentView
            )

            self.scrollView = scroll
            self.tableView = table
            for id in [DetailsColumn.name, .modified, .kind, .size] { table.addTableColumn(makeColumn(id)) }
            update(owner: owner, snapshot: snapshot)
            return scroll
        }

        func update(owner: DetailsTable, snapshot next: Snapshot) {
            let previous = applied
            if let previous, !previous.isSearching, let prevDir = previous.directory, pendingScroll == nil,
               next.sessionID != previous.sessionID || next.isSearching != previous.isSearching {
                saveCurrentScroll(for: previous.sessionID, directory: prevDir)
            }

            self.owner = owner
            self.snapshot = next
            ensureRowNumbers(next.rows.count)
            guard let table = tableView else { return }
            owner.state.tableView = table

            let searchChanged = previous?.isSearching != next.isSearching
            let sessionChanged = previous?.sessionID != next.sessionID
            let sizeChanged = previous.map { $0.size != next.size } ?? false
            if searchChanged { syncSearchColumn(in: table, isSearching: next.isSearching) }
            if previous?.sort != next.sort || searchChanged {
                isSyncingSort = true
                table.sortDescriptors = [NSSortDescriptor(key: DetailsColumn(sortColumn: next.sort.column).rawValue, ascending: next.sort.order == .forward)]
                isSyncingSort = false
            }
            if sizeChanged { table.rowHeight = next.size.rowHeight }

            let needsReload = sessionChanged || searchChanged || previous?.rowsRevision != next.rowsRevision || sizeChanged

            if needsReload {
                if !sizeChanged || sessionChanged || searchChanged {
                    if !next.isSearching, let dir = next.directory {
                        if previous == nil || sessionChanged || previous?.isSearching == true {
                            pendingScroll = owner.state.savedScroll(for: next.sessionID, directory: dir).map { .origin($0) } ?? .top
                        } else if previous?.directory != dir {
                            pendingScroll = .top
                        }
                    } else if next.isSearching && previous?.isSearching != true {
                        pendingScroll = .top
                    }
                }
                isSyncingSelection = true
                table.reloadData()
                isSyncingSelection = false
                if sizeChanged { table.tile() }
                lastSyncedSelection = nil
            } else {
                if let previous, previous.pendingCut != next.pendingCut {
                    let changed = previous.pendingCut.symmetricDifference(next.pendingCut)
                    var updated = false
                    for row in visibleRange(in: table) {
                        let url = next.rows[row].url
                        guard changed.contains(url) else { continue }
                        updated = true
                        if let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? NameCellView {
                            cell.setCut(next.pendingCut.contains(url))
                        }
                    }
                    if updated { updateVisibleMetadataAlphas(in: table) }
                }
                if previous?.renameDraft?.source != next.renameDraft?.source {
                    if let source = next.renameDraft?.source, let row = index(of: source) {
                        table.scrollRowToVisible(row)
                        table.scrollColumnToVisible(0)
                    }
                    let indices = IndexSet([previous?.renameDraft?.source, next.renameDraft?.source].compactMap { $0.flatMap(index(of:)) })
                    if !indices.isEmpty { table.reloadData(forRowIndexes: indices, columnIndexes: IndexSet(integer: 0)) }
                } else if previous?.isRenameEditing != next.isRenameEditing || previous?.renameHasFailure != next.renameHasFailure,
                          let source = next.renameDraft?.source, let row = index(of: source),
                          let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? NameCellView {
                    cell.setRenameEditable(next.isRenameEditing)
                    if previous?.renameHasFailure == true, !next.renameHasFailure, next.isRenameEditing {
                        cell.focusRenameEditorIfNeeded()
                    }
                }
            }

            if next.selection != lastSyncedSelection { syncSelection(next.selection, in: table) }
            if needsReload, let source = next.renameDraft?.source, source != previous?.renameDraft?.source, let row = index(of: source) {
                pendingScroll = nil
                table.tile()
                table.layoutSubtreeIfNeeded()
                table.scrollRowToVisible(row)
                table.scrollColumnToVisible(0)
            }
            if let url = next.previewedSelection, url != previous?.previewedSelection,
               next.selection.contains(url), let row = index(of: url) {
                table.scrollRowToVisible(row)
            }
            if next.isTypeSelectActive, let url = next.selectedURL, url != previous?.selectedURL,
               let row = index(of: url) {
                table.scrollRowToVisible(row)
            }

            applied = next
            table.focusRequest = owner.focusRequest
            table.mayTakeFocus = owner.mayTakeFocus
            table.focusChanged = owner.focusChanged
            table.applyFocusRequest()
            applyPendingScrollIfReady()
        }

        func teardown() {
            if let table = tableView, owner.state.tableView === table {
                owner.state.tableView = nil
            }
            if let applied, !applied.isSearching, let dir = applied.directory, pendingScroll == nil {
                saveCurrentScroll(for: applied.sessionID, directory: dir)
            }
            NotificationCenter.default.removeObserver(self)
        }

        private func makeColumn(_ id: DetailsColumn) -> NSTableColumn {
            let spec = id.spec
            let col = NSTableColumn(identifier: id.identifier)
            col.title = spec.title
            col.minWidth = spec.min
            col.maxWidth = 10_000
            col.width = owner.state.columnWidths[id] ?? spec.ideal
            col.resizingMask = .userResizingMask
            if spec.sort != nil { col.sortDescriptorPrototype = NSSortDescriptor(key: id.rawValue, ascending: true) }
            return col
        }

        private func syncSearchColumn(in table: OutlineView, isSearching: Bool) {
            let wasConfiguring = isConfiguringColumns
            isConfiguringColumns = true
            defer { isConfiguringColumns = wasConfiguring }
            let existing = table.tableColumns.first { $0.identifier == DetailsColumn.containingFolder.identifier }
            if isSearching, existing == nil {
                table.addTableColumn(makeColumn(.containingFolder))
                table.moveColumn(table.numberOfColumns - 1, toColumn: 1)
            } else if !isSearching, let col = existing {
                table.removeTableColumn(col)
            }
            if let width = scrollView?.contentSize.width, width > 0 {
                layoutColumns(for: width, in: table)
            }
        }

        private func syncSelection(_ selection: Set<URL>, in table: OutlineView) {
            isSyncingSelection = true
            defer { isSyncingSelection = false }
            let indices: IndexSet
            if selection.isEmpty {
                indices = IndexSet()
            } else if selection.count == snapshot.rows.count {
                indices = IndexSet(integersIn: 0..<snapshot.rows.count)
            } else if selection.count == 1, let url = selection.first, let row = index(of: url) {
                indices = IndexSet(integer: row)
            } else {
                var set = IndexSet()
                for (row, entry) in snapshot.rows.enumerated() where selection.contains(entry.url) { set.insert(row) }
                indices = set
            }
            table.selectRowIndexes(indices, byExtendingSelection: false)
            lastSyncedSelection = selection
            updateVisibleMetadataAlphas(in: table)
            table.updateHover()
        }

        private func index(of url: URL) -> Int? {
            if let table = tableView {
                let current = table.selectedRow
                for row in [current, current + 1, current - 1] where snapshot.rows.indices.contains(row) {
                    if snapshot.rows[row].url == url { return row }
                }
            }
            return snapshot.rows.firstIndex { $0.url == url }
        }

        private func visibleRange(in table: OutlineView) -> Range<Int> {
            let visible = table.rows(in: table.visibleRect)
            guard visible.length > 0 else { return 0..<0 }
            return visible.location..<min(NSMaxRange(visible), snapshot.rows.count)
        }

        private func updateVisibleMetadataAlphas(in table: OutlineView) {
            for row in visibleRange(in: table) {
                let alpha = metadataAlpha(for: snapshot.rows[row], selected: table.isRowSelected(row))
                for col in 1..<table.numberOfColumns {
                    table.view(atColumn: col, row: row, makeIfNecessary: false)?.alphaValue = alpha
                }
            }
        }

        private func scrollViewDidLayout() {
            guard let scroll = scrollView, let table = tableView else { return }
            let contentWidth = scroll.contentSize.width
            if contentWidth > 0, abs(contentWidth - lastLayoutWidth) > 0.5 {
                lastLayoutWidth = contentWidth
                layoutColumns(for: contentWidth, in: table)
            }
            let compact = scroll.bounds.width < DetailsTable.compactColumnThreshold
            if compact != usesCompactColumns {
                usesCompactColumns = compact
                if let col = table.tableColumns.firstIndex(where: { $0.identifier == DetailsColumn.modified.identifier }) {
                    let range = visibleRange(in: table)
                    if !range.isEmpty { table.reloadData(forRowIndexes: IndexSet(integersIn: range), columnIndexes: IndexSet(integer: col)) }
                }
            }
            applyPendingScrollIfReady()
        }

        private func layoutColumns(for contentWidth: CGFloat, in table: OutlineView) {
            let manual = owner.state.columnWidths
            var fixedWidth: CGFloat = 0
            var autoColumns: [(column: NSTableColumn, id: DetailsColumn)] = []
            for column in table.tableColumns {
                guard let id = DetailsColumn(rawValue: column.identifier.rawValue) else { continue }
                if let width = manual[id] {
                    fixedWidth += width
                } else {
                    autoColumns.append((column, id))
                }
            }
            guard !autoColumns.isEmpty else { return }

            let chrome = table.intercellSpacing.width * CGFloat(table.tableColumns.count) + 20
            let available = contentWidth - fixedWidth - chrome
            let totalMin = autoColumns.reduce(CGFloat.zero) { $0 + $1.id.spec.min }
            let totalIdeal = autoColumns.reduce(CGFloat.zero) { $0 + $1.id.spec.ideal }

            let wasConfiguring = isConfiguringColumns
            isConfiguringColumns = true
            defer { isConfiguringColumns = wasConfiguring }
            for (column, id) in autoColumns {
                let spec = id.spec
                let target: CGFloat
                if available >= totalIdeal {
                    target = id == .name ? spec.ideal + floor(available - totalIdeal) : spec.ideal
                } else if available <= totalMin || totalIdeal <= totalMin {
                    target = spec.min
                } else {
                    let fraction = (available - totalMin) / (totalIdeal - totalMin)
                    target = floor(spec.min + (spec.ideal - spec.min) * fraction)
                }
                if abs(column.width - target) > 0.5 {
                    column.width = target
                }
            }
        }

        private func applyPendingScrollIfReady() {
            guard let pendingScroll, let scroll = scrollView, let table = tableView, scroll.contentSize.height > 0 else { return }
            let clip = scroll.contentView
            let target: CGPoint = switch pendingScroll {
            case .top: CGPoint(x: -clip.contentInsets.left, y: -clip.contentInsets.top)
            case let .origin(point): point
            }
            self.pendingScroll = nil
            table.tile()
            table.layoutSubtreeIfNeeded()
            clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: target, size: clip.bounds.size)).origin)
            scroll.reflectScrolledClipView(clip)
            table.updateHover()
        }

        private func saveCurrentScroll(for sessionID: BrowserSession.ID, directory: URL) {
            guard !owner.session.isClosed, let scroll = scrollView, let table = tableView,
                  scroll.window != nil, scroll.contentSize.height > 0, table.bounds.height > 0 else { return }
            owner.state.saveScroll(scroll.contentView.bounds.origin, for: sessionID, directory: directory)
        }

        @objc private func clipBoundsChanged() {
            tableView?.updateHover()
            guard pendingScroll == nil, !snapshot.isSearching, let dir = snapshot.directory else { return }
            saveCurrentScroll(for: snapshot.sessionID, directory: dir)
        }

        private func saveColumnWidth(_ column: NSTableColumn) {
            if let id = DetailsColumn(rawValue: column.identifier.rawValue), column.width >= id.spec.min {
                owner.state.columnWidths[id] = column.width
            }
        }

        private func fitColumn(at index: Int) {
            guard let table = tableView, table.tableColumns.indices.contains(index) else { return }
            DetailsTable.fitColumn(index, in: table, session: owner.session, size: snapshot.size, compact: usesCompactColumns)
            saveColumnWidth(table.tableColumns[index])
        }

        @objc private func handleDoubleClick() {
            guard let table = tableView, snapshot.rows.indices.contains(table.clickedRow) else { return }
            owner.activate(snapshot.rows[table.clickedRow])
        }

        private func buildContextMenu(for event: NSEvent) -> NSMenu? {
            guard let table = tableView, let window = table.window, window.attachedSheet == nil,
                  !table.isHiddenOrHasHiddenAncestor, snapshot.renameDraft == nil else { return nil }
            let clickedIndex = table.row(at: table.convert(event.locationInWindow, from: nil))
            let actions: FileContextActions?
            if snapshot.rows.indices.contains(clickedIndex) {
                let clicked = snapshot.rows[clickedIndex].url
                let urls: Set<URL> = owner.session.selection.contains(clicked) ? owner.session.selection : [clicked]
                actions = owner.contextActions(urls, clicked)
            } else {
                actions = owner.contextActions([], nil)
            }
            let menu = actions?.menu ?? NSMenu()
            if actions != nil { menu.addItem(.separator()) }
            owner.sizeActions.append(to: menu)
            return menu
        }

        private func metadataAlpha(for entry: FileEntry, selected: Bool) -> CGFloat {
            let base: CGFloat = snapshot.pendingCut.contains(entry.url) ? 0.5 : 1
            return selected ? base : min(0.72, base)
        }

        private func reuseView<T: NSView>(_ type: T.Type, id: NSUserInterfaceItemIdentifier, in table: NSTableView) -> T {
            if let existing = table.makeView(withIdentifier: id, owner: self) as? T { return existing }
            let view = T()
            view.identifier = id
            return view
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            item == nil ? snapshot.rows.count : 0
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            rowNumbers[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            false
        }

        func outlineView(_ outlineView: NSOutlineView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !isSyncingSort, let descriptor = outlineView.sortDescriptors.first,
                  let key = descriptor.key, let column = DetailsColumn(rawValue: key)?.spec.sort else { return }
            owner.session.applySort(EntrySort(column: column, order: descriptor.ascending ? .forward : .reverse))
        }

        func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
            let rowView = reuseView(RowView.self, id: NSUserInterfaceItemIdentifier("details-row"), in: outlineView)
            rowView.isMarqueePreview = (outlineView as? OutlineView)?.isMarqueeActive ?? false
            return rowView
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let tableColumn, let num = item as? NSNumber else { return nil }
            let row = num.intValue
            guard snapshot.rows.indices.contains(row),
                  let columnID = DetailsColumn(rawValue: tableColumn.identifier.rawValue) else { return nil }
            let entry = snapshot.rows[row]

            if columnID == .name {
                let cell = reuseView(NameCellView.self, id: columnID.identifier, in: outlineView)
                let draft = snapshot.renameDraft?.source == entry.url ? snapshot.renameDraft : nil
                cell.configure(
                    entry: entry, size: snapshot.size, isCut: snapshot.pendingCut.contains(entry.url),
                    renameDraft: draft, isRenameEditing: snapshot.isRenameEditing,
                    submitRename: { [weak session = owner.session] draft in session?.submitRename(draft) },
                    cancelRename: { [weak session = owner.session] in session?.cancelRename() }
                )
                return cell
            }

            let cell = reuseView(TextCellView.self, id: columnID.identifier, in: outlineView)
            switch columnID {
            case .containingFolder:
                let folder = entry.containingFolder
                cell.configure(
                    text: DetailsTable.containingFolderLabel(folder, root: snapshot.directory), font: snapshot.size.nsFont,
                    alignment: .left, lineBreakMode: .byTruncatingHead, toolTip: folder.path,
                    accessibilityLabel: folder.path, accessibilityIdentifier: "search-containing-folder"
                )
            case .modified:
                cell.configure(text: DetailsTable.modifiedLabel(entry, compact: usesCompactColumns), font: snapshot.size.nsFont)
            case .kind:
                cell.configure(text: entry.kind, font: snapshot.size.nsFont, toolTip: entry.kind)
            case .size:
                cell.configure(text: DetailsTable.sizeLabel(entry), font: snapshot.size.nsFont, alignment: .right)
            case .name:
                break
            }
            cell.alphaValue = metadataAlpha(for: entry, selected: outlineView.isRowSelected(row))
            return cell
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncingSelection, let table = tableView else { return }
            let selected = Set(table.selectedRowIndexes.compactMap { snapshot.rows.indices.contains($0) ? snapshot.rows[$0].url : nil })
            lastSyncedSelection = selected
            owner.session.selection = selected
            updateVisibleMetadataAlphas(in: table)
            table.updateHover()
        }

        func outlineViewColumnDidResize(_ notification: Notification) {
            guard !isConfiguringColumns,
                  let column = notification.userInfo?["NSTableColumn"] as? NSTableColumn else { return }
            saveColumnWidth(column)
        }
    }
}

private final class NameTextField: NSTextField {
    var isPendingMove = false {
        didSet {
            if oldValue != isPendingMove { NSAccessibility.post(element: self, notification: .valueChanged) }
        }
    }
    override func accessibilityLabel() -> String? { stringValue }
    override func accessibilityValue() -> String? { isPendingMove ? "Pending move" : "" }
}

private final class NameCellView: NSTableCellView {
    private let iconView = NSImageView()
    private let nameField = NameTextField(labelWithString: "")
    private let iconWidth: NSLayoutConstraint
    private let iconHeight: NSLayoutConstraint
    private var renameField: RenameField.Field?
    private var renameCoordinator: RenameField.Coordinator?
    private var renameDraftID: ObjectIdentifier?
    private var iconTask: Task<Void, Never>?
    private var iconKey: String?

    override init(frame frameRect: NSRect) {
        iconWidth = iconView.widthAnchor.constraint(equalToConstant: 16)
        iconHeight = iconView.heightAnchor.constraint(equalToConstant: 16)
        super.init(frame: frameRect)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.setAccessibilityElement(false)
        nameField.translatesAutoresizingMaskIntoConstraints = false
        nameField.lineBreakMode = .byTruncatingTail
        nameField.maximumNumberOfLines = 1
        nameField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(iconView)
        addSubview(nameField)
        imageView = iconView
        textField = nameField
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconWidth, iconHeight,
            nameField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            nameField.trailingAnchor.constraint(equalTo: trailingAnchor),
            nameField.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    override func prepareForReuse() {
        super.prepareForReuse()
        iconTask?.cancel()
        iconTask = nil
        iconKey = nil
        clearRenameEditor()
    }

    func configure(
        entry: FileEntry, size: DetailsSize, isCut: Bool, renameDraft: BrowserSession.RenameDraft?,
        isRenameEditing: Bool, submitRename: @escaping (BrowserSession.RenameDraft) -> Void, cancelRename: @escaping () -> Void
    ) {
        if iconWidth.constant != size.iconSize {
            iconWidth.constant = size.iconSize
            iconHeight.constant = size.iconSize
        }
        loadIcon(for: entry)
        if let draft = renameDraft {
            alphaValue = 1
            nameField.isHidden = true
            let draftID = ObjectIdentifier(draft)
            if renameDraftID != draftID {
                clearRenameEditor()
                let coordinator = RenameField.Coordinator(draft: draft, submit: { submitRename(draft) }, cancel: cancelRename)
                let field = RenameField.makeField(draft: draft, fontSize: size.fontSize, delegate: coordinator)
                field.translatesAutoresizingMaskIntoConstraints = false
                addSubview(field)
                NSLayoutConstraint.activate([
                    field.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 5),
                    field.trailingAnchor.constraint(equalTo: trailingAnchor),
                    field.centerYAnchor.constraint(equalTo: centerYAnchor),
                    field.heightAnchor.constraint(equalToConstant: max(20, size.iconSize + 2))
                ])
                renameField = field
                renameCoordinator = coordinator
                renameDraftID = draftID
            }
            setRenameEditable(isRenameEditing)
        } else {
            clearRenameEditor()
            nameField.isHidden = false
            nameField.stringValue = entry.name
            nameField.font = size.nsFont
            nameField.toolTip = entry.name
            nameField.isPendingMove = isCut
            nameField.setAccessibilityIdentifier(entry.name)
            alphaValue = isCut ? 0.5 : 1
        }
    }

    func setCut(_ isCut: Bool) {
        guard renameField == nil else { return }
        nameField.isPendingMove = isCut
        alphaValue = isCut ? 0.5 : 1
    }

    func setRenameEditable(_ editable: Bool) {
        if let editor = renameField?.currentEditor() as? NSTextView { editor.isEditable = editable }
    }

    func focusRenameEditorIfNeeded() {
        renameField?.focusIfNeeded()
    }

    private func clearRenameEditor() {
        renameField?.removeFromSuperview()
        renameField = nil
        renameCoordinator = nil
        renameDraftID = nil
    }

    private func loadIcon(for entry: FileEntry) {
        let cached = FileEntryIcon.cachedNativeIcon(for: entry)
        if let image = cached.image {
            iconTask?.cancel()
            iconTask = nil
            iconKey = cached.key
            iconView.image = image
            return
        }
        if iconKey == cached.key, iconTask != nil { return }
        iconTask?.cancel()
        iconKey = cached.key
        iconView.image = FileEntryIcon.fallbackIcon(for: entry)
        let key = cached.key
        iconTask = Task { @MainActor [weak self] in
            let icon = await FileEntryIcon.loadNativeIcon(for: entry, key: key)
            guard !Task.isCancelled, let self, self.iconKey == key else { return }
            self.iconView.image = icon
            self.iconTask = nil
        }
    }
}

private final class TextCellView: NSTableCellView {
    private let label = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.maximumNumberOfLines = 1
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(label)
        textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func configure(
        text: String, font: NSFont, alignment: NSTextAlignment = .left, lineBreakMode: NSLineBreakMode = .byTruncatingTail,
        toolTip: String? = nil, accessibilityLabel: String? = nil, accessibilityIdentifier: String? = nil
    ) {
        label.stringValue = text
        label.font = font
        label.alignment = alignment
        label.lineBreakMode = lineBreakMode
        label.toolTip = toolTip
        label.setAccessibilityLabel(accessibilityLabel)
        label.setAccessibilityIdentifier(accessibilityIdentifier)
    }
}

struct RenameField: NSViewRepresentable {
    let draft: BrowserSession.RenameDraft
    var fontSize: CGFloat?
    var isEditing: Bool
    var hasFailure: Bool
    let submit: () -> Void
    let cancel: () -> Void

    @MainActor
    static func makeField(draft: BrowserSession.RenameDraft, fontSize: CGFloat?, delegate: NSTextFieldDelegate) -> Field {
        let field = Field()
        field.stringValue = draft.text
        field.initialSelection = draft.initialSelection
        field.delegate = delegate
        field.controlSize = .small
        field.font = .systemFont(ofSize: fontSize ?? NSFont.smallSystemFontSize)
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = true
        field.bezelStyle = .squareBezel
        field.cell?.usesSingleLineMode = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel("Rename")
        field.setAccessibilityIdentifier("rename-editor")
        return field
    }

    func makeCoordinator() -> Coordinator { Coordinator(draft: draft, submit: submit, cancel: cancel) }
    func makeNSView(context: Context) -> Field { Self.makeField(draft: draft, fontSize: fontSize, delegate: context.coordinator) }

    func updateNSView(_ field: Field, context: Context) {
        if let editor = field.currentEditor() as? NSTextView { editor.isEditable = isEditing }
        if context.coordinator.hadFailure, !hasFailure, isEditing {
            field.focusIfNeeded()
        }
        context.coordinator.hadFailure = hasFailure
    }

    final class Field: NSTextField {
        var initialSelection: NSRange?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            Task { @MainActor [weak self, weak window] in
                guard let self, let window, self.window === window, let initialSelection,
                      window.makeFirstResponder(self), let editor = currentEditor() as? NSTextView else { return }
                let length = min(initialSelection.length, editor.string.utf16.count)
                editor.setSelectedRange(NSRange(location: initialSelection.location, length: length))
                self.initialSelection = nil
            }
        }

        func focusIfNeeded() {
            guard let window else { return }
            Task { @MainActor [weak self, weak window] in
                guard let self, let window, self.window === window, window.attachedSheet == nil else { return }
                if let editor = currentEditor(), window.firstResponder === editor { return }
                window.makeFirstResponder(self)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        let draft: BrowserSession.RenameDraft
        let submit: () -> Void
        let cancel: () -> Void
        var hadFailure = false

        init(draft: BrowserSession.RenameDraft, submit: @escaping () -> Void, cancel: @escaping () -> Void) {
            self.draft = draft
            self.submit = submit
            self.cancel = cancel
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { draft.edit(field.stringValue) }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard draft.isEditing, draft.failure == nil, draft.commitsOnFocusLoss else { return }
            if let field = notification.object as? NSTextField { draft.edit(field.stringValue) }
            submit()
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline(_:)):
                draft.edit(textView.string)
                submit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                if draft.isEditing { cancel() }
                return true
            default:
                return false
            }
        }
    }
}
