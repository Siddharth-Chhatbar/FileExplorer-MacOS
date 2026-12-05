import AppKit
import Carbon.HIToolbox
import QuickLookUI

final class QuickLookPreview: NSResponder, @MainActor QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private weak var browserWindow: NSWindow?
    private weak var browserResponder: NSResponder?
    private var item: NSURL?
    private var moveSelection: ((URL, BrowserArrow) -> URL?)?

    func show(_ url: URL, in window: NSWindow, moveSelection: @escaping (URL, BrowserArrow) -> URL?) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if browserWindow !== window {
            detach()
            browserWindow = window
            nextResponder = window.nextResponder
            window.nextResponder = self
        }
        browserResponder = window.firstResponder
        item = url as NSURL
        self.moveSelection = moveSelection
        panel.updateController()
        panel.makeKeyAndOrderFront(nil)
        if panel.currentController as? QuickLookPreview === self {
            configure(panel)
            panel.reloadData()
        }
    }

    func dismiss() {
        guard item != nil else { return }
        if let panel = QLPreviewPanel.shared(), panel.currentController as? QuickLookPreview === self {
            panel.close()
        }
        detach()
    }

    func handleKey(_ event: NSEvent) -> Bool {
        guard let item, event.type == .keyDown, let panel = event.window as? QLPreviewPanel,
              panel.currentController as? QuickLookPreview === self,
              event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty else { return false }
        if let arrow = BrowserArrow(keyCode: event.keyCode) {
            if let next = moveSelection?(item as URL, arrow) {
                self.item = next as NSURL
                panel.reloadData()
            }
            return true
        }
        guard event.keyCode == kVK_Space || event.keyCode == kVK_Escape else { return false }
        if !event.isARepeat { panel.close() }
        return true
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        MainActor.assumeIsolated { item != nil }
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { configure(panel) }
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = nil
            panel.delegate = nil
            detach()
        }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { item == nil ? 0 : 1 }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        item
    }

    func windowWillClose(_ notification: Notification) {
        if let browserWindow, let browserResponder {
            browserWindow.makeFirstResponder(browserResponder)
        }
        if let panel = notification.object as? QLPreviewPanel {
            panel.dataSource = nil
            panel.delegate = nil
        }
        detach()
    }

    private func configure(_ panel: QLPreviewPanel) {
        panel.dataSource = self
        panel.delegate = self
        panel.setAccessibilityIdentifier("quick-look-preview")
    }

    private func detach() {
        if browserWindow?.nextResponder === self { browserWindow?.nextResponder = nextResponder }
        nextResponder = nil
        browserWindow = nil
        browserResponder = nil
        item = nil
        moveSelection = nil
    }
}
