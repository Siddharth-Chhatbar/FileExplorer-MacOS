import AppKit
import Carbon.HIToolbox
import SwiftUI

struct FileTileFrames: PreferenceKey {
    struct Tile {
        let anchor: Anchor<CGRect>
        let isFolder: Bool
    }

    static let defaultValue: [URL: Tile] = [:]

    static func reduce(value: inout [URL: Tile], nextValue: () -> [URL: Tile]) {
        value.merge(nextValue(), uniquingKeysWith: { _, tile in tile })
    }
}

struct FileItemFrame {
    let url: URL
    let rect: CGRect
    let isFolder: Bool
}

struct FileDragSources {
    private let urls: [URL]
    private var paths: Set<String> = []
    private var indicesByParent: [String: IndexSet] = [:]
    private var lastHover: (folder: URL, sources: [URL])?

    init(_ urls: [URL]) {
        self.urls = urls
        for (index, url) in urls.enumerated() {
            paths.insert(url.standardizedFileURL.path)
            let parent = url.deletingLastPathComponent().standardizedFileURL.path
            indicesByParent[parent, default: IndexSet()].insert(index)
        }
    }

    mutating func hover(over folder: URL) -> [URL] {
        if let lastHover, lastHover.folder == folder { return lastHover.sources }
        let sources = eligible(for: folder)
        lastHover = (folder, sources)
        return sources
    }

    func eligible(for folder: URL) -> [URL] {
        let path = folder.standardizedFileURL.path
        guard !paths.contains(path) else { return [] }
        guard let excluded = indicesByParent[path] else { return urls }
        guard excluded.count < urls.count else { return [] }
        return urls.indices.compactMap { excluded.contains($0) ? nil : urls[$0] }
    }

    mutating func end() {
        self = FileDragSources([])
    }
}

extension EnvironmentValues {
    @Entry var filePaneExclusion = CGRect.null
}

struct FilePaneDrag: NSViewRepresentable {
    struct Grid {
        let frames: [FileItemFrame]
        let click: (URL, NSEvent.ModifierFlags, Int) -> Void
        let menu: (Set<URL>, URL?) -> NSMenu?
    }

    @Environment(\.filePaneExclusion) private var exclusion
    let session: BrowserSession
    var grid: Grid?
    var detailsSize: DetailsSize = .standard
    let takeFocus: () -> Void

    func makeNSView(context: Context) -> Surface { Surface() }

    func updateNSView(_ view: Surface, context: Context) {
        view.detailsSize = detailsSize
        view.exclusion = exclusion
        view.configure(session: session, grid: grid, takeFocus: takeFocus)
    }

    static func dismantleNSView(_ view: Surface, coordinator: ()) {
        view.stopMonitoring()
    }

    final class Surface: NSView, NSDraggingSource {
        var exclusion = CGRect.null
        private enum Gesture {
            case resize(NSTableColumn, originX: CGFloat, width: CGFloat)
            case item(origin: CGPoint, url: URL, selection: Set<URL>, modifiers: NSEvent.ModifierFlags)
            case empty(origin: CGPoint, selection: Set<URL>, modifiers: NSEvent.ModifierFlags)
        }

        private static weak var dragSource: Surface?
        private weak var activeDraggingSession: NSDraggingSession?
        private var drag = FileDragSources([])
        private var dragOrigin: (session: BrowserSession, scope: UUID)?
        private var session: BrowserSession?
        private weak var observedSession: BrowserSession?
        private var rowObservation = UUID()
        private var scope: UUID?
        private var grid: Grid?
        private var takeFocus: (() -> Void)?
        private weak var table: NSTableView?
        private weak var observedClip: NSClipView?
        private weak var hoveredRow: NSTableRowView?
        private var hoverArea: NSTrackingArea?
        private var hoverSuppressed = false
        var detailsSize: DetailsSize = .standard
        private var monitor: Any?
        private var gesture: Gesture?
        private var forwardedMouseDown: NSEvent?
        private var marquee: CGRect? {
            didSet {
                if (oldValue == nil) != (marquee == nil), grid == nil { updateRows() }
            }
        }
        private var dropHighlight: CGRect?
        private static let selectionModifiers: NSEvent.ModifierFlags = [.shift, .command, .option, .control]

