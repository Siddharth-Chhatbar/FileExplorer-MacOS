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
    case addToFavorites, toggleSidebar, toggleDetailsPane
    case copyPath, copyCurrentFolderPath
    case refresh, newFolder, openInTerminal, openInCodeEditor, properties, share

    static let navigationActions: [Self] = [.back, .forward, .parent, .refresh, .editPath, .find, .open, .quickLook, .rename, .trash, .addToFavorites, .properties]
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

    var title: String { metadata.title }
    var icon: String { metadata.icon }
    var shortcut: KeyboardShortcut? { metadata.shortcut }

    private var metadata: (title: String, icon: String, shortcut: KeyboardShortcut?) {
        switch self {
        case .back: ("Back", "chevron.left", KeyboardShortcut(.leftArrow, modifiers: .option))
        case .forward: ("Forward", "chevron.right", KeyboardShortcut(.rightArrow, modifiers: .option))
        case .parent: ("Enclosing Folder", "arrow.up", KeyboardShortcut(.upArrow, modifiers: .option))
        case .editPath: ("Edit Path", "location", KeyboardShortcut("l", modifiers: .command))
        case .find: ("Find", "magnifyingglass", KeyboardShortcut("f", modifiers: .command))
        case .clearSearch: ("Close Search", "xmark.circle.fill", KeyboardShortcut(.escape, modifiers: []))
        case .open: ("Open", "arrow.up.right", KeyboardShortcut(.return, modifiers: []))
        case .quickLook: ("Quick Look", "eye", KeyboardShortcut(.space, modifiers: []))
        case .rename: ("Rename", "pencil", KeyboardShortcut(KeyEquivalent(Character(Unicode.Scalar(NSF2FunctionKey)!)), modifiers: []))
        case .trash: ("Move to Trash", "trash", KeyboardShortcut(.delete, modifiers: .command))
        case .copyFiles: ("Copy Files", "doc.on.doc", KeyboardShortcut("c", modifiers: .command))
        case .copyPath: ("Copy Path", "doc.text", KeyboardShortcut("c", modifiers: [.command, .shift]))
        case .copyCurrentFolderPath: ("Copy Current Folder Path", "doc.text", nil)
        case .refresh: ("Refresh", "arrow.clockwise", KeyboardShortcut("r", modifiers: .command))
        case .newFolder: ("New Folder", "folder.badge.plus", KeyboardShortcut("n", modifiers: [.command, .shift]))
        case .openInTerminal: ("Open in Terminal", "terminal", nil)
        case .openInCodeEditor: ("Open in Code Editor", "chevron.left.forwardslash.chevron.right", nil)
        case .cutFiles: ("Cut Files", "scissors", KeyboardShortcut("x", modifiers: .command))
        case .pasteFiles: ("Paste Files", "clipboard", KeyboardShortcut("v", modifiers: .command))
        case .newTab: ("New Tab", "plus", KeyboardShortcut("t", modifiers: .command))
        case .closeTab: ("Close Tab", "xmark", KeyboardShortcut("w", modifiers: .command))
        case .increaseDetailsSize: ("Increase Details Size", "plus.magnifyingglass", KeyboardShortcut("+", modifiers: .command))
        case .decreaseDetailsSize: ("Decrease Details Size", "minus.magnifyingglass", KeyboardShortcut("-", modifiers: .command))
        case .toggleSidebar: ("Toggle Sidebar", "sidebar.left", KeyboardShortcut("b", modifiers: .command))
        case .toggleDetailsPane: ("Toggle Details Pane", "sidebar.right", KeyboardShortcut("i", modifiers: [.command, .option]))
        case .addToFavorites: ("Add to Favorites", "star", nil)
        case .properties: ("Properties", "info.circle", KeyboardShortcut("i", modifiers: .command))
        case .share: ("Share", "square.and.arrow.up", nil)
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

        @MainActor var title: String {
            switch self {
            case let .explorer(action): action.title
            case let .openWith(url): FileContextActions.applicationName(url)
            case .selectDefaultApplication: "Select Default App…"
            case .share: "Share"
            }
        }

        @MainActor var icon: NSImage? {
            guard case let .openWith(url) = self else { return nil }
            return FileContextActions.applicationIcon(url)
        }
    }

    private enum Entry {
        case button(Action)
        case separator
        case submenu(String, [Entry])
    }

    private let entries: [Entry]
    private let perform: (Action) -> Void

    init?(
        context: CommandTargets,
        applications: [URL],
        available: (ExplorerAction, CommandTargets) -> Bool,
        perform: @escaping (Action) -> Void
    ) {
        let groups = context.count == 0 ? ExplorerAction.folderContextGroups : ExplorerAction.fileContextGroups
        var entries: [Entry] = []
        for group in groups {
            let actions = group.filter { available($0, context.forAction($0)) }
            guard !actions.isEmpty else { continue }
            if !entries.isEmpty { entries.append(.separator) }
            entries += actions.map { .button(.explorer($0)) }
        }
        guard !entries.isEmpty else { return nil }
        if context.single?.isFolder == false {
            entries.append(.separator)
            if !applications.isEmpty {
                var choices = applications.map { Entry.button(.openWith($0)) }
                choices.append(.separator)
                choices.append(.button(.selectDefaultApplication))
                entries.append(.submenu("Open With", choices))
            }
            if available(.share, context.forAction(.share)) {
                entries.append(.button(.share))
            }
        }
        if available(.properties, context.forAction(.properties)) {
            entries.append(.separator)
            entries.append(.button(.explorer(.properties)))
        }
        self.entries = entries
        self.perform = perform
    }

    var buttons: some View { Buttons(entries: entries, perform: perform) }

    private struct Buttons: View {
        let entries: [Entry]
        let perform: (Action) -> Void

        var body: some View {
            ForEach(entries.indices, id: \.self) { index in
                switch entries[index] {
                case let .button(action):
                    Button {
                        perform(action)
                    } label: {
                        if let icon = action.icon {
                            Label { Text(action.title) } icon: { Image(nsImage: icon) }
                                .labelStyle(.titleAndIcon)
                        } else {
                            Text(action.title)
                        }
                    }
                case .separator:
                    Divider()
                case let .submenu(title, children):
                    Menu(title) { Buttons(entries: children, perform: perform) }
                }
            }
        }
    }

    var menu: NSMenu { menu(for: entries, title: "") }

    private func menu(for entries: [Entry], title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        for entry in entries {
            switch entry {
            case let .button(action):
                let item = Item(title: action.title) { perform(action) }
                item.image = action.icon
                menu.addItem(item)
            case .separator:
                menu.addItem(.separator())
            case let .submenu(title, children):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.submenu = self.menu(for: children, title: title)
                menu.addItem(item)
            }
        }
        return menu
    }

    static func defaultApplicationChoices(for file: URL, from applications: [URL]) -> (items: [NSMenuItem], selectedIndex: Int) {
        let current = NSWorkspace.shared.urlForApplication(toOpen: file)
        let items = applications.map { application in
            let item = NSMenuItem(title: applicationName(application), action: nil, keyEquivalent: "")
            item.image = applicationIcon(application)
            return item
        }
        let selectedIndex = current.flatMap { applications.firstIndex(of: $0) } ?? 0
        return (items, selectedIndex)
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
    @Environment(\.openSettings) private var openSettings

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
        CommandMenu("Settings") {
            Button("Open Settings…") { openSettings() }
        }
        CommandGroup(after: .pasteboard) {
            actionItems(ExplorerAction.clipboardActions)
        }
        CommandGroup(after: .toolbar) {
            actionItems([.toggleSidebar, .toggleDetailsPane])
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

extension NSEvent {
    func typeSelectCharacters(acceptingSpace: Bool = true) -> String? {
        guard type == .keyDown,
              modifierFlags.intersection([.command, .control, .option]).isEmpty,
              let characters, !characters.isEmpty else { return nil }
        if !acceptingSpace, characters.allSatisfy(\.isWhitespace) { return nil }
        let printable = characters.unicodeScalars.allSatisfy { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .surrogate, .privateUse, .unassigned, .lineSeparator, .paragraphSeparator:
                false
            default:
                true
            }
        }
        return printable ? characters : nil
    }
}

struct BrowserInputAliases: NSViewRepresentable {
    private enum SideButton: Int {
        case back = 3
        case forward = 4
    }

    private let quickLook: QuickLookPreview?
    private let windowChanged: (NSWindow?) -> Void
    private let handleSpace: () -> Bool
    private let handle: (ExplorerAction, NSEvent.EventType) -> Bool

    init(
        quickLook: QuickLookPreview? = nil,
        windowChanged: @escaping (NSWindow?) -> Void = { _ in },
        handleSpace: @escaping () -> Bool = { false },
        handle: @escaping (ExplorerAction, NSEvent.EventType) -> Bool
    ) {
        self.quickLook = quickLook
        self.windowChanged = windowChanged
        self.handleSpace = handleSpace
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
                if coordinator?.handleSpace?() == true { return nil }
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
        context.coordinator.handleSpace = handleSpace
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
        var handleSpace: (() -> Bool)?
        var handle: ((ExplorerAction, NSEvent.EventType) -> Bool)?
    }
}
