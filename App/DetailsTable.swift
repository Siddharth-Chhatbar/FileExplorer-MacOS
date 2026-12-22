import AppKit
import SwiftUI

enum DetailsSize: Int {
    case small, standard, large, extraLarge

    var fontSize: CGFloat? {
        switch self {
        case .small: 12
        case .standard: nil
        case .large: 15
        case .extraLarge: 17
        }
    }

    var font: Font? { fontSize.map { .system(size: $0) } }

    var iconSize: CGFloat {
        switch self {
        case .small: 14
        case .standard: 16
        case .large: 20
        case .extraLarge: 24
        }
    }

    func adjusted(by step: Int) -> Self? { Self(rawValue: rawValue + step) }
}

struct DetailsSizeMenuItems: View {
    let canPerform: (ExplorerAction) -> Bool
    let perform: (ExplorerAction) -> Void

    var body: some View {
        ForEach(ExplorerAction.detailsSizeActions, id: \.self) { action in
            Button(action.title) { perform(action) }
                .disabled(!canPerform(action))
        }
    }
}

struct DetailsTable: View {
    nonisolated static let compactColumnThreshold: CGFloat = 560
    static let hoverColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? .systemBlue.withAlphaComponent(0.20)
            : .systemBlue.withAlphaComponent(0.10)
    }

    @Bindable var session: BrowserSession
    let size: DetailsSize
    let pendingCut: Set<URL>
    let isVisible: Bool
    let previewedSelection: URL?
    let contextActions: (Set<URL>, URL?) -> FileContextActions?
    let sizeActions: DetailsSizeMenuItems
    let activate: (FileEntry) -> Void

    @State private var usesCompactColumns = false

    var body: some View {
        ScrollViewReader { scroll in
            table
                .id(session.search != nil)
                .transition(.identity)
                .onChange(of: session.renameDraft?.source) { _, source in
                    if isVisible, let source { scroll.scrollTo(source) }
                }
                .onChange(of: previewedSelection) { _, url in
                    if isVisible, let url, session.selection.contains(url) { scroll.scrollTo(url) }
                }
                .onChange(of: session.selectedEntry?.url) { _, url in
                    if isVisible, session.isTypeSelectActive(), let url { scroll.scrollTo(url) }
                }
        }
        .onGeometryChange(for: Bool.self, of: { $0.size.width < Self.compactColumnThreshold }) { usesCompactColumns = $0 }
    }

    private var table: some View {
        Table(session.rows, selection: $session.selection, sortOrder: sortOrder) {
            TableColumn("Name", sortUsing: EntrySort(column: .name)) { entry in
                nameCell(for: entry)
            }
            .width(min: 128, ideal: 220)
            if session.search != nil {
                TableColumn("Containing Folder") { entry in
                    let folder = entry.containingFolder
                    Text(Self.containingFolderLabel(folder, root: session.directory))
                        .font(size.font)
                        .truncationMode(.head)
                        .help(folder.path)
                        .opacity(metadataOpacity(for: entry))
                        .accessibilityLabel(folder.path)
                        .accessibilityIdentifier("search-containing-folder")
                }
                .width(min: 128, ideal: 180)
            }
            TableColumn("Date Modified", sortUsing: EntrySort(column: .modified)) { entry in
                Text(Self.modifiedLabel(entry, compact: usesCompactColumns))
                    .font(size.font)
                    .opacity(metadataOpacity(for: entry))
            }
            .width(min: 140, ideal: 152)
            TableColumn("Type", sortUsing: EntrySort(column: .kind)) { entry in
                Text(entry.kind)
                    .help(entry.kind)
                    .font(size.font)
                    .opacity(metadataOpacity(for: entry))
            }
            .width(min: 80, ideal: 144)
            TableColumn("Size", sortUsing: EntrySort(column: .size)) { entry in
                Text(Self.sizeLabel(entry))
                    .font(size.font)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .opacity(metadataOpacity(for: entry))
            }
            .width(min: 64, ideal: 84)
        }
        .tableStyle(.inset)
        .alternatingRowBackgrounds(.disabled)
        .scrollContentBackground(.hidden)
        .accessibilityLabel("Folder contents")
        .accessibilityIdentifier("folder-contents")
        .contextMenu(forSelectionType: URL.self) { urls in
            if let actions = contextActions(urls, clickedURL(in: urls)) {
                actions.buttons
                Divider()
            }
            sizeActions
        } primaryAction: { urls in
            if let entry = session.listing.singleEntry(in: urls) { activate(entry) }
        }
    }

    private func clickedURL(in urls: Set<URL>) -> URL? {
        guard urls.count > 1, let event = NSApp.currentEvent,
              let window = event.window, window.isKeyWindow, let content = window.contentView else { return nil }
        switch event.type {
        case .rightMouseDown, .rightMouseUp: break
        case .leftMouseDown where event.modifierFlags.contains(.control),
             .leftMouseUp where event.modifierFlags.contains(.control): break
        default: return nil
        }
        let point = event.locationInWindow
        var hit = content.hitTest(content.superview?.convert(point, from: nil) ?? point)
        while let view = hit {
            if let table = view as? NSTableView {
                let index = table.row(at: table.convert(point, from: nil))
                guard session.rows.indices.contains(index) else { return nil }
                let url = session.rows[index].url
                return urls.contains(url) ? url : nil
            }
            hit = view.superview
        }
        return nil
    }

    @ViewBuilder
    private func nameCell(for entry: FileEntry) -> some View {
        if isVisible, let draft = session.renameDraft, draft.source == entry.url {
            HStack(spacing: 5) {
                FileEntryIcon(entry: entry, size: size.iconSize)
                    .accessibilityHidden(true)
                RenameField(draft: draft, fontSize: size.fontSize, submit: { session.submitRename(draft) }, cancel: session.cancelRename)
                    .id(ObjectIdentifier(draft))
                    .frame(height: max(20, size.iconSize + 2))
            }
        } else {
            Label {
                Text(entry.name)
                    .font(size.font)
                    .truncationMode(.tail)
                    .help(entry.name)
            } icon: {
                if isVisible {
                    FileEntryIcon(entry: entry, size: size.iconSize)
                } else {
                    Color.clear.frame(width: size.iconSize, height: size.iconSize)
                }
            }
            .opacity(opacity(for: entry))
            .accessibilityValue(pendingCut.contains(entry.url) ? "Pending move" : "")
            .accessibilityIdentifier(entry.name)
        }
    }

    private func metadataOpacity(for entry: FileEntry) -> Double {
        session.selection.contains(entry.url) ? opacity(for: entry) : min(0.72, opacity(for: entry))
    }

    private func opacity(for entry: FileEntry) -> Double {
        pendingCut.contains(entry.url) ? 0.5 : 1
    }

    private static func modifiedLabel(_ entry: FileEntry, compact: Bool) -> String {
        let style = Date.FormatStyle(date: compact ? .numeric : .abbreviated, time: .shortened)
        return entry.modified?.formatted(style) ?? ""
    }

    private static func sizeLabel(_ entry: FileEntry) -> String {
        entry.size.map { Int64($0).formatted(.byteCount(style: .file)) } ?? ""
    }

    private static func containingFolderLabel(_ folder: URL, root: URL?) -> String {
        containingFolderLabel(folder, rootComponents: root?.pathComponents, rootName: root?.lastPathComponent ?? "")
    }

    private static func containingFolderLabel(_ folder: URL, rootComponents: [String]?, rootName: String) -> String {
        guard let rootComponents else { return folder.path }
        let folderComponents = folder.pathComponents
        guard folderComponents.starts(with: rootComponents) else { return folder.path }
        return ([rootName] + folderComponents.dropFirst(rootComponents.count)).joined(separator: " › ")
    }

    static func fitColumn(_ index: Int, in table: NSTableView, session: BrowserSession, size: DetailsSize, compact: Bool) {
        let column = table.tableColumns[index]
        guard let width = fittedColumnWidth(
            index,
            columnCount: table.numberOfColumns,
            rows: session.rows,
            isSearch: session.search != nil,
            root: session.directory,
            size: size,
            compact: compact
        ) else { return }
        column.width = min(column.maxWidth, max(column.minWidth, width))
    }

    static func fittedColumnWidth(
        _ index: Int,
        columnCount: Int,
        rows: [FileEntry],
        isSearch: Bool,
        root: URL?,
        size: DetailsSize,
        compact: Bool,
        measure: ((String) -> CGFloat)? = nil
    ) -> CGFloat? {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size.fontSize ?? NSFont.systemFontSize)
        ]
        let measureText = measure ?? { ($0 as NSString).size(withAttributes: attributes).width }
        var seenText: Set<String> = []
        var textWidth: CGFloat = 0

        func consider(_ text: String) {
            guard !text.isEmpty, seenText.insert(text).inserted else { return }
            textWidth = max(textWidth, measureText(text))
        }

        switch index {
        case 0:
            if isSearch {
                for entry in rows {
                    consider(entry.name)
                }
            } else {
                for entry in rows where !entry.name.isEmpty {
                    textWidth = max(textWidth, measureText(entry.name))
                }
            }
        case 1 where isSearch:
            let rootComponents = root?.pathComponents
            let rootName = root?.lastPathComponent ?? ""
            var seenFolders: Set<URL> = []
            for entry in rows {
                let folder = entry.containingFolder
                guard seenFolders.insert(folder).inserted else { continue }
                consider(containingFolderLabel(folder, rootComponents: rootComponents, rootName: rootName))
            }
        case columnCount - 3:
            let style = Date.FormatStyle(date: compact ? .numeric : .abbreviated, time: .shortened)
            var seenMinutes: Set<Int64> = []
            for entry in rows {
                guard let modified = entry.modified else { continue }
                let minute = Int64(floor(modified.timeIntervalSinceReferenceDate / 60))
                guard seenMinutes.insert(minute).inserted else { continue }
                consider(modified.formatted(style))
            }
        case columnCount - 2:
            for entry in rows {
                consider(entry.kind)
            }
        case columnCount - 1:
            var seenSizes: Set<Int> = []
            for entry in rows {
                guard let fileSize = entry.size, seenSizes.insert(fileSize).inserted else { continue }
                consider(Int64(fileSize).formatted(.byteCount(style: .file)))
            }
        default:
            return nil
        }

        let iconWidth = index == 0 ? size.iconSize + 6 : 0
        return ceil(textWidth + iconWidth + 16)
    }

    private var sortOrder: Binding<[EntrySort]> {
        Binding {
            [session.sort]
        } set: { comparators in
            if let sort = comparators.first { session.applySort(sort) }
        }
    }
}

