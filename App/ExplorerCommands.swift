import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI
import UniformTypeIdentifiers

enum BrowserArrow {
    case left, right, up, down

    init?(keyCode: UInt16) {
        switch Int(keyCode) {
        case kVK_LeftArrow: self = .left
        case kVK_RightArrow: self = .right
        case kVK_UpArrow: self = .up
        case kVK_DownArrow: self = .down
        default: return nil
        }
    }

    func offset(columns: Int) -> Int {
        switch self {
        case .left: -1
        case .right: 1
        case .up: -columns
        case .down: columns
        }
    }
}

enum ExplorerAction: CaseIterable {
    case back, forward, parent, editPath, find, clearSearch, open, quickLook, rename, trash, copyFiles, cutFiles, pasteFiles, newTab, closeTab
    case increaseDetailsSize, decreaseDetailsSize
    case addToFavorites, toggleSidebar
    case copyPath, copyCurrentFolderPath
    case refresh, newFolder, openInTerminal, openInCodeEditor

    static let navigationActions: [Self] = [.back, .forward, .parent, .refresh, .editPath, .find, .open, .quickLook, .rename, .trash, .addToFavorites]
    static let clipboardActions: [Self] = [.copyFiles, .copyPath, .cutFiles, .pasteFiles]
    static let tabActions: Set<Self> = [.newTab, .closeTab]
    static let detailsSizeActions: [Self] = [.increaseDetailsSize, .decreaseDetailsSize]
    static let developmentActions: Set<Self> = [.openInTerminal, .openInCodeEditor]
    static let fileContextGroups: [[Self]] = [
        [.open, .quickLook, .rename, .addToFavorites],
        [.openInTerminal, .openInCodeEditor],
        [.cutFiles, .copyFiles, .copyPath, .trash]
    ]
    static let folderContextGroups: [[Self]] = [[.newFolder], [.openInTerminal, .openInCodeEditor], [.copyCurrentFolderPath]]

    var title: String {
        switch self {
        case .back: "Back"
        case .forward: "Forward"
        case .parent: "Enclosing Folder"
        case .editPath: "Edit Path"
        case .find: "Find"
        case .clearSearch: "Close Search"
        case .open: "Open"
        case .quickLook: "Quick Look"
        case .rename: "Rename"
        case .trash: "Move to Trash"
        case .copyFiles: "Copy Files"
        case .copyPath: "Copy Path"
        case .copyCurrentFolderPath: "Copy Current Folder Path"
        case .refresh: "Refresh"
        case .newFolder: "New Folder"
        case .openInTerminal: "Open in Terminal"
        case .openInCodeEditor: "Open in Code Editor"
        case .cutFiles: "Cut Files"
        case .pasteFiles: "Paste Files"
        case .newTab: "New Tab"
        case .closeTab: "Close Tab"
        case .increaseDetailsSize: "Increase Details Size"
        case .decreaseDetailsSize: "Decrease Details Size"
        case .toggleSidebar: "Toggle Sidebar"
        case .addToFavorites: "Add to Favorites"
        }
    }

    var icon: String {
        switch self {
        case .back: "chevron.left"
        case .forward: "chevron.right"
        case .parent: "arrow.up"
        case .editPath: "location"
        case .find: "magnifyingglass"
        case .clearSearch: "xmark.circle.fill"
        case .open: "arrow.up.right"
        case .quickLook: "eye"
        case .rename: "pencil"
        case .trash: "trash"
        case .copyFiles: "doc.on.doc"
        case .copyPath, .copyCurrentFolderPath: "doc.text"
        case .refresh: "arrow.clockwise"
        case .newFolder: "folder.badge.plus"
        case .openInTerminal: "terminal"
        case .openInCodeEditor: "chevron.left.forwardslash.chevron.right"
        case .cutFiles: "scissors"
        case .pasteFiles: "clipboard"
        case .newTab: "plus"
        case .closeTab: "xmark"
        case .increaseDetailsSize: "plus.magnifyingglass"
        case .decreaseDetailsSize: "minus.magnifyingglass"
        case .toggleSidebar: "sidebar.left"
        case .addToFavorites: "star"
        }
    }

    var tooltip: String {
        guard let shortcut else { return title }
        let modifiers = shortcut.modifiers
        let prefix = (modifiers.contains(.option) ? "⌥" : "")
            + (modifiers.contains(.shift) ? "⇧" : "")
            + (modifiers.contains(.command) ? "⌘" : "")
        let key = switch shortcut.key {
        case .leftArrow: "←"
        case .rightArrow: "→"
        case .upArrow: "↑"
        case .escape: "Esc"
        case .delete: "⌫"
        case .return: "↩"
        case .space: "Space"
        case KeyEquivalent(Character(Unicode.Scalar(NSF2FunctionKey)!)): "F2"
        default: String(shortcut.key.character).uppercased()
        }
        return "\(title) (\(prefix)\(key))"
    }

