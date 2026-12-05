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

struct FilePaneDrag: NSViewRepresentable {
    let session: BrowserSession
    var tileFrames: [FileItemFrame]? = nil
    let takeFocus: () -> Void

    func makeNSView(context: Context) -> Surface { Surface() }

    func updateNSView(_ view: Surface, context: Context) {
        view.configure(session: session, tileFrames: tileFrames, takeFocus: takeFocus)
    }

    static func dismantleNSView(_ view: Surface, coordinator: ()) {
        view.stopMonitoring()
    }

    final class Surface: NSView, NSDraggingSource {
        private enum Gesture {
            case item(origin: CGPoint, url: URL, selection: Set<URL>)
            case empty(origin: CGPoint, selection: Set<URL>, modifiers: NSEvent.ModifierFlags)
        }

        private static weak var dragSource: Surface?
        private var draggedURLs: [URL] = []
        private var session: BrowserSession?
        private var scope: UUID?
        private var tileFrames: [FileItemFrame]?
        private var takeFocus: (() -> Void)?
        private weak var table: NSTableView?
        private var monitor: Any?
        private var gesture: Gesture?
        private var forwardedMouseDown: NSEvent?
        private var marquee: CGRect?
        private var dropHighlight: CGRect?
        private static let selectionModifiers: NSEvent.ModifierFlags = [.shift, .command, .option, .control]

        override var isFlipped: Bool { true }

        init() {
            super.init(frame: .zero)
            registerForDraggedTypes([.fileURL])
        }

        required init?(coder: NSCoder) { nil }

