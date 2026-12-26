import AppKit
import SwiftUI

enum FavoriteDropAnchor: Hashable, Sendable {
    case favorite(URL)
    case group(UUID)
    case groupEmpty(UUID)
    case ungroupedHeader
}

struct SidebarFavoriteDrag: NSViewRepresentable {
    let anchors: [FavoriteDropAnchor: CGRect]
    let placements: [URL: FavoritePlacement]
    @Binding var draggedFavorite: URL?
    @Binding var targetedGroup: UUID?
    let drop: (URL, FavoriteDropTarget) -> Void

    func makeNSView(context: Context) -> Surface { Surface(sidebar: self) }

    func updateNSView(_ view: Surface, context: Context) {
        view.sidebar = self
    }

    static func dismantleNSView(_ view: Surface, coordinator: ()) {
        view.stopMonitoring()
    }

    final class Surface: NSView, NSDraggingSource {
        private enum DropIndicator: Equatable {
            case line(CGRect)
            case container(CGRect)
        }

        private static let pasteboardType = NSPasteboard.PasteboardType("local.fileexplorer.sidebar-favorite")

        var sidebar: SidebarFavoriteDrag
        private var monitor: Any?
        private var forwardedMouseDown: NSEvent?
        private var source: URL?
        private var indicator: DropIndicator? {
            didSet {
                if indicator != oldValue { needsDisplay = true }
            }
        }

        override var isFlipped: Bool { true }

        init(sidebar: SidebarFavoriteDrag) {
            self.sidebar = sidebar
            super.init(frame: .zero)
            registerForDraggedTypes([Self.pasteboardType])
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            if window != nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                    self?.trackPress(event) == true ? nil : event
                }
            }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            forwardedMouseDown = nil
            if source != nil { finishDrag() }
        }

        private func finishDrag() {
            source = nil
            indicator = nil
            sidebar.draggedFavorite = nil
            sidebar.targetedGroup = nil
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            source == nil ? nil : super.hitTest(point)
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let indicator else { return }
            switch indicator {
            case let .line(rect):
                NSColor.controlAccentColor.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1).fill()
            case let .container(rect):
                let row = CGRect(x: 6, y: rect.midY - 14, width: bounds.width - 12, height: 28)
                NSColor.labelColor.withAlphaComponent(0.09).setFill()
                NSBezierPath(roundedRect: row, xRadius: BrowserChrome.cornerRadius, yRadius: BrowserChrome.cornerRadius).fill()
            }
        }

        private func trackPress(_ mouseDown: NSEvent) -> Bool {
            if let forwarded = forwardedMouseDown {
                forwardedMouseDown = nil
                if forwarded.timestamp == mouseDown.timestamp, forwarded.eventNumber == mouseDown.eventNumber { return false }
            }
            guard let window, mouseDown.window === window, window.isKeyWindow, window.attachedSheet == nil,
                  mouseDown.clickCount == 1, !mouseDown.modifierFlags.contains(.control),
                  !isHiddenOrHasHiddenAncestor else { return false }
            let origin = convert(mouseDown.locationInWindow, from: nil)
            guard bounds.contains(origin),
                  let anchor = sidebar.anchors.first(where: { $0.value.contains(origin) })?.key,
                  case .favorite(let folder) = anchor else { return false }

            while let event = window.nextEvent(
                matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true
            ) {
                if event.type == .leftMouseUp {
                    forwardedMouseDown = mouseDown
                    NSApp.postEvent(event, atStart: true)
                    NSApp.postEvent(mouseDown, atStart: true)
                    return true
                }
                let point = convert(event.locationInWindow, from: nil)
                if hypot(origin.x - point.x, origin.y - point.y) >= 5 {
                    startDrag(folder, at: point, with: event)
                    return true
                }
            }
            return false
        }

        private func startDrag(_ folder: URL, at point: CGPoint, with event: NSEvent) {
            let marker = NSPasteboardItem()
            marker.setString("favorite", forType: Self.pasteboardType)
            let item = NSDraggingItem(pasteboardWriter: marker)
            let preview = Label(folder.lastPathComponent, systemImage: "folder.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary, BrowserChrome.icon)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(maxWidth: 180, minHeight: 26)
                .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 7))
                .environment(\.colorScheme, effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light)
            let renderer = ImageRenderer(content: preview)
            renderer.scale = window?.backingScaleFactor ?? 1
            guard let image = renderer.nsImage else { return }
            item.setDraggingFrame(CGRect(origin: CGPoint(x: point.x + 16, y: point.y + 10), size: image.size), contents: image)
            source = folder
            sidebar.draggedFavorite = folder
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? .move : []
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            finishDrag()
        }

        override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

        override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
            guard let resolution = resolveDestination(for: sender) else {
                indicator = nil
                sidebar.targetedGroup = nil
                return []
            }
            if case .group(let id) = resolution.target {
                sidebar.targetedGroup = id
            } else {
                sidebar.targetedGroup = nil
            }
            indicator = resolution.indicator
            return .move
        }

        override func draggingExited(_ sender: (any NSDraggingInfo)?) {
            indicator = nil
            sidebar.targetedGroup = nil
        }

        override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            guard let source, let resolution = resolveDestination(for: sender) else { return false }
            sidebar.drop(source, resolution.target)
            return true
        }

        private func resolveDestination(for sender: any NSDraggingInfo) -> (target: FavoriteDropTarget, indicator: DropIndicator)? {
            guard sender.draggingSource as? Surface === self,
                  let source,
                  let sourcePlacement = sidebar.placements[source] else { return nil }
            let point = convert(sender.draggingLocation, from: nil)
            guard bounds.contains(point) else { return nil }

            let nearest = sidebar.anchors.min { abs($0.value.midY - point.y) < abs($1.value.midY - point.y) }
            guard let (anchor, frame) = nearest, abs(frame.midY - point.y) <= 17 else { return nil }

            switch anchor {
            case .favorite(let folder):
                guard folder != source, let targetPlacement = sidebar.placements[folder] else { return nil }
                let placeAfter: Bool
                if targetPlacement == sourcePlacement, let sourceFrame = sidebar.anchors[.favorite(source)] {
                    placeAfter = sourceFrame.midY < frame.midY
                } else {
                    placeAfter = point.y >= frame.midY
                }
                let y = placeAfter ? frame.maxY + 3 : frame.minY - 3
                let line = CGRect(x: frame.minX, y: y - 1, width: frame.width, height: 2)
                return (.favorite(folder, placeAfter: placeAfter), .line(line))
            case .group(let id), .groupEmpty(let id):
                guard sourcePlacement != .group(id) else { return nil }
                return (.group(id), .container(sidebar.anchors[.group(id)] ?? frame))
            case .ungroupedHeader:
                guard sourcePlacement != .ungrouped else { return nil }
                return (.ungrouped, .container(frame))
            }
        }
    }
}
