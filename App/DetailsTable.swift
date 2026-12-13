import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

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
            if let entry = singleEntry(in: urls) { activate(entry) }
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
                FileEntryIcon(entry: entry, size: size.iconSize)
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
        guard let root else { return folder.path }
        let rootComponents = root.pathComponents
        let folderComponents = folder.pathComponents
        guard folderComponents.starts(with: rootComponents) else { return folder.path }
        return ([root.lastPathComponent] + folderComponents.dropFirst(rootComponents.count)).joined(separator: " › ")
    }

    static func fitColumn(_ index: Int, in table: NSTableView, session: BrowserSession, size: DetailsSize, compact: Bool) {
        let column = table.tableColumns[index]
        let label: (FileEntry) -> String
        switch index {
        case 0: label = { $0.name }
        case 1 where session.search != nil:
            let root = session.directory
            label = { containingFolderLabel($0.containingFolder, root: root) }
        case table.numberOfColumns - 3: label = { modifiedLabel($0, compact: compact) }
        case table.numberOfColumns - 2: label = { $0.kind }
        case table.numberOfColumns - 1: label = { sizeLabel($0) }
        default: return
        }
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size.fontSize ?? NSFont.systemFontSize)]
        let textWidth = session.rows.reduce(CGFloat.zero) { width, entry in
            max(width, (label(entry) as NSString).size(withAttributes: attributes).width)
        }
        let iconWidth = index == 0 ? size.iconSize + 6 : 0
        let width = ceil(textWidth + iconWidth + 16)
        column.width = min(column.maxWidth, max(column.minWidth, width))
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
    var size: CGFloat = 16
    var showsPreview = false

    @Environment(\.displayScale) private var scale
    @State private var rendered: RenderedIcon?

    private struct RenderedIcon {
        let key: String
        let image: NSImage
    }

    private static let folderIcon = NSWorkspace.shared.icon(for: .folder)
    private static let fileIcon = NSWorkspace.shared.icon(for: .item)
    private static let icons: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 512
        return cache
    }()
    private static let previews: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    var body: some View {
        let fileKey = "\(entry.url.absoluteString)\0\(entry.modified?.timeIntervalSinceReferenceDate ?? 0)\0\(entry.size ?? -1)"
        let previewKey = "\(fileKey)\0\(size)\0\(scale)"
        let key = showsPreview ? previewKey : fileKey
        let fallback = entry.isFolder ? Self.folderIcon : Self.fileIcon
        let current = rendered?.key == key ? rendered?.image : nil
        let cachedPreview = showsPreview ? Self.previews.object(forKey: previewKey as NSString) : nil
        let image = current ?? cachedPreview ?? Self.icons.object(forKey: fileKey as NSString) ?? fallback
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .task(id: key) {
                guard !Task.isCancelled else { return }
                if let cached = cachedPreview {
                    rendered = RenderedIcon(key: key, image: cached)
                    return
                }

                let icon = await Self.nativeIcon(at: entry.url, key: fileKey)
                guard !Task.isCancelled else { return }
                rendered = RenderedIcon(key: key, image: icon)

                guard showsPreview, canShowThumbnail,
                      let preview = await thumbnail(), !Task.isCancelled else { return }
                let pixels = Int((size * scale).rounded(.up))
                Self.previews.setObject(preview, forKey: previewKey as NSString, cost: pixels * pixels * 4)
                rendered = RenderedIcon(key: key, image: preview)
            }
    }

    private var canShowThumbnail: Bool {
        guard entry.isRegularFile, let type = UTType(filenameExtension: entry.url.pathExtension) else { return false }
        return [.image, .audiovisualContent, .compositeContent, .rtf].contains { type.conforms(to: $0) }
    }

    private static func nativeIcon(at url: URL, key: String) async -> NSImage {
        if let cached = icons.object(forKey: key as NSString) { return cached }
        let icon = await Task.detached(priority: .utility) {
            NSWorkspace.shared.icon(forFile: url.path)
        }.value
        icons.setObject(icon, forKey: key as NSString)
        return icon
    }

    private func thumbnail() async -> NSImage? {
        let generator = QLThumbnailGenerator.shared
        let request = QLThumbnailGenerator.Request(fileAt: entry.url, size: CGSize(width: size, height: size), scale: scale,
                                                   representationTypes: .thumbnail)
        return await withTaskCancellationHandler {
            guard !Task.isCancelled else { return nil }
            return try? await generator.generateBestRepresentation(for: request).nsImage
        } onCancel: {
            generator.cancel(request)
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