struct RenameField: NSViewRepresentable {
    let draft: BrowserSession.RenameDraft
    var fontSize: CGFloat?
    let submit: () -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(draft: draft, submit: submit, cancel: cancel)
    }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.stringValue = draft.text
        field.initialSelection = draft.initialSelection
        field.delegate = context.coordinator
        field.controlSize = .small
        field.font = .systemFont(ofSize: fontSize ?? NSFont.smallSystemFontSize)
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = true
        field.bezelStyle = .squareBezel
        field.cell?.usesSingleLineMode = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel("Rename")
        field.setAccessibilityIdentifier("rename-editor")
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        if let editor = field.currentEditor() as? NSTextView {
            editor.isEditable = draft.isEditing
        }
    }

    final class Field: NSTextField {
        var initialSelection: NSRange?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            Task { @MainActor [weak self, weak window] in
                guard let self, let window, self.window === window, let initialSelection,
                      window.makeFirstResponder(self), let editor = currentEditor() as? NSTextView else { return }
                let length = min(initialSelection.length, editor.string.utf16.count)
                editor.setSelectedRange(NSRange(location: initialSelection.location, length: length))
                self.initialSelection = nil
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        let draft: BrowserSession.RenameDraft
        let submit: () -> Void
        let cancel: () -> Void

        init(draft: BrowserSession.RenameDraft, submit: @escaping () -> Void, cancel: @escaping () -> Void) {
            self.draft = draft
            self.submit = submit
            self.cancel = cancel
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField {
                draft.edit(field.stringValue)
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline(_:)):
                draft.edit(textView.string)
                submit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                if draft.isEditing { cancel() }
                return true
            default:
                return false
            }
        }
    }
}
