import AppKit
import Carbon.HIToolbox
import SwiftUI

extension BrowseLayout.IconSize {
    var tileWidth: CGFloat {
        switch self {
        case .small: 96
        case .medium: 120
        case .large: 156
        }
    }

    var symbolSize: CGFloat {
        switch self {
        case .small: 24
        case .medium: 42
        case .large: 66
        }
    }
}

struct IconGrid: View {
    let session: BrowserSession
    let size: BrowseLayout.IconSize
    let pendingCut: Set<URL>
    let focusRequest: UUID?
    let isFocused: Bool
    let previewedSelection: URL?
    let columnsChanged: (Int) -> Void
    let mayTakeFocus: () -> Bool
    let focusChanged: (Bool) -> Void
    let takeFocus: () -> Void
    let activate: () -> Void
    let contextActions: (Set<URL>, URL?) -> FileContextActions?

    @State private var anchor: URL?
    @State private var lead: URL?

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 620
            let inset: CGFloat = compact ? 2 : 4
            let spacing: CGFloat = 6
            let availableWidth = max(0, geometry.size.width - 2 * inset)
            let preferredWidth = size.tileWidth - min(12, max(0, (740 - geometry.size.width) / 10))
            let columnCount = max(1, Int((availableWidth + spacing) / (preferredWidth + spacing)))
            let columns = Array(repeating: GridItem(.flexible(minimum: 1), spacing: spacing), count: columnCount)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVGrid(columns: columns, spacing: spacing) {
                        ForEach(session.rows) { entry in
                            tile(for: entry)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.horizontal, inset)
                    .padding(.vertical, compact ? 8 : 12)
                }
                .contextMenu {
                    if let actions = contextActions([], nil) { actions.buttons }
                }
                .overlayPreferenceValue(FileTileFrames.self) { anchors in
                    GeometryReader { geometry in
                        FilePaneDrag(
                            session: session,
                            tileFrames: anchors.map { url, tile in
                                FileItemFrame(url: url, rect: geometry[tile.anchor], isFolder: tile.isFolder)
                            },
                            takeFocus: takeFocus
                        )
                    }
                }
                .onChange(of: session.directory) {
                    anchor = nil
                    lead = nil
                    if let first = session.rows.first { scroll.scrollTo(first.url, anchor: .topLeading) }
                }
                .onChange(of: size, initial: true) {
                    let selection = session.selection
                    guard !selection.isEmpty else { return }
                    let first = selection.count == 1 ? selection.first : session.rows.first { selection.contains($0.url) }?.url
                    if let first { scroll.scrollTo(first) }
                }
                .onChange(of: session.renameDraft?.source) { _, source in
                    if let url = source ?? session.selectedEntry?.url { scroll.scrollTo(url) }
                }
                .onChange(of: columnCount, initial: true) { columnsChanged(columnCount) }
                .onChange(of: previewedSelection) { _, url in
                    guard let url, session.selection.contains(url) else { return }
                    anchor = url
                    lead = url
                    scroll.scrollTo(url)
                }
                .background {
                    GridKeyboard(focusRequest: focusRequest, mayTakeFocus: mayTakeFocus, focusChanged: focusChanged, selectAll: {
                        session.selection = Set(session.rows.lazy.map(\.url))
                    }) { event in
                        let modifiers = event.modifierFlags.intersection([.shift, .command, .option, .control])
                        if modifiers.isEmpty, event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter {
                            activate()
                            return true
                        }
                        guard modifiers.isEmpty || modifiers == .shift else { return false }
                        return moveSelection(key: event.keyCode, extending: modifiers == .shift, columns: columnCount, scroll: scroll)
                    }
                    .frame(width: 0, height: 0)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Folder icons")
        .accessibilityIdentifier("folder-icon-grid")
    }

