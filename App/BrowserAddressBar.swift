import AppKit
import SwiftUI

struct BrowserAddressBar: View {
    let tabs: BrowserTabs
    @Binding var pathDraft: String?
    let pathFocusRequest: UUID
    let chromeAnimation: Animation?
    let editPath: () -> Void
    let restorePath: () -> Void
    let follow: (Task<Void, Never>?) -> Void
    let activate: (FileEntry) -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var session: BrowserSession { tabs.active }

    var body: some View {
        let session = self.session
        return ZStack {
            if let pathDraft {
                AddressEditor(
                    path: pathDraft,
                    focusRequest: pathFocusRequest,
                    change: { path in
                        if session === self.session, self.pathDraft != nil { self.pathDraft = path }
                    },
                    submit: {
                        guard session === self.session, let draft = self.pathDraft else { return }
                        follow(session.visit(path: draft))
                    },
                    cancel: {
                        if session === self.session { restorePath() }
                    }
                )
                .padding(.horizontal, 4)
                .modifier(BrowserFieldFrame(isFocused: true))
                .id(session.id)
            } else {
                let scope = session.itemScope
                Breadcrumbs(session: session, visit: { ancestor in
                    if session === self.session { follow(session.visit(ancestor)) }
                }, edit: editPath, open: { entry in
                    guard session === self.session, scope == session.itemScope else { return }
                    activate(entry)
                })
                .id(scope)
                .background {
                    let shape = RoundedRectangle(cornerRadius: BrowserChrome.cornerRadius)
                    if #available(macOS 26, *), !reduceTransparency {
                        shape.fill(.clear).glassEffect(.regular, in: shape)
                    } else {
                        shape.fill(.quaternary)
                            .overlay(shape.strokeBorder(Color(nsColor: .separatorColor)))
                    }
                }
            }
        }
        .frame(height: 30)
        .animation(chromeAnimation, value: pathDraft != nil)
    }
}

private struct Breadcrumbs: View {
    let session: BrowserSession
    private var directory: URL? { session.directory }
    let visit: (URL) -> Void
    let edit: () -> Void
    let open: (FileEntry) -> Void

    private let iconWidth: CGFloat = 18
    private let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    private let spacing: CGFloat = 4
    private let overflowWidth: CGFloat = 34
    private let editWidth: CGFloat = 28
    private let chevronWidth: CGFloat = 18
    private let segmentPadding: CGFloat = 4
    private let horizontalPadding: CGFloat = 4

