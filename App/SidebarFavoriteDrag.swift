import AppKit
import SwiftUI

struct SidebarFavoriteDrag: NSViewRepresentable {
    let frames: [URL: CGRect]
    let move: (URL, URL) -> Void

    func makeNSView(context: Context) -> Surface { Surface() }

    func updateNSView(_ view: Surface, context: Context) {
        view.frames = frames
        view.move = move
    }

    static func dismantleNSView(_ view: Surface, coordinator: ()) {
        view.stopMonitoring()
    }

    final class Surface: NSView, NSDraggingSource {
        private static let pasteboardType = NSPasteboard.PasteboardType("local.fileexplorer.sidebar-favorite")

        var frames: [URL: CGRect] = [:]
        var move: ((URL, URL) -> Void)?
        private var monitor: Any?
        private var forwardedMouseDown: NSEvent?
        private var source: URL?
        private var insertionLine: CGRect? {
            didSet {
                if insertionLine != oldValue { needsDisplay = true }
            }
        }

        override var isFlipped: Bool { true }

        init() {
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
            source = nil
            insertionLine = nil
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            source == nil ? nil : super.hitTest(point)
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let insertionLine else { return }
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: insertionLine, xRadius: 1, yRadius: 1).fill()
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
            guard let folder = favorite(at: origin)?.key else { return false }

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
            let image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
            item.setDraggingFrame(CGRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24), contents: image)
            source = folder
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .withinApplication ? .move : []
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            source = nil
            insertionLine = nil
        }

        override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

        override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
            guard let source, let sourceFrame = frames[source], let target = destination(for: sender) else {
                insertionLine = nil
                return []
            }
            let y = sourceFrame.midY > target.value.midY ? target.value.minY : target.value.maxY
            insertionLine = CGRect(x: target.value.minX, y: y - 1, width: target.value.width, height: 2)
            return .move
        }

        override func draggingExited(_ sender: (any NSDraggingInfo)?) { insertionLine = nil }

        override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            guard let source, let target = destination(for: sender) else { return false }
            move?(source, target.key)
            return true
        }

        private func destination(for sender: any NSDraggingInfo) -> (key: URL, value: CGRect)? {
            guard sender.draggingSource as? Surface === self,
                  let target = favorite(at: convert(sender.draggingLocation, from: nil)), target.key != source else { return nil }
            return target
        }

        private func favorite(at point: CGPoint) -> (key: URL, value: CGRect)? {
            guard bounds.contains(point) else { return nil }
            return frames.first { $0.value.contains(point) }
        }
    }
}