        nonisolated override var isFlipped: Bool { true }

        init() {
            super.init(frame: .zero)
            registerForDraggedTypes([.fileURL])
        }

        required init?(coder: NSCoder) { nil }

        func configure(session: BrowserSession, grid: Grid?, takeFocus: @escaping () -> Void) {
            if scope != session.itemScope {
                gesture = nil
                marquee = nil
                dropHighlight = nil
                needsDisplay = true
                scope = session.itemScope
            }
            self.session = session
            self.grid = grid
            self.takeFocus = takeFocus
            syncRowObservation()
            if grid == nil { needsLayout = true }
        }

        private func syncRowObservation() {
            guard grid == nil, window != nil, let session else {
                observedSession = nil
                rowObservation = UUID()
                return
            }
            guard observedSession !== session else { return }
            observedSession = session
            let token = UUID()
            rowObservation = token
            observeRows(in: session, token: token)
        }

        private func observeRows(in session: BrowserSession, token: UUID) {
            withObservationTracking {
                _ = session.rows
                _ = session.search != nil
            } onChange: { [weak self, weak session] in
                DispatchQueue.main.async {
                    guard let self, let session, self.window != nil, self.grid == nil,
                          self.rowObservation == token else { return }
                    self.needsLayout = true
                    self.updateRows()
                    self.observeRows(in: session, token: token)
                }
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let hoverArea {
                removeTrackingArea(hoverArea)
                self.hoverArea = nil
            }
            guard grid == nil else { return }
            let area = NSTrackingArea(
                rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved], owner: self
            )
            addTrackingArea(area)
            hoverArea = area
        }