    private func tile(for entry: FileEntry) -> some View {
        let selected = session.selection.contains(entry.url)
        let focused = isFocused && selected && (lead == entry.url || session.selection.count == 1)
        let cut = pendingCut.contains(entry.url)
        return VStack(spacing: 5) {
            FileEntryIcon(entry: entry, size: size.symbolSize, showsPreview: true)
                .frame(height: size.symbolSize + 6)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: BrowserChrome.cornerRadius)
                            .fill(Color.primary.opacity(0.11))
                            .frame(width: size.symbolSize + 14, height: size.symbolSize + 12)
                            .allowsHitTesting(false)
                    }
                }
                .accessibilityHidden(true)
            if let draft = session.renameDraft, draft.source == entry.url {
                RenameField(draft: draft, submit: { session.submitRename(draft) }, cancel: session.cancelRename)
                    .id(ObjectIdentifier(draft))
                    .frame(height: 20)
                    .padding(.horizontal, 4)
            } else {
                Text(entry.name)
                    .font(.callout)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(focused ? Color(nsColor: .alternateSelectedControlTextColor) : Color.primary)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 5)
                                .fill(Color(nsColor: focused
                                    ? .selectedContentBackgroundColor
                                    : .unemphasizedSelectedContentBackgroundColor))
                                .padding(.horizontal, -4)
                                .padding(.vertical, -1)
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
        .opacity(cut ? 0.5 : 1)
        .padding(5)
        .frame(maxWidth: .infinity)
        .frame(height: size.symbolSize + 53, alignment: .top)
        .modifier(IconTileHover(isSelected: selected))
        .overlay {
            if session.renameDraft?.source != entry.url {
                IconClickSurface { modifiers, count in
                    takeFocus()
                    select(entry.url, extending: modifiers.contains(.shift), toggling: modifiers.contains(.command))
                    if count == 2, modifiers.intersection([.shift, .command]).isEmpty { activate() }
                } makeMenu: {
                    let selection = session.selection
                    return contextActions(selection.contains(entry.url) ? selection : [entry.url], entry.url)?.menu
                }
            }
        }
        .anchorPreference(key: FileTileFrames.self, value: .bounds) {
            [entry.url: FileTileFrames.Tile(anchor: $0, isFolder: entry.isFolder)]
        }
        .help(entry.name)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(entry.name)
        .accessibilityValue(cut ? (selected ? "Selected, pending move" : "Pending move") : (selected ? "Selected" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(entry.name)
        .accessibilityAction {
            takeFocus()
            select(entry.url, extending: false)
        }
        .accessibilityAction(named: Text("Open")) {
            takeFocus()
            select(entry.url, extending: false)
            activate()
        }
    }

    private func select(_ url: URL, extending: Bool, toggling: Bool = false) {
        let rows = session.rows
        let selection = session.selection
        if extending, let start = selectionIndex(preferred: anchor, in: rows),
           let end = rows.firstIndex(where: { $0.url == url }) {
            anchor = rows[start].url
            let range = Set(rows[min(start, end)...max(start, end)].lazy.map(\.url))
            session.selection = toggling ? selection.union(range) : range
        } else if toggling {
            session.selection = selection.symmetricDifference([url])
            anchor = session.selection.contains(url) ? url : nil
        } else {
            session.selection = [url]
            anchor = url
        }
        lead = url
    }

    private func moveSelection(key: UInt16, extending: Bool, columns: Int, scroll: ScrollViewProxy) -> Bool {
        guard let arrow = BrowserArrow(keyCode: key) else { return false }

        let rows = session.rows
        guard !rows.isEmpty else { return true }

        let target: Int
        if let origin = selectionIndex(preferred: lead, in: rows) {
            switch arrow {
            case .up where origin < columns, .down where origin / columns == (rows.count - 1) / columns:
                target = origin
            default:
                target = min(rows.count - 1, max(0, origin + arrow.offset(columns: columns)))
            }
        } else {
            target = 0
        }

        let url = rows[target].url
        select(url, extending: extending)
        scroll.scrollTo(url)
        return true
    }

    private func selectionIndex(preferred: URL?, in rows: [FileEntry]) -> Int? {
        let selected = session.selection
        if let preferred, selected.contains(preferred),
           let index = rows.firstIndex(where: { $0.url == preferred }) {
            return index
        }
        return rows.firstIndex { selected.contains($0.url) }
    }
}

private struct IconTileHover: ViewModifier {
    let isSelected: Bool
    @State private var isHovered = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: BrowserChrome.cornerRadius)
        return content
            .background {
                if isHovered && !isSelected {
                    shape.fill(Color.primary.opacity(0.07))
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if isHovered && !isSelected {
                    shape.strokeBorder(Color.primary.opacity(0.25))
                        .allowsHitTesting(false)
                }
            }
            .onHover { isHovered = $0 }
    }
}

private struct GridKeyboard: NSViewRepresentable {
    let focusRequest: UUID?
    let mayTakeFocus: () -> Bool
    let focusChanged: (Bool) -> Void
    let selectAll: () -> Void
    let handleKey: (NSEvent) -> Bool

    func makeNSView(context: Context) -> KeyboardView { KeyboardView() }

    func updateNSView(_ view: KeyboardView, context: Context) {
        view.focusRequest = focusRequest
        view.mayTakeFocus = mayTakeFocus
        view.focusChanged = focusChanged
        view.selectAllItems = selectAll
        view.handleKey = handleKey
        view.applyFocusRequest()
    }

    final class KeyboardView: NSView {
        var focusRequest: UUID?
        var mayTakeFocus: (() -> Bool)?
        var focusChanged: ((Bool) -> Void)?
        var selectAllItems: (() -> Void)?
        var handleKey: ((NSEvent) -> Bool)?
        private var appliedFocusRequest: UUID?

        override var acceptsFirstResponder: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyFocusRequest()
        }

        override func becomeFirstResponder() -> Bool {
            publishFocus()
            return super.becomeFirstResponder()
        }

        override func resignFirstResponder() -> Bool {
            publishFocus()
            return super.resignFirstResponder()
        }

        override func keyDown(with event: NSEvent) {
            guard window?.firstResponder === self, window?.attachedSheet == nil, handleKey?(event) == true else {
                super.keyDown(with: event)
                return
            }
        }

        override func selectAll(_ sender: Any?) {
            guard window?.firstResponder === self, window?.attachedSheet == nil else { return }
            selectAllItems?()
        }

        func applyFocusRequest() {
            guard let focusRequest, appliedFocusRequest != focusRequest, let window else { return }
            appliedFocusRequest = focusRequest
            Task { @MainActor [weak self, weak window] in
                guard let self, let window, self.window === window,
                      self.focusRequest == focusRequest, window.attachedSheet == nil, mayTakeFocus?() == true else { return }
                window.makeFirstResponder(self)
            }
        }

        private func publishFocus() {
            Task { @MainActor [weak self] in
                guard let self else { return }
                focusChanged?(window?.firstResponder === self)
            }
        }
    }
}

private struct IconClickSurface: NSViewRepresentable {
    let click: (NSEvent.ModifierFlags, Int) -> Void
    let makeMenu: () -> NSMenu?

    func makeNSView(context: Context) -> ClickView { ClickView() }

    func updateNSView(_ view: ClickView, context: Context) {
        view.click = click
        view.makeMenu = makeMenu
    }

    final class ClickView: NSView {
        var click: ((NSEvent.ModifierFlags, Int) -> Void)?
        var makeMenu: (() -> NSMenu?)?

        override func mouseDown(with event: NSEvent) {}

        override func mouseUp(with event: NSEvent) {
            guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
            click?(event.modifierFlags, event.clickCount)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            makeMenu?()
        }
    }
}