        func configure(session: BrowserSession, tileFrames: [FileItemFrame]?, takeFocus: @escaping () -> Void) {
            if scope != session.itemScope {
                gesture = nil
                marquee = nil
                dropHighlight = nil
                needsDisplay = true
                scope = session.itemScope
            }
            self.session = session
            self.tileFrames = tileFrames
            self.takeFocus = takeFocus
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            if window != nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [
                    .leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown
                ]) { [weak self] event in
                    self?.consume(event) == true ? nil : event
                }
            }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            gesture = nil
            marquee = nil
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
                  !isHiddenOrHasHiddenAncestor, let session, scope == session.itemScope,
                  session.renameDraft == nil else { return false }
            let point = convert(event.locationInWindow, from: nil)
            switch event.type {
            case .leftMouseDown:
                if let forwarded = forwardedMouseDown {
                    forwardedMouseDown = nil
                    if forwarded.timestamp == event.timestamp, forwarded.eventNumber == event.eventNumber { return false }
                }
                gesture = nil
                guard window.isKeyWindow, event.clickCount == 1, bounds.contains(point),
                      !event.modifierFlags.contains(.control), isFileArea(at: point) else { return false }
                let selection = session.selection
                let item = item(at: point)
                if tileFrames == nil {
                    guard event.modifierFlags.intersection(Self.selectionModifiers).isEmpty else { return false }
                    return trackDetailsPress(event, at: point, item: item, selection: selection, in: window)
                }
                if let item {
                    gesture = .item(origin: point, url: item.url, selection: selection)
                } else {
                    gesture = .empty(origin: point, selection: selection, modifiers: event.modifierFlags)
                }
                return false
            case .leftMouseDragged:
                switch gesture {
                case let .item(origin, url, selection):
                    guard hypot(origin.x - point.x, origin.y - point.y) >= 4 else { return true }
                    gesture = nil
                    let urls: Set<URL> = selection.contains(url) ? selection : [url]
                    guard let entries = session.entries(matching: urls) else { return false }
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
                defer { gesture = nil }
                guard case let .empty(origin, selection, modifiers) = gesture else { return false }
                if marquee != nil {
                    updateMarquee(from: origin, to: point, selection: selection, modifiers: modifiers)
                    marquee = nil
                    needsDisplay = true
                    return true
                }
                guard modifiers.intersection(Self.selectionModifiers).isEmpty else { return false }
                clearSelection(at: point)
                return false
            case .keyDown where event.keyCode == kVK_Escape:
                guard marquee != nil, case let .empty(_, selection, _) = gesture else { return false }
                marquee = nil
                gesture = nil
                session.selection = selection
                needsDisplay = true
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
            let hits = Set((tileFrames ?? []).lazy.filter { $0.rect.intersects(rect) }.map(\.url))
            let selected = modifiers.contains(.command) ? selection.symmetricDifference(hits)
                : modifiers.contains(.shift) ? selection.union(hits) : hits
            if session?.selection != selected { session?.selection = selected }
            needsDisplay = true
        }

        private var fileArea: CGRect {
            if tileFrames != nil { return bounds }
            guard let clip = detailsTable?.enclosingScrollView?.contentView else { return .null }
            return convert(clip.bounds, from: clip).intersection(bounds)
        }

        private func isFileArea(at point: CGPoint) -> Bool {
            guard fileArea.contains(point), let content = window?.contentView else { return false }
            let windowPoint = convert(point, to: nil)
            var hit = content.hitTest(content.convert(windowPoint, from: nil))
            while let view = hit {
                if view is NSScroller || view is NSTableHeaderView { return false }
                hit = view.superview
            }
            return true
        }

        private var detailsTable: NSTableView? {
            if let table, table.window === window { return table }
            func locate(in view: NSView) -> NSTableView? {
                if let table = view as? NSTableView,
                   let clip = table.enclosingScrollView?.contentView {
                    let rect = convert(clip.bounds, from: clip)
                    if bounds.contains(CGPoint(x: rect.midX, y: rect.midY)) { return table }
                }
                return view.subviews.lazy.compactMap(locate).first
            }
            table = window?.contentView.flatMap(locate)
            return table
        }

        private func item(at point: CGPoint) -> FileItemFrame? {
            if let tileFrames { return tileFrames.first { $0.rect.contains(point) } }
            guard let table = detailsTable, let rows = session?.rows else { return nil }
            let index = table.row(at: table.convert(point, from: self))
            guard rows.indices.contains(index) else { return nil }
            let row = rows[index]
            return FileItemFrame(url: row.url, rect: convert(table.rect(ofRow: index), from: table), isFolder: row.isFolder)
        }

        private func trackDetailsPress(
            _ mouseDown: NSEvent, at origin: CGPoint, item: FileItemFrame?, selection: Set<URL>, in window: NSWindow
        ) -> Bool {
            while let event = window.nextEvent(
                matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true
            ) {
                let point = convert(event.locationInWindow, from: nil)
                if event.type == .leftMouseUp {
                    if let item {
                        if selection.count > 1, selection.contains(item.url), self.item(at: point)?.url == item.url,
                           let session, scope == session.itemScope {
                            session.selection = [item.url]
                        }
                    } else {
                        clearSelection(at: point)
                    }
                    forwardDetailsPress(mouseDown, followedBy: event)
                    return true
                }
                if hypot(origin.x - point.x, origin.y - point.y) >= 4 {
                    guard let item else {
                        forwardDetailsPress(mouseDown, followedBy: event)
                        return true
                    }
                    let urls: Set<URL> = selection.contains(item.url) ? selection : [item.url]
                    guard let session, scope == session.itemScope, let entries = session.entries(matching: urls) else { return true }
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
            draggedURLs = entries.map(\.url)
            Self.dragSource = self
            beginDraggingSession(with: items, event: event, source: self)
            takeFocus?()
            session?.selection = Set(entries.lazy.map(\.url))
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? .move : .copy
        }

        func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            draggedURLs = []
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
            guard let destination = destination(for: sender) else { return false }
            return session?.moveFiles(destination.sources, into: destination.url) != nil
        }

        private func destination(for sender: any NSDraggingInfo) -> (url: URL, frame: CGRect, sources: [URL])? {
            guard let source = sender.draggingSource as? Surface, source === Self.dragSource,
                  !source.draggedURLs.isEmpty, let session, scope == session.itemScope,
                  session.renameDraft == nil else { return nil }
            let point = convert(sender.draggingLocation, from: nil)
            guard fileArea.contains(point),
                  let item = item(at: point),
                  item.isFolder else { return nil }
            let destination = item.url.standardizedFileURL.path
            guard !source.draggedURLs.contains(where: { $0.standardizedFileURL.path == destination }) else { return nil }
            let sources = source.draggedURLs.filter { $0.deletingLastPathComponent().standardizedFileURL.path != destination }
            guard !sources.isEmpty else { return nil }
            return (item.url, item.rect.intersection(fileArea).insetBy(dx: 1, dy: 1), sources)
        }
    }
}