    var shortcut: KeyboardShortcut? {
        switch self {
        case .back: KeyboardShortcut(.leftArrow, modifiers: .option)
        case .forward: KeyboardShortcut(.rightArrow, modifiers: .option)
        case .parent: KeyboardShortcut(.upArrow, modifiers: .option)
        case .editPath: KeyboardShortcut("l", modifiers: .command)
        case .find: KeyboardShortcut("f", modifiers: .command)
        case .clearSearch: KeyboardShortcut(.escape, modifiers: [])
        case .open: KeyboardShortcut(.return, modifiers: [])
        case .quickLook: KeyboardShortcut(.space, modifiers: [])
        case .rename: KeyboardShortcut(KeyEquivalent(Character(Unicode.Scalar(NSF2FunctionKey)!)), modifiers: [])
        case .trash: KeyboardShortcut(.delete, modifiers: .command)
        case .copyFiles: KeyboardShortcut("c", modifiers: .command)
        case .copyPath: KeyboardShortcut("c", modifiers: [.command, .shift])
        case .copyCurrentFolderPath: nil
        case .newFolder: KeyboardShortcut("n", modifiers: [.command, .shift])
        case .refresh: KeyboardShortcut("r", modifiers: .command)
        case .openInTerminal, .openInCodeEditor: nil
        case .cutFiles: KeyboardShortcut("x", modifiers: .command)
        case .pasteFiles: KeyboardShortcut("v", modifiers: .command)
        case .newTab: KeyboardShortcut("t", modifiers: .command)
        case .closeTab: KeyboardShortcut("w", modifiers: .command)
        case .increaseDetailsSize: KeyboardShortcut("+", modifiers: .command)
        case .decreaseDetailsSize: KeyboardShortcut("-", modifiers: .command)
        case .toggleSidebar: KeyboardShortcut("b", modifiers: .command)
        case .addToFavorites: nil
        }
    }
}

enum DevelopmentApplication {
    case terminal, codeEditor

    var title: String { self == .terminal ? "Terminal" : "Code Editor" }
    var pathKey: String { self == .terminal ? "terminalPath" : "codeEditorPath" }

    @MainActor
    func choose(in window: NSWindow) async -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Choose \(title)"
        panel.prompt = "Choose"
        panel.allowedContentTypes = [.applicationBundle]
        panel.resolvesAliases = true
        panel.directoryURL = URL(filePath: "/Applications", directoryHint: .isDirectory)
        guard await panel.beginSheetModal(for: window) == .OK else { return nil }
        return panel.url
    }
}

enum FileApplicationAction: Equatable, Sendable {
    case open
    case openWith(URL)
    case setDefault(URL)

    @MainActor
    func perform(on file: URL) async throws {
        let workspace = NSWorkspace.shared
        switch self {
        case .open:
            _ = try await workspace.open(file, configuration: NSWorkspace.OpenConfiguration())
        case let .openWith(application):
            _ = try await workspace.open([file], withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration())
        case let .setDefault(application):
            try await workspace.setDefaultApplication(at: application, toOpenContentTypeOfFileAt: file)
        }
    }
}

@MainActor
struct FileContextActions {
    enum Action {
        case explorer(ExplorerAction)
        case openWith(URL)
        case selectDefaultApplication
        case share
    }

    let groups: [[ExplorerAction]]
    let applications: [URL]
    let canShare: Bool
    let perform: (Action) -> Void

    @ViewBuilder
    var buttons: some View {
        ForEach(groups, id: \.self) { group in
            if group != groups.first { Divider() }
            ForEach(group, id: \.self) { action in
                Button(action.title) { perform(.explorer(action)) }
            }
        }
        if canShare {
            Divider()
            if !applications.isEmpty {
                Menu("Open With") {
                    ForEach(applications, id: \.self) { url in
                        Button {
                            perform(.openWith(url))
                        } label: {
                            Label {
                                Text(Self.applicationName(url))
                            } icon: {
                                Image(nsImage: Self.applicationIcon(url))
                            }
                            .labelStyle(.titleAndIcon)
                        }
                    }
                    Divider()
                    Button("Select Default App…") { perform(.selectDefaultApplication) }
                }
            }
            Button("Share") { perform(.share) }
        }
    }

    var menu: NSMenu {
        let menu = NSMenu()
        for group in groups {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            for action in group {
                menu.addItem(Item(title: action.title) { perform(.explorer(action)) })
            }
        }
        if canShare {
            menu.addItem(.separator())
            if !applications.isEmpty {
                let submenu = NSMenu(title: "Open With")
                for url in applications {
                    let item = Item(title: Self.applicationName(url)) { perform(.openWith(url)) }
                    item.image = Self.applicationIcon(url)
                    submenu.addItem(item)
                }
                submenu.addItem(.separator())
                submenu.addItem(Item(title: "Select Default App…") { perform(.selectDefaultApplication) })
                let item = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
                item.submenu = submenu
                menu.addItem(item)
            }
            menu.addItem(Item(title: "Share") { perform(.share) })
        }
        return menu
    }

