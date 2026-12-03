import AppKit
import Carbon.HIToolbox
import SwiftUI

enum ExplorerAction: CaseIterable {
    case back, forward, parent, editPath, open, copyFiles, pasteFiles

    static let clipboardActions: [Self] = [.copyFiles, .pasteFiles]

    var title: String {
        switch self {
        case .back: "Back"
        case .forward: "Forward"
        case .parent: "Enclosing Folder"
        case .editPath: "Edit Path"
        case .open: "Open"
        case .copyFiles: "Copy Files"
        case .pasteFiles: "Paste Files"
        }
    }

    var icon: String {
        switch self {
        case .back: "chevron.left"
        case .forward: "chevron.right"
        case .parent: "arrow.up"
        case .editPath: "location"
        case .open: "arrow.up.right"
        case .copyFiles: "doc.on.doc"
        case .pasteFiles: "clipboard"
        }
    }

    var shortcut: KeyboardShortcut {
        switch self {
        case .back: KeyboardShortcut(.leftArrow, modifiers: .option)
        case .forward: KeyboardShortcut(.rightArrow, modifiers: .option)
        case .parent: KeyboardShortcut(.upArrow, modifiers: .option)
        case .editPath: KeyboardShortcut("l", modifiers: .command)
        case .open: KeyboardShortcut(.return, modifiers: [])
        case .copyFiles: KeyboardShortcut("c", modifiers: .command)
        case .pasteFiles: KeyboardShortcut("v", modifiers: .command)
        }
    }
}

struct ExplorerWindowActions {
    let perform: (ExplorerAction) -> Void
    let enabled: Set<ExplorerAction>
}

extension FocusedValues {
    @Entry var explorerActions: ExplorerWindowActions?
}

struct ExplorerCommands: Commands {
    @FocusedValue(\.explorerActions) private var actions

    var body: some Commands {
        CommandMenu("Navigate") {
            actionItems(ExplorerAction.allCases.filter { !ExplorerAction.clipboardActions.contains($0) })
        }
        CommandGroup(after: .pasteboard) {
            actionItems(ExplorerAction.clipboardActions)
        }
    }

    private func actionItems(_ items: [ExplorerAction]) -> some View {
        ForEach(items, id: \.self) { action in
            let enabled = actions?.enabled.contains(action) == true
            Button(action.title) { actions?.perform(action) }
                .keyboardShortcut(enabled ? action.shortcut : nil)
                .disabled(!enabled)
        }
    }
}

@MainActor
enum FileClipboard {
    static func copy(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.writeObjects(urls.map { $0 as NSURL })
    }

    static func sources() -> [URL] {
        let items = NSPasteboard.general.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        )
        return items?.compactMap { ($0 as? NSURL).map { $0 as URL } } ?? []
    }
}

struct BrowserInputAliases: NSViewRepresentable {
    private enum SideButton: Int {
        case back = 3
        case forward = 4
    }

    let handle: (ExplorerAction, NSEvent.EventType) -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let coordinator = context.coordinator
        coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .otherMouseUp]) { [weak view, weak coordinator] event in
            guard let window = view?.window, event.window === window else { return event }
            if event.type == .otherMouseUp {
                guard let button = SideButton(rawValue: event.buttonNumber) else { return event }
                let action: ExplorerAction = button == .back ? .back : .forward
                return coordinator?.handle?(action, event.type) == true ? nil : event
            }

            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                .subtracting([.capsLock, .function, .numericPad])
            guard !(window.firstResponder is NSTextView) else { return event }

            let action: ExplorerAction
            let key = event.charactersIgnoringModifiers?.lowercased()
            if modifiers == .option, key == "d" {
                action = .editPath
            } else if modifiers.isEmpty, event.keyCode == UInt16(kVK_Delete) {
                action = .back
            } else if modifiers == .command, key == "c" {
                action = .copyFiles
            } else if modifiers == .command, key == "v" {
                action = .pasteFiles
            } else {
                return event
            }
            return coordinator?.handle?(action, event.type) == true ? nil : event
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.handle = handle
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
    }

    final class Coordinator {
        var monitor: Any?
        var handle: ((ExplorerAction, NSEvent.EventType) -> Bool)?
    }
}
