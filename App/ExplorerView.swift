import AppKit
import SwiftUI

struct ExplorerView: View {
    private enum Control {
        case path, details
    }

    private struct Location {
        let name: String
        let icon: String
        let url: URL
    }

    @State private var session = BrowserSession()
    @State private var pathDraft: String?
    @FocusState private var focus: Control?

    private let clipboard = FileClipboard.shared
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private let environment = ProcessInfo.processInfo.environment

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            VStack(spacing: 0) {
                if session.isTrashing {
                    trashStatus
                    Divider()
                }
                if let transfer = session.transferPresentation {
                    transferStrip(transfer)
                    Divider()
                }
                if !session.operationFailures.isEmpty {
                    operationErrors
                    Divider()
                }
                if let draft = session.renameDraft, draft.isSubmitting || draft.failure != nil {
                    renameFeedback(draft)
                    Divider()
                }
                pathBar
                Divider()
                DetailsTable(session: session, pendingCut: clipboard.pendingURLs, activate: activate)
                    .focused($focus, equals: .details)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                toolbarButton(.back)
                toolbarButton(.forward)
                toolbarButton(.parent)
            }
            ToolbarItemGroup {
                toolbarButton(.cutFiles)
                toolbarButton(.copyFiles)
                toolbarButton(.pasteFiles)
            }
        }
        .focusedSceneValue(\.explorerActions, ExplorerWindowActions(perform: performMenuAction, enabled: menuActions))
        .alert(
            "Change file extension?",
            isPresented: Binding(get: { session.renameDraft?.extensionChange != nil }, set: { _ in }),
            presenting: session.renameDraft?.extensionChange
        ) { change in
            Button("Cancel", role: .cancel) { session.cancelExtensionChange(change) }
            Button("OK") { session.confirmExtensionChange(change) }
        } message: { change in
            Text("Renaming this file to “\(change.name)” may change which apps can open it.")
        }
        .background {
            CopyReplacementPrompt(replacement: session.renameDraft?.extensionChange == nil ? session.copyReplacement : nil) { request, replace in
                session.resolveCopyReplacement(request, replace: replace)
                if focus != .path, session.renameDraft == nil { focus = .details }
            }
        }
        .background(BrowserInputAliases { action, eventType in
            if eventType == .keyDown {
                guard focus != .path, action != .back || focus == .details else { return false }
                if (action == .rename || action == .trash || ExplorerAction.clipboardActions.contains(action)), !available(action) { return false }
            } else {
                guard available(action) else { return false }
            }
            perform(action)
            return true
        })
        .task {
            guard session.directory == nil else { return }
            let initial = environment["FILE_EXPLORER_INITIAL_DIRECTORY"].map {
                URL(fileURLWithPath: $0, isDirectory: true)
            } ?? home
            follow(session.visit(initial))
        }
        .onChange(of: focus) { _, focus in
            if focus == .path { session.cancelRename() }
        }
        .onChange(of: session.renameDraft?.source) { previous, current in
            if previous != nil, current == nil, focus != .path { focus = .details }
        }
        .onChange(of: session.selection) { _, selection in
            if let draft = session.renameDraft, selection != [draft.source] {
                session.cancelRename()
            }
        }
        .onDisappear { session.cancelReads() }
    }

    private var displayedPath: String {
        pathDraft ?? session.directory?.path ?? ""
    }

    private var pathBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Path", text: Binding(get: { displayedPath }, set: { pathDraft = $0 }))
                .accessibilityIdentifier("explorer-path")
                .textFieldStyle(.roundedBorder)
                .focused($focus, equals: .path)
                .onSubmit { follow(session.visit(path: displayedPath)) }
                .onExitCommand(perform: restorePath)
            if let error = session.error {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label(error.description, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("path-error")
                    if case .accessDenied = error {
                        SettingsLink {
                            Text("File Explorer Settings")
                        }
                        .accessibilityIdentifier("path-error-settings")
                    }
                }
                .font(.callout)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var sidebar: some View {
        List {
            Section("Locations") {
                ForEach(locations, id: \.url) { location in
                    let selected = session.directory == location.url
                    Button {
                        follow(session.visit(location.url))
                    } label: {
                        Label(location.name, systemImage: location.icon)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(selected ? Color.accentColor.opacity(0.15) : Color.clear)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .listStyle(.sidebar)
        .accessibilityLabel("Locations")
        .accessibilityIdentifier("explorer-sidebar")
        .navigationSplitViewColumnWidth(min: 150, ideal: 185, max: 280)
    }

    private func transferStrip(_ transfer: BrowserSession.TransferPresentation) -> some View {
        let status = transfer.isCanceling ? "Canceling…" : (transfer.operation == .move ? "Moving…" : "Copying…")
        return HStack(spacing: 8) {
            Text(status)
                .accessibilityIdentifier("transfer-status")
            transferIndicator(transfer.progress)
                .accessibilityLabel(status)
                .accessibilityIdentifier("transfer-progress")
            Button("Cancel") {
                session.cancelTransfer(transfer.jobID)
                if focus != .path, session.renameDraft == nil { focus = .details }
            }
            .disabled(transfer.isCanceling)
            .accessibilityIdentifier("cancel-transfer")
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(.bar, ignoresSafeAreaEdges: [])
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("transfer-banner")
    }

    private var trashStatus: some View {
        HStack(spacing: 8) {
            Text("Moving to Trash…")
                .accessibilityIdentifier("trash-status")
            ProgressView()
                .progressViewStyle(.linear)
                .accessibilityLabel("Moving to Trash")
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(.bar, ignoresSafeAreaEdges: [])
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trash-banner")
    }

    @ViewBuilder
    private func transferIndicator(_ progress: TransferProgress) -> some View {
        switch progress {
        case .indeterminate:
            ProgressView()
                .progressViewStyle(.linear)
                .frame(maxWidth: .infinity)
        case let .bytes(copied, total):
            ProgressView(value: Double(copied), total: Double(total)) {
                EmptyView()
            } currentValueLabel: {
                Text("\(copied.formatted(.byteCount(style: .file))) of \(total.formatted(.byteCount(style: .file)))")
                    .monospacedDigit()
            }
        case let .items(moved, total):
            ProgressView(value: Double(moved), total: Double(total)) {
                EmptyView()
            } currentValueLabel: {
                Text("\(moved) of \(total) items")
                    .monospacedDigit()
            }
        }
    }

    private var operationErrors: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.red)
                .frame(height: 20)
                .accessibilityHidden(true)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(session.operationFailures) { failure in
                        let message = operationErrorMessage(failure)
                        Text(message)
                            .lineLimit(1)
                            .frame(height: 20)
                            .help(message)
                            .accessibilityIdentifier("operation-error-message")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: CGFloat(min(session.operationFailures.count, 4) * 20))

            Button {
                session.dismissOperationFailures()
                if focus != .path, session.renameDraft == nil { focus = .details }
            } label: {
                Image(systemName: "xmark")
                    .frame(width: 20, height: 20)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Dismiss errors")
            .accessibilityLabel("Dismiss errors")
            .accessibilityIdentifier("dismiss-operation-errors")
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(.bar, ignoresSafeAreaEdges: [])
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("operation-error-banner")
    }

    @ViewBuilder
    private func renameFeedback(_ draft: BrowserSession.RenameDraft) -> some View {
        let name = draft.source.lastPathComponent
        Group {
            if let failure = draft.failure {
                Label("Couldn’t rename “\(name)”. \(failure.description)", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("rename-error")
            } else {
                Text("Renaming “\(name)”…")
                    .accessibilityIdentifier("rename-status")
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar, ignoresSafeAreaEdges: [])
    }

    private func operationErrorMessage(_ failure: BrowserSession.OperationFailure) -> String {
        let name = failure.source.lastPathComponent
        switch failure.kind {
        case let .clipboard(operation):
            let verb = operation == .move ? "cut" : "copy"
            return "Couldn’t \(verb) \(name) to the clipboard. The clipboard rejected the file."
        case let .paste(_, destination, .nameCollision):
            return "Skipped \(name). That name already exists in \(destination.lastPathComponent)."
        case let .paste(_, destination, .destinationInsideSource):
            return "Skipped \(name). \(destination.lastPathComponent) is inside that folder."
        case let .paste(_, destination, .crossVolume):
            return "Skipped \(name). Moving to \(destination.lastPathComponent) requires the same volume."
        case let .paste(_, destination, .replacementSourceChanged):
            return "Couldn’t replace \(name) in \(destination.lastPathComponent). The source file changed."
        case let .paste(_, destination, .replacementDestinationChanged):
            return "Couldn’t replace \(name) in \(destination.lastPathComponent). The destination changed."
        case let .paste(_, destination, .replacementRecovery(location)):
            return "Couldn’t finish replacing \(name) in \(destination.lastPathComponent). Check \(location.path) for the displaced item."
        case let .paste(operation, destination, .filesystem(reason)):
            let verb = operation == .move ? "move" : "copy"
            return "Couldn’t \(verb) \(name) to \(destination.lastPathComponent). \(reason)"
        case let .renameRefresh(destination, reason):
            return "Renamed “\(name)” to “\(destination.lastPathComponent)”, but couldn’t refresh this folder. \(reason)"
        case let .trash(reason):
            return "Couldn’t move “\(name)” to Trash. \(reason)"
        }
    }

    private var locations: [Location] {
        var locations = [
            Location(name: "Home", icon: "house", url: home),
            Location(name: "Desktop", icon: "desktopcomputer", url: home.appending(path: "Desktop", directoryHint: .isDirectory)),
            Location(name: "Documents", icon: "doc", url: home.appending(path: "Documents", directoryHint: .isDirectory)),
            Location(name: "Downloads", icon: "arrow.down.circle", url: home.appending(path: "Downloads", directoryHint: .isDirectory)),
        ]
        if let path = environment["FILE_EXPLORER_SIDEBAR_DIRECTORY"] {
            let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
            locations.append(Location(name: url.lastPathComponent, icon: "folder", url: url))
        }
        return locations
    }

    private func toolbarButton(_ action: ExplorerAction) -> some View {
        Button { perform(action) } label: {
            Label(action.title, systemImage: action.icon)
        }
        .help(action.title)
        .accessibilityIdentifier(action.title)
        .disabled(!available(action))
    }

    private var menuActions: Set<ExplorerAction> {
        if focus == .path || session.renameDraft != nil { return [.editPath] }
        return Set(ExplorerAction.allCases.filter { action in
            available(action) && (action != .open || focus == .details)
        })
    }

    private func available(_ action: ExplorerAction) -> Bool {
        switch action {
        case .back: session.canGoBack
        case .forward: session.canGoForward
        case .parent: session.parent != nil
        case .editPath: true
        case .open: session.selectedEntry != nil
        case .rename: session.renameDraft == nil && session.selectedEntry != nil
        case .trash: session.canMoveSelectionToTrash
        case .copyFiles, .cutFiles: !session.selection.isEmpty
        case .pasteFiles: session.directory != nil
        }
    }

    private func performMenuAction(_ action: ExplorerAction) {
        guard action == .editPath || !(NSApp.keyWindow?.firstResponder is NSTextView) else { return }
        perform(action)
    }

    private func perform(_ action: ExplorerAction) {
        switch action {
        case .back:
            follow(session.back())
        case .forward:
            follow(session.forward())
        case .parent:
            if let parent = session.parent { follow(session.visit(parent)) }
        case .editPath:
            let window = NSApp.keyWindow
            session.cancelRename()
            focus = .path
            Task { @MainActor in
                if focus == .path, window?.isKeyWindow == true,
                   let editor = window?.firstResponder as? NSTextView {
                    editor.selectAll(nil)
                }
            }
        case .open:
            if let entry = session.selectedEntry { activate(entry) }
        case .rename:
            guard available(.rename) else { return }
            focus = nil
            session.beginRename()
        case .trash:
            session.moveSelectionToTrash()
        case .copyFiles, .cutFiles:
            let urls = session.selectedURLs
            let operation: TransferOperation = action == .cutFiles ? .move : .copy
            if !urls.isEmpty, !clipboard.write(urls, for: operation) {
                session.reportClipboardFailure(for: urls, operation: operation)
            }
        case .pasteFiles:
            session.paste(from: clipboard)
        }
    }

    private func activate(_ entry: FileEntry) {
        guard session.renameDraft == nil else { return }
        if entry.isFolder {
            follow(session.visit(entry.url))
        } else {
            NSWorkspace.shared.open(entry.url)
        }
    }

    private func restorePath() {
        session.cancelNavigation()
        pathDraft = nil
        focus = .details
    }

    private func follow(_ request: Task<Void, Never>?) {
        guard let request else { return }
        Task {
            await request.value
            guard !request.isCancelled, session.error == nil, session.directory != nil else { return }
            pathDraft = nil
            focus = .details
        }
    }
}

private struct CopyReplacementPrompt: NSViewRepresentable {
    let replacement: CopyReplacement?
    let respond: (CopyReplacement, Bool) -> Void

    func makeNSView(context: Context) -> Presenter { Presenter() }

    func updateNSView(_ view: Presenter, context: Context) {
        view.replacement = replacement
        view.respond = respond
        view.presentIfNeeded()
    }

    final class Presenter: NSView {
        var replacement: CopyReplacement?
        var respond: ((CopyReplacement, Bool) -> Void)?
        private var presenting = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let notifications = NotificationCenter.default
            notifications.removeObserver(self, name: NSWindow.didEndSheetNotification, object: nil)
            if let window {
                notifications.addObserver(self, selector: #selector(sheetDidEnd(_:)), name: NSWindow.didEndSheetNotification, object: window)
            }
            presentIfNeeded()
        }

        @objc private func sheetDidEnd(_ notification: Notification) {
            Task { [weak self] in self?.presentIfNeeded() }
        }

        func presentIfNeeded() {
            guard !presenting, let replacement, let window, window.attachedSheet == nil else { return }
            presenting = true
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Replace “\(replacement.source.lastPathComponent)”?"
            alert.informativeText = "“\(replacement.destination.path)” already contains a file with that name."
            let confirm = alert.addButton(withTitle: "Replace")
            confirm.hasDestructiveAction = true
            confirm.keyEquivalent = ""
            alert.addButton(withTitle: "Skip").keyEquivalent = "\u{1b}"
            alert.beginSheetModal(for: window) { [weak self] response in
                guard let self else { return }
                presenting = false
                self.replacement = nil
                respond?(replacement, response == .alertFirstButtonReturn)
            }
        }
    }
}
