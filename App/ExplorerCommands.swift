import AppKit
import Carbon.HIToolbox
import SwiftUI

enum ExplorerAction: CaseIterable {
    case back, forward, parent, editPath, open

    var title: String {
        switch self {
        case .back: "Back"
        case .forward: "Forward"
        case .parent: "Enclosing Folder"
        case .editPath: "Edit Path"
        case .open: "Open"
        }
    }

    var icon: String {
        switch self {
        case .back: "chevron.left"
        case .forward: "chevron.right"
        case .parent: "arrow.up"
        case .editPath: "location"
        case .open: "arrow.up.right"
        }
    }

    var shortcut: KeyboardShortcut {
        switch self {
        case .back: KeyboardShortcut(.leftArrow, modifiers: .option)
        case .forward: KeyboardShortcut(.rightArrow, modifiers: .option)
        case .parent: KeyboardShortcut(.upArrow, modifiers: .option)
        case .editPath: KeyboardShortcut("l", modifiers: .command)
        case .open: KeyboardShortcut(.return, modifiers: [])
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
            ForEach(ExplorerAction.allCases, id: \.self) { action in
                let enabled = actions?.enabled.contains(action) == true
                Button(action.title) { actions?.perform(action) }
                    .keyboardShortcut(enabled ? action.shortcut : nil)
                    .disabled(!enabled)
            }
        }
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
            if modifiers == .option, event.charactersIgnoringModifiers?.lowercased() == "d" {
                action = .editPath
            } else if modifiers.isEmpty, event.keyCode == UInt16(kVK_Delete) {
                action = .back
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