        override func layout() {
            super.layout()
            guard grid == nil, let table = detailsTable, let clip = table.enclosingScrollView?.contentView else { return }
            if observedClip !== clip {
                stopObservingRows()
                observedClip = clip
                clip.postsBoundsChangedNotifications = true
                table.postsFrameChangedNotifications = true
                let center = NotificationCenter.default
                center.addObserver(self, selector: #selector(updateViewport), name: NSView.boundsDidChangeNotification, object: clip)
                center.addObserver(self, selector: #selector(updateRows), name: NSView.frameDidChangeNotification, object: table)
                center.addObserver(self, selector: #selector(updateDividers), name: NSTableView.columnDidResizeNotification, object: table)
                center.addObserver(self, selector: #selector(selectionChanged), name: NSTableView.selectionDidChangeNotification, object: table)
            }
            updateViewport()
        }

        @objc private func updateViewport() {
            updateDividers()
            updateRows()
        }

        @objc private func selectionChanged() {
            needsLayout = true
        }

        @objc private func updateDividers() {
            window?.invalidateCursorRects(for: self)
        }

        private func dividerRect(_ index: Int, in header: NSTableHeaderView) -> CGRect {
            let rect = header.headerRect(ofColumn: index)
            let divider = CGRect(x: rect.maxX - 7, y: rect.minY, width: 14, height: rect.height)
            let visible = divider.intersection(header.visibleRect)
            return visible.isEmpty ? .null : convert(visible, from: header)
        }

        override func resetCursorRects() {
            super.resetCursorRects()
            guard let table, let header = table.headerView else { return }
            for index in table.tableColumns.indices {
                let rect = dividerRect(index, in: header)
                if !rect.isEmpty { addCursorRect(rect, cursor: .columnResize) }
            }
        }

        @objc private func updateRows() {
            guard let table = detailsTable else { return }
            table.enumerateAvailableRowViews { row, _ in
                if let separator = row.subviews.first(where: { $0.className == "_NSTableRowSeparatorDrawingView" }),
                   !separator.isHidden {
                    separator.isHidden = true
                }
                let preview = self.marquee != nil && row.isSelected
                let style: NSTableView.SelectionHighlightStyle = preview ? .none : table.selectionHighlightStyle
                if row.selectionHighlightStyle != style { row.selectionHighlightStyle = style }
                if preview {
                    if row.backgroundColor != DetailsTable.hoverColor { row.backgroundColor = DetailsTable.hoverColor }
                } else if row !== self.hoveredRow, row.backgroundColor == DetailsTable.hoverColor {
                    row.backgroundColor = table.backgroundColor
                }
            }
            updateHover()
        }

        private func stopObservingRows() {
            setHoveredRow(nil)
            NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: observedClip)
            NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: nil)
            NotificationCenter.default.removeObserver(self, name: NSTableView.columnDidResizeNotification, object: nil)
            NotificationCenter.default.removeObserver(self, name: NSTableView.selectionDidChangeNotification, object: nil)
            observedClip = nil
        }

        override func mouseEntered(with event: NSEvent) { updateHover() }
        override func mouseMoved(with event: NSEvent) {
            hoverSuppressed = false
            updateHover()
        }
        override func mouseExited(with event: NSEvent) { setHoveredRow(nil) }

        private func updateHover() {
            guard let window, window.isKeyWindow, window.attachedSheet == nil, let table,
                  !isHiddenOrHasHiddenAncestor, !hoverSuppressed, gesture == nil else { return setHoveredRow(nil) }
            let point = window.mouseLocationOutsideOfEventStream
            let index = table.row(at: table.convert(point, from: nil))
            guard index >= 0, !table.isRowSelected(index), fileArea.contains(convert(point, from: nil)) else {
                return setHoveredRow(nil)
            }
            setHoveredRow(table.rowView(atRow: index, makeIfNecessary: false))
        }

        private func setHoveredRow(_ row: NSTableRowView?) {
            if hoveredRow !== row {
                hoveredRow?.backgroundColor = table?.backgroundColor ?? .clear
                hoveredRow = row
            }
            if let row, row.backgroundColor != DetailsTable.hoverColor {
                row.backgroundColor = DetailsTable.hoverColor
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            if window != nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [
                    .rightMouseDown, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown
                ]) { [weak self] event in
                    self?.consume(event) == true ? nil : event
                }
                syncRowObservation()
                if grid == nil { _ = detailsTable }
            }
        }

        func stopMonitoring() {
            marquee = nil
            observedSession = nil
            rowObservation = UUID()
            stopObservingRows()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            gesture = nil
            dropHighlight = nil
            needsDisplay = true
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard Self.dragSource != nil else { return nil }
            return super.hitTest(point)
        }

        override func draw(_ dirtyRect: NSRect) {
            for rect in [marquee, dropHighlight].compactMap({ $0 }) {
                let path = NSBezierPath(rect: rect)
                NSColor.controlAccentColor.withAlphaComponent(0.16).setFill()
                path.fill()
                NSColor.controlAccentColor.setStroke()
                path.stroke()
            }
        }

        private func consume(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, window.attachedSheet == nil,
                  !isHiddenOrHasHiddenAncestor, let session, scope == session.itemScope else { return false }
            let point = convert(event.locationInWindow, from: nil)
            if let draft = session.renameDraft {
                guard grid != nil, draft.isEditing, event.type == .leftMouseDown, window.isKeyWindow,
                      !event.modifierFlags.contains(.control), isFileArea(at: point),
                      let item = item(at: point), item.url != draft.source else { return false }
                session.cancelRename()
            }
            if let grid, event.type == .rightMouseDown ||
                (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
                guard isFileArea(at: point) else { return false }
                let clicked = item(at: point)?.url
                let urls = clicked.map { session.selection.contains($0) ? session.selection : [$0] } ?? []
                guard let menu = grid.menu(urls, clicked) else { return false }
                NSMenu.popUpContextMenu(menu, with: event, for: self)
                return true
            }
            switch event.type {
            case .leftMouseDown:
                if !event.modifierFlags.contains(.control), let table, let header = table.headerView,
                   let index = table.tableColumns.indices.first(where: { dividerRect($0, in: header).contains(point) }) {
                    let column = table.tableColumns[index]
                    if event.clickCount == 2 {
                        DetailsTable.fitColumn(index, in: table, session: session, size: detailsSize,
                                               compact: bounds.width < DetailsTable.compactColumnThreshold)
                    } else {
                        gesture = .resize(column, originX: point.x, width: column.width)
                    }
                    return true
                }
                if let forwarded = forwardedMouseDown {
                    forwardedMouseDown = nil
                    if forwarded.timestamp == event.timestamp, forwarded.eventNumber == event.eventNumber { return false }
                }
                gesture = nil
                guard window.isKeyWindow, !session.rows.isEmpty,
                      !event.modifierFlags.contains(.control), isFileArea(at: point) else { return false }
                if event.clickCount == 2, let grid, event.modifierFlags.intersection([.command, .shift]).isEmpty,
                   let item = item(at: point) {
                    grid.click(item.url, event.modifierFlags, 2)
                    return true
                }
                guard event.clickCount == 1 else { return false }
                let selection = session.selection
                guard let item = item(at: point) else {
                    setHoveredRow(nil)
                    gesture = .empty(origin: point, selection: selection, modifiers: event.modifierFlags)
                    return true
                }
                if grid == nil {
                    guard event.modifierFlags.intersection(Self.selectionModifiers).isEmpty else { return false }
                    return trackDetailsPress(event, at: point, item: item, selection: selection, in: window)
                }
                gesture = .item(origin: point, url: item.url, selection: selection, modifiers: event.modifierFlags)
                return true
            case .leftMouseDragged:
                switch gesture {
                case let .resize(column, originX, width):
                    column.width = min(column.maxWidth, max(column.minWidth, width + point.x - originX))
                    return true
                case let .item(origin, url, selection, _):
                    guard hypot(origin.x - point.x, origin.y - point.y) >= 4 else { return true }
                    gesture = nil
                    let urls: Set<URL> = selection.contains(url) ? selection : [url]
                    guard let entries = session.listing.entries(matching: urls) else { return false }
                    startDrag(entries, primary: url, with: event)
                    return true
                case let .empty(origin, selection, modifiers):
                    guard marquee != nil || hypot(origin.x - point.x, origin.y - point.y) >= 4 else { return true }
                    if marquee == nil { takeFocus?() }
                    updateMarquee(from: origin, to: point, selection: selection, modifiers: modifiers)
                    return true
                case nil:
                    return false
                }
            case .leftMouseUp:
                defer {
                    gesture = nil
                    if grid == nil { updateHover() }
                }
                if case .resize = gesture { return true }
                if case let .item(_, url, _, modifiers) = gesture {
                    if isFileArea(at: point), item(at: point)?.url == url { grid?.click(url, modifiers, 1) }
                    return true
                }
                guard case let .empty(origin, selection, modifiers) = gesture else { return false }
                if marquee != nil {
                    updateMarquee(from: origin, to: point, selection: selection, modifiers: modifiers)
                    marquee = nil
                    needsDisplay = true
                    return true
                }
                if modifiers.intersection(Self.selectionModifiers).isEmpty { clearSelection(at: point) }
                return true
            case .keyDown where event.keyCode == kVK_UpArrow || event.keyCode == kVK_DownArrow:
                if grid == nil, let table = detailsTable, window.firstResponder === table {
                    hoverSuppressed = true
                    setHoveredRow(nil)
                }
                return false
            case .keyDown where event.keyCode == kVK_Escape:
                guard marquee != nil, case let .empty(_, selection, _) = gesture else { return false }
                marquee = nil
                gesture = nil
                session.selection = selection
                needsDisplay = true
                return true
            case .keyDown:
                guard grid == nil, window.isKeyWindow,
                      !(window.firstResponder is NSTextView),
                      let table = detailsTable, window.firstResponder === table,
                      session.renameDraft == nil,
                      let characters = event.typeSelectCharacters(acceptingSpace: session.isTypeSelectActive()) else { return false }
                if let url = session.typeSelect(characters), let index = session.listing.index(of: url) {
                    table.scrollRowToVisible(index)
                }
                return true
            default:
                return false
            }
        }

        private func updateMarquee(
            from origin: CGPoint, to point: CGPoint, selection: Set<URL>, modifiers: NSEvent.ModifierFlags
        ) {
            let rect = CGRect(
                x: min(origin.x, point.x), y: min(origin.y, point.y),
                width: max(1, abs(origin.x - point.x)), height: max(1, abs(origin.y - point.y))
            ).intersection(fileArea)
            marquee = rect
            let hits = itemsIntersecting(rect)
            let selected = modifiers.contains(.command) ? selection.symmetricDifference(hits)
                : modifiers.contains(.shift) ? selection.union(hits) : hits
            if session?.selection != selected { session?.selection = selected }
            needsDisplay = true
        }

        private func itemsIntersecting(_ rect: CGRect) -> Set<URL> {
            guard !rect.isEmpty else { return [] }
            if let grid {
                return Set(grid.frames.lazy.filter { $0.rect.intersects(rect) }.map(\.url))
            }
            guard let table = detailsTable, let listing = session?.listing else { return [] }
            let range = table.rows(in: table.convert(rect, from: self))
            guard range.length > 0, range.location < listing.rows.count else { return [] }
            return listing.urls(from: range.location, through: min(NSMaxRange(range), listing.rows.count) - 1)
        }

        private var fileArea: CGRect {
            if grid != nil { return bounds }
            guard let table = detailsTable, let clip = table.enclosingScrollView?.contentView else { return .null }
            let area = convert(clip.bounds, from: clip).intersection(bounds)
            guard let header = table.headerView, header.window != nil else { return area }
            let top = convert(header.bounds, from: header).maxY
            return area.divided(atDistance: max(0, top - area.minY), from: .minYEdge).remainder
        }

        private func isFileArea(at point: CGPoint) -> Bool {
            guard fileArea.contains(point), !exclusion.contains(point), let content = window?.contentView else { return false }
            let windowPoint = convert(point, to: nil)
            var hit = content.hitTest(content.superview?.convert(windowPoint, from: nil) ?? windowPoint)
            while let view = hit {
                if view is NSScroller || view is NSTableHeaderView { return false }
                hit = view.superview
            }
            return true
        }

        private var detailsTable: NSTableView? {
            if let table, table.window === window {
                if table.allowsTypeSelect { table.allowsTypeSelect = false }
                return table
            }
            guard !bounds.isEmpty else { return nil }
            func locate(in view: NSView) -> NSTableView? {
                if let table = view as? NSTableView,
                   let clip = table.enclosingScrollView?.contentView {
                    let rect = convert(clip.bounds, from: clip)
                    if bounds.contains(CGPoint(x: rect.midX, y: rect.midY)) { return table }
                }
                return view.subviews.lazy.compactMap(locate).first
            }
            table = window?.contentView.flatMap(locate)
            if let table, table.allowsTypeSelect { table.allowsTypeSelect = false }
            return table
        }

        private func item(at point: CGPoint) -> FileItemFrame? {
            if let grid { return grid.frames.first { $0.rect.contains(point) } }
            guard let table = detailsTable, let rows = session?.rows else { return nil }
            let index = table.row(at: table.convert(point, from: self))
            guard rows.indices.contains(index) else { return nil }
            let row = rows[index]
            return FileItemFrame(url: row.url, rect: convert(table.rect(ofRow: index), from: table), isFolder: row.isFolder)
        }

        private func trackDetailsPress(
            _ mouseDown: NSEvent, at origin: CGPoint, item: FileItemFrame, selection: Set<URL>, in window: NSWindow
        ) -> Bool {
            while let event = window.nextEvent(
                matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true
            ) {
                let point = convert(event.locationInWindow, from: nil)
                if event.type == .leftMouseUp {
                    if selection.count > 1, selection.contains(item.url), self.item(at: point)?.url == item.url,
                       let session, scope == session.itemScope {
                        session.selection = [item.url]
                    }
                    forwardDetailsPress(mouseDown, followedBy: event)
                    return true
                }
                if hypot(origin.x - point.x, origin.y - point.y) >= 4 {
                    let urls: Set<URL> = selection.contains(item.url) ? selection : [item.url]
                    guard let session, scope == session.itemScope, let entries = session.listing.entries(matching: urls) else { return true }
                    startDrag(entries, primary: item.url, with: event)
                    return true
                }
            }
            return false
        }

        private func clearSelection(at point: CGPoint) {
            guard let session, scope == session.itemScope, isFileArea(at: point), item(at: point) == nil else { return }
            takeFocus?()
            session.selection = []
        }

        private func forwardDetailsPress(_ mouseDown: NSEvent, followedBy event: NSEvent) {
            forwardedMouseDown = mouseDown
            NSApp.postEvent(event, atStart: true)
            NSApp.postEvent(mouseDown, atStart: true)
        }

        private func startDrag(_ entries: [FileEntry], primary: URL, with event: NSEvent) {
            guard let session, scope == session.itemScope else { return }
            let point = convert(event.locationInWindow, from: nil)
            let frame = CGRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32)
            let items = entries.map { entry in
                let item = NSDraggingItem(pasteboardWriter: entry.url as NSURL)
                let icon = entry.url == primary
                    ? NSImage(systemSymbolName: entry.isFolder ? "folder.fill" : "doc.fill", accessibilityDescription: nil)
                    : nil
                item.setDraggingFrame(frame, contents: icon)
                return item
            }
            dragOrigin = (session, session.itemScope)
            drag = FileDragSources(entries.map(\.url))
            Self.dragSource = self
            let dragging = beginDraggingSession(with: items, event: event, source: self)
            dragging.animatesToStartingPositionsOnCancelOrFail = false
            activeDraggingSession = dragging
            takeFocus?()
            session.selection = Set(entries.lazy.map(\.url))
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? .move : .copy
        }