    var body: some View {
        let parents = directory.map(ancestorURLs) ?? []
        let start = directory.flatMap { FolderSymbols.icons[$0.path] } != nil
            ? parents.count
            : parents.lastIndex { FolderSymbols.icons[$0.path] != nil } ?? 0
        let ancestors = Array(parents.dropFirst(start))
        GeometryReader { geometry in
            let hiddenCount = hiddenAncestorCount(ancestors, width: geometry.size.width)
            let overflow = hiddenCount > 0 ? overflowWidth + spacing : 0
            let labelSpace = max(0, geometry.size.width - reservedWidth - overflow)
            HStack(spacing: spacing) {
                if hiddenCount > 0 {
                    overflowMenu(parents.prefix(start + hiddenCount))
                }
                ForEach(ancestors.dropFirst(hiddenCount), id: \.self) { ancestor in
                    pathButton(ancestor, current: false, parents: parents.prefix(start))
                    contentsButton(ancestor, parents: parents.prefix(start))
                }
                if let directory {
                    pathButton(directory, current: true, parents: parents.prefix(start))
                        .frame(width: min(currentLabelWidth, labelSpace) + 2 * segmentPadding)
                    contentsButton(directory, parents: parents.prefix(start))
                }
                Button(action: edit) {
                    Color.clear
                        .frame(minWidth: editWidth, maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(ExplorerAction.editPath.tooltip)
                .accessibilityLabel("Edit Path")
                .accessibilityIdentifier("edit-path")
            }
            .padding(.horizontal, horizontalPadding)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(directory.map { "Address \($0.path)" } ?? "Address")
        .accessibilityIdentifier("explorer-address")
    }

    private func pathButton(_ url: URL, current: Bool, parents: ArraySlice<URL>) -> some View {
        let icon = FolderSymbols.icons[url.path]
        return Button {
            if current { edit() } else { visit(url) }
        } label: {
            Group {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(BrowserChrome.icon)
                        .frame(width: iconWidth)
                } else {
                    Text(folderName(url))
                        .font(Font(font).weight(current ? .semibold : .regular))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: !current, vertical: false)
                }
            }
            .padding(.horizontal, segmentPadding)
            .frame(height: 24)
            .modifier(HoverHighlight(color: .blue))
        }
        .buttonStyle(.plain)
        .help(url.path)
        .accessibilityLabel(current ? "Edit path for \(folderName(url))" : "Go to \(folderName(url))")
        .accessibilityIdentifier(current ? "breadcrumb-current-folder" : "breadcrumb-\(url.path)")
        .contextMenu {
            if icon != nil {
                ForEach(parents.reversed(), id: \.self) { parent in
                    Button { visit(parent) } label: { Text(verbatim: folderName(parent)) }
                }
            }
        }
    }

    private func contentsButton(_ folder: URL, parents: ArraySlice<URL>) -> some View {
        FolderContentsButton(session: session, folder: folder, name: folderName(folder), open: open) { dismiss in
            if FolderSymbols.icons[folder.path] != nil, !parents.isEmpty {
                Menu("Parent Folders") {
                    ForEach(parents.reversed(), id: \.self) { parent in
                        Button {
                            dismiss()
                            visit(parent)
                        } label: {
                            Text(verbatim: folderName(parent))
                        }
                        .help(parent.path)
                    }
                }
                .menuStyle(.borderlessButton)
                .padding(10)
                Divider()
            }
        }
            .frame(width: chevronWidth)
    }

    private func overflowMenu(_ ancestors: ArraySlice<URL>) -> some View {
        Menu {
            ForEach(ancestors, id: \.self) { ancestor in
                Button { visit(ancestor) } label: { Text(verbatim: folderName(ancestor)) }
                    .help(ancestor.path)
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .frame(width: overflowWidth)
        .help("Hidden Ancestors")
        .accessibilityLabel("Hidden Ancestors")
        .accessibilityIdentifier("breadcrumb-overflow")
    }

    private func folderName(_ url: URL) -> String {
        if url.path == FolderSymbols.home { return "Home" }
        return url.path == "/" ? "/" : url.lastPathComponent
    }

    private func ancestorURLs(_ directory: URL) -> [URL] {
        var parent = URL(fileURLWithPath: "/", isDirectory: true)
        return directory.pathComponents.dropLast().map { component in
            if component != "/" { parent = parent.appending(component: component, directoryHint: .isDirectory) }
            return parent
        }
    }

    private var reservedWidth: CGFloat {
        2 * horizontalPadding + 2 * segmentPadding + editWidth + chevronWidth + 2 * spacing
    }

    private var currentLabelWidth: CGFloat {
        guard let directory else { return 0 }
        if FolderSymbols.icons[directory.path] != nil { return iconWidth }
        let currentFont = NSFont.systemFont(ofSize: font.pointSize, weight: .semibold)
        return min(labelWidth(folderName(directory), font: currentFont) + 2, 150)
    }

    private func hiddenAncestorCount(_ ancestors: [URL], width: CGFloat) -> Int {
        let availableWidth = width - reservedWidth - currentLabelWidth
        let widths = ancestors.map { url in
            let width = FolderSymbols.icons[url.path] == nil ? labelWidth(folderName(url), font: font) : iconWidth
            return width + 2 * segmentPadding + chevronWidth + 2 * spacing
        }
        if widths.reduce(0, +) <= availableWidth { return 0 }
        var remainingWidth = availableWidth - overflowWidth - spacing
        var hiddenCount = ancestors.count
        for segmentWidth in widths.reversed() {
            guard segmentWidth <= remainingWidth else { break }
            remainingWidth -= segmentWidth
            hiddenCount -= 1
        }
        return hiddenCount
    }

    private func labelWidth(_ name: String, font: NSFont) -> CGFloat {
        ceil((name as NSString).size(withAttributes: [.font: font]).width)
    }
}

private struct FolderContentsButton<Parents: View>: View {
    let session: BrowserSession
    let folder: URL
    let name: String
    let open: (FileEntry) -> Void
    @ViewBuilder let parents: (@escaping () -> Void) -> Parents
    @State private var presented = false

    var body: some View {
        Button { presented.toggle() } label: {
            Image(systemName: presented ? "chevron.down" : "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(presented ? BrowserChrome.icon : Color.secondary)
                .frame(maxWidth: .infinity, minHeight: 24)
                .modifier(HoverHighlight(color: .blue))
        }
        .buttonStyle(.plain)
        .help(folder.path)
        .accessibilityLabel("Show contents of \(name)")
        .accessibilityIdentifier("breadcrumb-contents-\(folder.path)")
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            VStack(spacing: 0) {
                parents { presented = false }
                BreadcrumbItems(session: session, folder: folder) { entry in
                    presented = false
                    open(entry)
                }
            }
            .frame(width: 264)
        }
    }
}

private struct BreadcrumbItems: View {
    let session: BrowserSession
    let folder: URL
    let open: (FileEntry) -> Void
    @State private var result: Result<[FileEntry], Error>?

    var body: some View {
        Group {
            switch result {
            case nil:
                ProgressView("Loading items…").controlSize(.small).padding()
            case .failure(let error):
                Text(error.localizedDescription).padding()
            case .success(let items) where items.isEmpty:
                Text("This folder is empty").foregroundStyle(.secondary).padding()
            case .success(let items):
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            Button { open(item) } label: {
                                HStack(spacing: 8) {
                                    FileEntryIcon(entry: item).accessibilityHidden(true)
                                    Text(item.name).lineLimit(1).truncationMode(.middle)
                                    if item.url == session.directory {
                                        Spacer()
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(BrowserChrome.icon)
                                            .accessibilityHidden(true)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                                .modifier(HoverHighlight(color: .blue))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(item.url == session.directory ? .isSelected : [])
                            .help(item.name)
                        }
                    }
                }
                .frame(height: CGFloat(min(items.count, 11)) * 28)
                .padding(6)
            }
        }
        .task {
            do {
                let items = try await session.breadcrumbItems(in: folder)
                if !Task.isCancelled { result = .success(items) }
            } catch {
                if !Task.isCancelled { result = .failure(error) }
            }
        }
    }
}

private struct AddressEditor: NSViewRepresentable {
    let path: String
    let focusRequest: UUID
    let change: (String) -> Void
    let submit: () -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator
        field.placeholderString = "Path"
        field.setAccessibilityLabel("Path")
        field.setAccessibilityIdentifier("explorer-path")
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.cell?.isScrollable = true
        field.cell?.usesSingleLineMode = true
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.editor = self
        if field.currentEditor() == nil, field.stringValue != path { field.stringValue = path }
        field.focusRequest = focusRequest
        field.focusIfRequested()
    }

    final class Field: NSTextField {
        var focusRequest: UUID?
        private var appliedFocusRequest: UUID?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            focusIfRequested()
        }

        func focusIfRequested() {
            guard let focusRequest, appliedFocusRequest != focusRequest, window != nil else { return }
            appliedFocusRequest = focusRequest
            if let editor = currentEditor() {
                editor.selectAll(nil)
            } else {
                selectText(nil)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var editor: AddressEditor?

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            editor?.change(field.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline(_:)):
                editor?.change(textView.string)
                editor?.submit()
            case #selector(NSResponder.cancelOperation(_:)):
                editor?.cancel()
            default:
                return false
            }
            return true
        }
    }
}
