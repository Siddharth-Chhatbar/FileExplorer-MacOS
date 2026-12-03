import AppKit
import SwiftUI

struct DetailsTable: View {
    @Bindable var session: BrowserSession
    let pendingCut: Set<URL>
    let isVisible: Bool
    let activate: (FileEntry) -> Void

    var body: some View {
        ScrollViewReader { scroll in
            table
                .onChange(of: session.renameDraft?.source) { _, source in
                    if isVisible, let source { scroll.scrollTo(source) }
                }
        }
    }

    private var table: some View {
        Table(session.rows, selection: $session.selection, sortOrder: sortOrder) {
            TableColumn("Name", sortUsing: EntrySort(column: .name)) { entry in
                nameCell(for: entry)
            }
            .width(min: 160, ideal: 320)
            if session.search != nil {
                TableColumn("Containing Folder") { entry in
                    let path = entry.containingFolder.path
                    Text(path)
                        .truncationMode(.head)
                        .help(path)
                        .opacity(opacity(for: entry))
                        .accessibilityIdentifier("search-containing-folder")
                }
                .width(min: 140, ideal: 220)
            }
            TableColumn("Date Modified", sortUsing: EntrySort(column: .modified)) { entry in
                Text(entry.modified?.formatted(.dateTime.year().month().day().hour().minute()) ?? "")
                    .opacity(opacity(for: entry))
            }
            .width(min: 140, ideal: 170)
            TableColumn("Type", sortUsing: EntrySort(column: .kind)) { entry in
                Text(entry.kind)
                    .opacity(opacity(for: entry))
            }
            .width(min: 80, ideal: 120)
            TableColumn("Size", sortUsing: EntrySort(column: .size)) { entry in
                Text(entry.size.map { Int64($0).formatted(.byteCount(style: .file)) } ?? "")
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .opacity(opacity(for: entry))
            }
            .width(min: 64, ideal: 84)
        }
        .accessibilityLabel("Folder contents")
        .accessibilityIdentifier("folder-contents")
        .contextMenu(forSelectionType: URL.self) { urls in
            if let entry = singleEntry(in: urls) {
                Button("Open") { activate(entry) }
            }
        } primaryAction: { urls in
            if let entry = singleEntry(in: urls) { activate(entry) }
        }
    }

    @ViewBuilder
    private func nameCell(for entry: FileEntry) -> some View {
        if isVisible, let draft = session.renameDraft, draft.source == entry.url {
            HStack(spacing: 5) {
                FileEntryIcon(entry: entry)
                    .accessibilityHidden(true)
                RenameField(draft: draft, submit: { session.submitRename(draft) }, cancel: session.cancelRename)
                    .id(ObjectIdentifier(draft))
                    .frame(height: 20)
            }
        } else {
            Label {
                Text(entry.name)
            } icon: {
                FileEntryIcon(entry: entry)
            }
            .opacity(opacity(for: entry))
            .accessibilityValue(pendingCut.contains(entry.url) ? "Pending move" : "")
            .accessibilityIdentifier(entry.name)
        }
    }

    private func opacity(for entry: FileEntry) -> Double {
        pendingCut.contains(entry.url) ? 0.5 : 1
    }

    private var sortOrder: Binding<[EntrySort]> {
        Binding {
            [session.sort]
        } set: { comparators in
            if let sort = comparators.first { session.applySort(sort) }
        }
    }

    private func singleEntry(in urls: Set<URL>) -> FileEntry? {
        guard urls.count == 1, let url = urls.first else { return nil }
        return session.rows.first { $0.url == url }
    }
}

struct FileEntryIcon: View {
    let entry: FileEntry

    var body: some View {
        Image(systemName: entry.isFolder ? "folder.fill" : "doc")
            .foregroundStyle(entry.isFolder ? Color.accentColor : Color.secondary)
    }
}

struct RenameField: NSViewRepresentable {
    let draft: BrowserSession.RenameDraft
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
        field.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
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
