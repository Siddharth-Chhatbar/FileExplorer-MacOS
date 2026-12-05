import AppKit
import Carbon.HIToolbox
import QuickLookUI

final class QuickLookPreview: NSResponder, @MainActor QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private weak var browserWindow: NSWindow?
    private weak var browserResponder: NSResponder?
    private var files: [URL] = []
    private var fileIndex = 0

    func show(_ url: URL, among files: [URL], in window: NSWindow) {
        guard let index = files.firstIndex(of: url), let panel = QLPreviewPanel.shared() else { return }
        if browserWindow !== window {
            detach()
            browserWindow = window
            nextResponder = window.nextResponder
            window.nextResponder = self
        }
        browserResponder = window.firstResponder
        self.files = files
        fileIndex = index
        panel.updateController()
        panel.makeKeyAndOrderFront(nil)
        if panel.currentController as? QuickLookPreview === self {
            configure(panel)
            panel.reloadData()
        }
    }

    func dismiss() {
        guard !files.isEmpty else { return }
        if let panel = QLPreviewPanel.shared(), panel.currentController as? QuickLookPreview === self {
            panel.close()
        }
        detach()
    }

    func handleKey(_ event: NSEvent) -> Bool {
        guard !files.isEmpty, event.type == .keyDown, let panel = event.window as? QLPreviewPanel,
              panel.currentController as? QuickLookPreview === self,
              event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty else { return false }
        switch Int(event.keyCode) {
        case kVK_UpArrow, kVK_DownArrow:
            let next = fileIndex + (event.keyCode == kVK_UpArrow ? -1 : 1)
            if files.indices.contains(next) {
                fileIndex = next
                panel.reloadData()
            }
            return true
        case kVK_Space, kVK_Escape:
            if !event.isARepeat { panel.close() }
            return true
        default:
            return false
        }
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        MainActor.assumeIsolated { !files.isEmpty }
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

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { files.isEmpty ? 0 : 1 }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        files.isEmpty ? nil : files[fileIndex] as NSURL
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
        files = []
    }
}
