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
    let mayTakeFocus: () -> Bool
    let focusChanged: (Bool) -> Void
    let takeFocus: () -> Void
    let activate: () -> Void

    @State private var anchor: URL?
    @State private var lead: URL?

    private let spacing: CGFloat = 8
    private let inset: CGFloat = 12

    var body: some View {
        GeometryReader { geometry in
            let columnCount = max(1, Int((geometry.size.width - 2 * inset + spacing) / (size.tileWidth + spacing)))
            let columns = Array(repeating: GridItem(.fixed(size.tileWidth), spacing: spacing), count: columnCount)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVGrid(columns: columns, spacing: spacing) {
                        ForEach(session.rows) { entry in
                            tile(for: entry)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(inset)
                }
                .onChange(of: session.directory) {
                    anchor = nil
                    lead = nil
                    if let first = session.rows.first { scroll.scrollTo(first.url, anchor: .topLeading) }
                }
                .onChange(of: size, initial: true) {
                    if let selected = session.rows.first(where: { session.selection.contains($0.url) }) {
                        scroll.scrollTo(selected.url)
                    }
                }
                .onChange(of: session.renameDraft?.source) { _, source in
                    if let url = source ?? session.selectedEntry?.url { scroll.scrollTo(url) }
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
        let cut = pendingCut.contains(entry.url)
        return VStack(spacing: 5) {
            FileEntryIcon(entry: entry)
                .font(.system(size: size.symbolSize))
                .frame(height: size.symbolSize + 6)
                .accessibilityHidden(true)
            if let draft = session.renameDraft, draft.source == entry.url {
                RenameField(draft: draft, submit: { session.submitRename(draft) }, cancel: session.cancelRename)
                    .id(ObjectIdentifier(draft))
                    .frame(height: 20)
                    .padding(.horizontal, 4)
            } else {
                Text(entry.name)
                    .font(.callout)
                    .lineLimit(2, reservesSpace: true)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
            }
        }
        .opacity(cut ? 0.5 : 1)
        .padding(5)
        .frame(width: size.tileWidth, height: size.symbolSize + 53, alignment: .top)
        .background(selected ? Color.accentColor.opacity(0.2) : .clear, in: .rect(cornerRadius: 6))
        .overlay {
            if session.renameDraft?.source != entry.url {
                IconClickSurface { modifiers, count in
                    takeFocus()
                    select(entry.url, extending: modifiers.contains(.shift), toggling: modifiers.contains(.command))
                    if count == 2, modifiers.intersection([.shift, .command]).isEmpty { activate() }
                }
            }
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
        let offset: Int
        switch Int(key) {
        case kVK_LeftArrow: offset = -1
        case kVK_RightArrow: offset = 1
        case kVK_UpArrow: offset = -columns
        case kVK_DownArrow: offset = columns
        default: return false
        }

        let rows = session.rows
        guard !rows.isEmpty else { return true }

        let target: Int
        if let origin = selectionIndex(preferred: lead, in: rows) {
            switch Int(key) {
            case kVK_UpArrow where origin < columns, kVK_DownArrow where origin / columns == (rows.count - 1) / columns:
                target = origin
            default:
                target = min(rows.count - 1, max(0, origin + offset))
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

    func makeNSView(context: Context) -> ClickView { ClickView() }

    func updateNSView(_ view: ClickView, context: Context) {
        view.click = click
    }

    final class ClickView: NSView {
        var click: ((NSEvent.ModifierFlags, Int) -> Void)?

        override func mouseDown(with event: NSEvent) {}

        override func mouseUp(with event: NSEvent) {
            guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
            click?(event.modifierFlags, event.clickCount)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let menu = NSMenu()
            let item = menu.addItem(withTitle: "Open", action: #selector(open(_:)), keyEquivalent: "")
            item.target = self
            return menu
        }

        @objc private func open(_ sender: NSMenuItem) {
            click?([], 2)
        }
    }
}