    static func selectDefaultApplication(for file: URL, from applications: [URL], in window: NSWindow) async -> URL? {
        let picker = NSPopUpButton()
        picker.setAccessibilityLabel("Default app")
        for application in applications {
            let item = NSMenuItem(title: applicationName(application), action: nil, keyEquivalent: "")
            item.image = applicationIcon(application)
            picker.menu?.addItem(item)
        }
        let current = NSWorkspace.shared.urlForApplication(toOpen: file)
        picker.selectItem(at: current.flatMap { applications.firstIndex(of: $0) } ?? 0)
        picker.sizeToFit()

        let alert = NSAlert()
        alert.messageText = "Select Default App"
        alert.informativeText = "Choose the app macOS should use for all files of the same type as “\(file.lastPathComponent)”."
        alert.accessoryView = picker
        alert.addButton(withTitle: "Set Default")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = picker

        guard await alert.beginSheetModal(for: window) == .alertFirstButtonReturn,
              applications.indices.contains(picker.indexOfSelectedItem) else { return nil }
        return applications[picker.indexOfSelectedItem]
    }

    private static func applicationIcon(_ url: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }

    private static func applicationName(_ url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
    }

    private final class Item: NSMenuItem {
        private let perform: () -> Void

        init(title: String, perform: @escaping () -> Void) {
            self.perform = perform
            super.init(title: title, action: #selector(invoke(_:)), keyEquivalent: "")
            target = self
        }

        required init(coder: NSCoder) { fatalError() }

        @objc private func invoke(_ sender: NSMenuItem) { perform() }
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
        CommandGroup(after: .newItem) {
            actionItems([.newTab, .newFolder])
        }
        CommandGroup(replacing: .saveItem) {
            if actions != nil {
                actionItems([.closeTab])
            } else {
                Button("Close") { NSApp.keyWindow?.performClose(nil) }
                    .keyboardShortcut("w")
                    .disabled(NSApp.keyWindow == nil)
            }
        }
        CommandMenu("Navigate") {
            actionItems(ExplorerAction.navigationActions)
        }
        CommandGroup(after: .pasteboard) {
            actionItems(ExplorerAction.clipboardActions)
        }
        CommandGroup(after: .toolbar) {
            actionItems([.toggleSidebar])
            Divider()
            actionItems(ExplorerAction.detailsSizeActions)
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
@Observable
final class FileClipboard {
    struct Move {
        let generation: Int
        let sources: [URL]
    }

    enum Paste {
        case copy([URL])
        case move(Move)
    }

    private struct PendingCut {
        let generation: Int
        var sources: [URL]
        var inFlight: Set<URL> = []
    }

    static let shared = FileClipboard(pasteboard: .general)

    private let pasteboard: NSPasteboard
    private var pendingCut: PendingCut?
    @ObservationIgnored private var observation: Task<Void, Never>?

    var pendingURLs: Set<URL> { Set(pendingCut?.sources ?? []) }

    init(pasteboard: NSPasteboard) {
        self.pasteboard = pasteboard
    }

    func writePaths(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty else { return false }
        clearPendingCut()
        pasteboard.clearContents()
        return pasteboard.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
    }

    func write(_ urls: [URL], for operation: TransferOperation) -> Bool {
        guard !urls.isEmpty else { return false }
        clearPendingCut()
        let generation = pasteboard.clearContents()
        guard pasteboard.writeObjects(urls.map { $0 as NSURL }) else { return false }
        if operation == .move, generation == pasteboard.changeCount {
            var seen: Set<URL> = []
            pendingCut = PendingCut(generation: generation, sources: urls.filter { seen.insert($0).inserted })
            observation = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !Task.isCancelled, let self, pendingCut != nil else { return }
                    checkGeneration()
                }
            }
        }
        return true
    }

    func beginPaste() -> Paste {
        checkGeneration()
        if let pendingCut {
            let sources = pendingCut.sources.filter { !pendingCut.inFlight.contains($0) }
            self.pendingCut?.inFlight.formUnion(sources)
            return .move(Move(generation: pendingCut.generation, sources: sources))
        }

        let items = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        )
        return .copy(items?.compactMap { ($0 as? NSURL).map { $0 as URL } } ?? [])
    }

    func finish(_ move: Move, succeeded: Set<URL>) {
        checkGeneration()
        guard pendingCut?.generation == move.generation else { return }
        pendingCut?.sources.removeAll { succeeded.contains($0) }
        pendingCut?.inFlight.subtract(move.sources)
        if pendingCut?.sources.isEmpty == true {
            observation?.cancel()
            observation = nil
        }
    }