        func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            guard activeDraggingSession === session else { return }
            activeDraggingSession = nil
            drag.end()
            dragOrigin = nil
            Self.dragSource = nil
            dropHighlight = nil
            needsDisplay = true
        }

        override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

        override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
            let highlight = destination(for: sender)?.frame
            if dropHighlight != highlight {
                dropHighlight = highlight
                needsDisplay = true
            }
            return highlight == nil ? [] : .move
        }

        override func draggingExited(_ sender: (any NSDraggingInfo)?) {
            dropHighlight = nil
            needsDisplay = true
        }

        override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            defer { draggingExited(sender) }
            guard let destination = destination(for: sender, dropping: true) else { return false }
            return session?.moveFiles(destination.sources, into: destination.url) != nil
        }

        private func destination(for sender: any NSDraggingInfo, dropping: Bool = false) -> (url: URL, frame: CGRect, sources: [URL])? {
            guard let source = sender.draggingSource as? Surface, source === Self.dragSource,
                  let origin = source.dragOrigin, origin.scope == origin.session.itemScope,
                  let session, scope == session.itemScope,
                  session.renameDraft == nil else { return nil }
            let point = convert(sender.draggingLocation, from: nil)
            guard fileArea.contains(point), !exclusion.contains(point),
                  let item = item(at: point),
                  item.isFolder else { return nil }
            let sources = dropping ? source.drag.eligible(for: item.url) : source.drag.hover(over: item.url)
            guard !sources.isEmpty else { return nil }
            return (item.url, item.rect.intersection(fileArea).insetBy(dx: 1, dy: 1), sources)
        }
    }
}
