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
    let previewedSelection: URL?
    let columnsChanged: (Int) -> Void
    let focus: Focus
    let contextActions: (Set<URL>, URL?) -> FileContextActions?

    struct Focus {
        let request: UUID?
        let isFocused: Bool
        let mayTakeFocus: () -> Bool
        let changed: (Bool) -> Void
        let takeFocus: () -> Void
        let activate: () -> Void
    }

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
                .overlayPreferenceValue(FileTileFrames.self) { anchors in
                    GeometryReader { geometry in
                        let frames = anchors.map { url, tile in
                            FileItemFrame(url: url, rect: geometry[tile.anchor], isFolder: tile.isFolder)
                        }
                        let grid = FilePaneDrag.Grid(frames: frames, click: { url, modifiers, count in
                            focus.takeFocus()
                            select(url, extending: modifiers.contains(.shift), toggling: modifiers.contains(.command))
                            if count == 2 { focus.activate() }
                        }, menu: { urls, clicked in contextActions(urls, clicked)?.menu })
                        FilePaneDrag(session: session, grid: grid, takeFocus: focus.takeFocus)
                    }
                }
                .onChange(of: session.directory) {
                    anchor = nil
                    lead = nil
                    if let first = session.rows.first { scroll.scrollTo(first.url, anchor: .topLeading) }
                }
                .onChange(of: size, initial: true) {
                    if let first = session.listing.firstSelectedURL {
                        scroll.scrollTo(first)
                    }
                }
                .onChange(of: session.renameDraft?.source) { _, source in
                    if let url = source ?? session.selectedEntry?.url {
                        anchor = url
                        lead = url
                        scroll.scrollTo(url)
                    }
                }
                .task(id: session.renameDraft?.source) {
                    guard let source = session.renameDraft?.source else { return }
                    await Task.yield()
                    guard !Task.isCancelled, session.renameDraft?.source == source else { return }
                    scroll.scrollTo(source)
                }
                .onChange(of: columnCount, initial: true) { columnsChanged(columnCount) }
                .onChange(of: previewedSelection) { _, url in
                    guard let url, session.selection.contains(url) else { return }
                    anchor = url
                    lead = url
                    scroll.scrollTo(url)
                }
                .onChange(of: session.selectedEntry?.url) { _, url in
                    guard session.isTypeSelectActive(), let url else { return }
                    anchor = url
                    lead = url
                    scroll.scrollTo(url)
                }
                .background {
                    GridKeyboard(focus: focus, focusLost: session.resetTypeSelect, selectAll: {
                        session.selection = Set(session.rows.lazy.map(\.url))
                    }) { event in
                        let modifiers = event.modifierFlags.intersection([.shift, .command, .option, .control])
                        if modifiers.isEmpty, event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter {
                            focus.activate()
                            return true
                        }
                        if modifiers.isEmpty || modifiers == .shift,
                           moveSelection(key: event.keyCode, extending: modifiers == .shift, columns: columnCount, scroll: scroll) {
                            return true
                        }
                        return typeSelect(event, scroll: scroll)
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
        let focused = focus.isFocused && selected && (lead == entry.url || session.selection.count == 1)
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
                RenameField(
                    draft: draft,
                    isEditing: draft.isEditing,
                    hasFailure: draft.failure != nil,
                    submit: { session.submitRename(draft) },
                    cancel: session.cancelRename
                )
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
        .contentShape(.accessibility, Rectangle())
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
            focus.takeFocus()
            select(entry.url, extending: false)
        }
        .accessibilityAction(named: Text("Open")) {
            focus.takeFocus()
            select(entry.url, extending: false)
            focus.activate()
        }
    }

    private func select(_ url: URL, extending: Bool, toggling: Bool = false, targetIndex: Int? = nil) {
        let listing = session.listing
        let selection = listing.selection
        if extending, let start = listing.selectionIndex(preferred: anchor),
           let end = targetIndex ?? listing.index(of: url) {
            anchor = listing.rows[start].url
            let range = listing.urls(from: start, through: end)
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

        let listing = session.listing
        guard let target = listing.gridTarget(arrow, lead: lead, columns: columns) else { return true }
        let url = listing.rows[target].url
        select(url, extending: extending, targetIndex: target)
        scroll.scrollTo(url)
        return true
    }

    private func typeSelect(_ event: NSEvent, scroll: ScrollViewProxy) -> Bool {
        guard session.renameDraft == nil,
              let characters = event.typeSelectCharacters(acceptingSpace: session.isTypeSelectActive()) else { return false }
        if let url = session.typeSelect(characters, preferredCurrent: lead) {
            anchor = url
            lead = url
            scroll.scrollTo(url)
        }
        return true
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
    let focus: IconGrid.Focus
    let focusLost: () -> Void
    let selectAll: () -> Void
    let handleKey: (NSEvent) -> Bool

    func makeNSView(context: Context) -> KeyboardView { KeyboardView() }

    func updateNSView(_ view: KeyboardView, context: Context) {
        view.focusRequest = focus.request
        view.mayTakeFocus = focus.mayTakeFocus
        view.focusChanged = focus.changed
        view.focusLost = focusLost
        view.selectAllItems = selectAll
        view.handleKey = handleKey
        view.applyFocusRequest()
    }

    final class KeyboardView: NSView {
        var focusRequest: UUID?
        var mayTakeFocus: (() -> Bool)?
        var focusChanged: ((Bool) -> Void)?
        var focusLost: (() -> Void)?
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
            focusLost?()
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