    private func checkGeneration() {
        if let pendingCut, pendingCut.generation != pasteboard.changeCount {
            clearPendingCut()
        }
    }

    private func clearPendingCut() {
        observation?.cancel()
        observation = nil
        pendingCut = nil
    }
}

struct BrowserInputAliases: NSViewRepresentable {
    private enum SideButton: Int {
        case back = 3
        case forward = 4
    }

    private let quickLook: QuickLookPreview?
    private let windowChanged: (NSWindow?) -> Void
    private let handle: (ExplorerAction, NSEvent.EventType) -> Bool

    init(
        quickLook: QuickLookPreview? = nil,
        windowChanged: @escaping (NSWindow?) -> Void = { _ in },
        handle: @escaping (ExplorerAction, NSEvent.EventType) -> Bool
    ) {
        self.quickLook = quickLook
        self.windowChanged = windowChanged
        self.handle = handle
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.windowChanged = windowChanged
        let coordinator = context.coordinator
        coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .otherMouseUp, .scrollWheel]) { [weak view, weak coordinator, weak quickLook] event in
            if quickLook?.handleKey(event) == true { return nil }
            guard let window = view?.window, event.window === window else { return event }
            if event.type == .scrollWheel {
                guard event.modifierFlags.contains(.shift), event.scrollingDeltaX == 0,
                      event.scrollingDeltaY != 0, let content = window.contentView,
                      let hit = content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow),
                      let scroll = hit.enclosingScrollView, let document = scroll.documentView,
                      document.frame.width > scroll.contentSize.width else { return event }
                let clip = scroll.contentView
                var bounds = clip.bounds
                let scale = event.hasPreciseScrollingDeltas ? 1 : scroll.horizontalLineScroll
                bounds.origin.x -= event.scrollingDeltaY * scale
                clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
                scroll.reflectScrolledClipView(clip)
                return nil
            }
            if event.type == .otherMouseUp {
                guard let button = SideButton(rawValue: event.buttonNumber) else { return event }
                let action: ExplorerAction = button == .back ? .back : .forward
                return coordinator?.handle?(action, event.type) == true ? nil : event
            }

            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                .subtracting([.capsLock, .function, .numericPad])
            let key = event.charactersIgnoringModifiers?.lowercased()
            if modifiers == .command, key == "t" || key == "w" {
                let action: ExplorerAction = key == "t" ? .newTab : .closeTab
                return coordinator?.handle?(action, event.type) == true ? nil : event
            }
            if modifiers == .command, key == "f" {
                return coordinator?.handle?(.find, event.type) == true ? nil : event
            }
            if modifiers == .command, key == "l" {
                return coordinator?.handle?(.editPath, event.type) == true ? nil : event
            }
            if modifiers.isEmpty, event.keyCode == UInt16(kVK_Escape) {
                return coordinator?.handle?(.clearSearch, event.type) == true ? nil : event
            }
            guard !(window.firstResponder is NSTextView) else { return event }

            let action: ExplorerAction
            if modifiers == .option, key == "d" {
                action = .editPath
            } else if modifiers.isEmpty, event.keyCode == UInt16(kVK_Space) {
                guard !event.isARepeat else { return event }
                action = .quickLook
            } else if modifiers.isEmpty, event.keyCode == UInt16(kVK_F2) {
                action = .rename
            } else if modifiers.isEmpty, event.keyCode == UInt16(kVK_Delete) {
                action = .back
            } else if modifiers == .command, event.keyCode == UInt16(kVK_Delete) {
                action = .trash
            } else if modifiers == .command, key == "c" {
                action = .copyFiles
            } else if modifiers == [.command, .shift], key == "c" {
                action = .copyPath
            } else if modifiers == [.command, .shift], key == "n" {
                guard !event.isARepeat else { return event }
                action = .newFolder
            } else if modifiers == .command, key == "x" {
                action = .cutFiles
            } else if modifiers == .command, key == "v" {
                action = .pasteFiles
            } else if modifiers == .command, key == "-" {
                action = .decreaseDetailsSize
            } else if (modifiers == .command && (key == "=" || key == "+"))
                        || (modifiers == [.command, .shift] && event.characters == "+") {
                action = .increaseDetailsSize
            } else {
                return event
            }
            return coordinator?.handle?(action, event.type) == true ? nil : event
        }
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.windowChanged = windowChanged
        context.coordinator.handle = handle
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
    }

    final class MonitorView: NSView {
        var windowChanged: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            windowChanged?(window)
        }
    }

    final class Coordinator {
        var monitor: Any?
        var handle: ((ExplorerAction, NSEvent.EventType) -> Bool)?
    }
}
