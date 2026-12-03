import AppKit
import SwiftUI

struct ExplorerView: View {
    private enum Control: Hashable {
        case path
        case search(BrowserSession.ID)
        case details(BrowserSession.ID)
    }

    private struct Location {
        let name: String
        let icon: String
        let url: URL
    }

    let recentHistory: RecentHistory
    let closeWindow: () -> Void

    @State private var tabs: BrowserTabs
    @State private var tabActivation = UUID()
    @State private var pathDraft: String?
    @FocusState private var focus: Control?

    private let clipboard = FileClipboard.shared
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private let environment = ProcessInfo.processInfo.environment

    private var session: BrowserSession { tabs.active }
    private var searchFocus: Control { .search(session.id) }
    private var detailsFocus: Control { .details(session.id) }
    private var initialDirectory: URL {
        environment["FILE_EXPLORER_INITIAL_DIRECTORY"].map {
            URL(fileURLWithPath: $0, isDirectory: true)
        } ?? home
    }

    init(recentHistory: RecentHistory, closeWindow: @escaping () -> Void) {
        self.recentHistory = recentHistory
        self.closeWindow = closeWindow
        _tabs = State(initialValue: BrowserTabs { BrowserSession(recentHistory: recentHistory) })
    }

    var body: some View {
        let session = self.session
        NavigationSplitView {
            sidebar
        } detail: {
            VStack(spacing: 0) {
                tabBar
                Divider()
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
                    .id(session.id)
                Divider()
                if let search = session.search {
                    searchBar(search)
                        .id(session.id)
                    Divider()
                }
                DetailsTable(session: session, pendingCut: clipboard.pendingURLs) { entry in
                    if session === self.session { activate(entry) }
                }
                .focused($focus, equals: .details(session.id))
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
            ToolbarItem {
                toolbarButton(.find)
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
                if session === self.session, !isEditingText, session.renameDraft == nil { focus = detailsFocus }
            }
        }
        .background(BrowserInputAliases { action, eventType in
            if ExplorerAction.tabActions.contains(action) {
                performMenuAction(action)
                return true
            }
            if action == .find {
                guard available(action) else { return false }
                performMenuAction(action)
                return true
            }
            if action == .clearSearch {
                guard available(action), !isEditingText || focus == searchFocus,
                      session.renameDraft == nil, NSApp.keyWindow?.attachedSheet == nil else { return false }
                perform(action)
                return true
            }
            if eventType == .keyDown {
                guard !isEditingText, action != .back || focus == detailsFocus else { return false }
                if (action == .rename || action == .trash || ExplorerAction.clipboardActions.contains(action)), !available(action) { return false }
            } else {
                guard available(action) else { return false }
            }
            perform(action)
            return true
        })
        .task {
            guard !Task.isCancelled, session.directory == nil else { return }
            follow(session.visit(initialDirectory))
        }
        .onChange(of: focus) { _, focus in
            if focus == .path || focus == searchFocus { session.cancelRename() }
        }
        .onChange(of: session.renameDraft?.source) { previous, current in
            if session === self.session, previous != nil, current == nil, !isEditingText { focus = detailsFocus }
        }
        .onChange(of: session.selection) { _, selection in
            if session === self.session, let draft = session.renameDraft, selection != [draft.source] {
                session.cancelRename()
            }
        }
        .onDisappear { tabs.closeAll() }
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(tabs.sessions) { tab in
                            tabButton(tab)
                                .id(tab.id)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .scrollIndicators(.hidden)
                .onChange(of: session.id) { _, id in scroll.scrollTo(id) }
            }
            tabBarButton(.newTab)
            tabBarButton(.closeTab)
        }
        .padding(.horizontal, 8)
        .background(.bar, ignoresSafeAreaEdges: [])
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tabs")
        .accessibilityIdentifier("browser-tabs")
    }

    private func tabButton(_ tab: BrowserSession) -> some View {
        let title = tab.directory.map { $0.path == "/" ? "/" : $0.lastPathComponent } ?? "New Tab"
        let selected = tab === session
        return Button {
            let previous = session
            tabs.select(tab)
            didSwitchTab(from: previous)
        } label: {
            Text(title)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minWidth: 64, maxWidth: 160)
                .frame(height: 24)
                .background(selected ? Color.accentColor.opacity(0.16) : Color.clear, in: .rect(cornerRadius: 5))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(tab.directory?.path ?? title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("browser-tab")
    }

    private func tabBarButton(_ action: ExplorerAction) -> some View {
        Button { perform(action) } label: {
            Label(action.title, systemImage: action.icon)
                .labelStyle(.iconOnly)
                .frame(width: 26, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .help(action.title)
        .accessibilityLabel(action.title)
    }

    private var displayedPath: String {
        pathDraft ?? session.directory?.path ?? ""
    }

    private var pathBar: some View {
        let session = self.session
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("Path", text: Binding(get: { displayedPath }, set: {
                    if session === self.session { pathDraft = $0 }
                }))
                    .accessibilityIdentifier("explorer-path")
                    .textFieldStyle(.roundedBorder)
                    .focused($focus, equals: .path)
                    .onSubmit {
                        if session === self.session { follow(session.visit(path: displayedPath)) }
                    }
                    .onExitCommand {
                        if session === self.session { restorePath() }
                    }
                recentMenu("Recent Locations", entries: recentHistory.locations, emptyTitle: "No recent locations", identifier: "recent-locations") { path in
                    guard session === self.session else { return }
                    follow(session.visit(path: path))
                }
            }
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

    private func searchBar(_ search: BrowserSession.Search) -> some View {
        let session = self.session
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("Search by filename", text: Binding(get: { session.search?.query ?? "" }, set: {
                    if session === self.session { session.updateSearch($0) }
                }))
                .accessibilityIdentifier("explorer-search")
                .textFieldStyle(.roundedBorder)
                .focused($focus, equals: .search(session.id))
                .onSubmit {
                    submitSearch(in: session)
                }
                .onExitCommand {
                    if session === self.session { perform(.clearSearch) }
                }
                recentMenu("Recent Searches", entries: recentHistory.searches, emptyTitle: "No recent searches", identifier: "recent-searches") { query in
                    submitSearch(in: session, repeating: query)
                }
                Button { perform(.clearSearch) } label: {
                    Label(ExplorerAction.clearSearch.title, systemImage: ExplorerAction.clearSearch.icon)
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help(ExplorerAction.clearSearch.title)
            }
            if !search.query.isEmpty {
                let status = search.isSearching ? "Searching…" : search.rows.isEmpty ? "No results" :
                    (search.rows.count == 1 ? "1 result" : "\(search.rows.count.formatted()) results")
                Text(status)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("search-status")
            }
            if !search.skippedFolders.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(search.skippedFolders) { folder in
                            let message = "Couldn’t search \(folder.url.path). \(folder.reason)"
                            Label(message, systemImage: "exclamationmark.circle")
                                .lineLimit(1)
                                .frame(height: 20)
                                .help(message)
                                .accessibilityIdentifier("search-skipped-folder")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.callout)
                .frame(height: CGFloat(min(search.skippedFolders.count, 3) * 20))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search-bar")
    }

    private func recentMenu(
        _ title: LocalizedStringKey, entries: [String], emptyTitle: LocalizedStringKey,
        identifier: String, select: @escaping (String) -> Void
    ) -> some View {
        Menu {
            if entries.isEmpty {
                Button(emptyTitle) {}.disabled(true)
            }
            ForEach(entries, id: \.self) { entry in
                Button { select(entry) } label: { Text(verbatim: entry) }
            }
        } label: {
            Label(title, systemImage: "clock.arrow.circlepath")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(title)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }

    private func submitSearch(in session: BrowserSession, repeating query: String? = nil) {
        guard session === self.session else { return }
        session.submitSearch(repeating: query)
        focus = detailsFocus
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
                if !isEditingText, session.renameDraft == nil { focus = detailsFocus }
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
                if !isEditingText, session.renameDraft == nil { focus = detailsFocus }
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
        if isEditingText || session.renameDraft != nil {
            let editingActions: Set<ExplorerAction> = available(.find) ? [.editPath, .find] : [.editPath]
            return ExplorerAction.tabActions.union(editingActions)
        }
        return Set(ExplorerAction.allCases.filter { action in
            available(action) && (action != .open || focus == detailsFocus)
        })
    }

    private var isEditingText: Bool { focus == .path || focus == searchFocus }

    private func available(_ action: ExplorerAction) -> Bool {
        switch action {
        case .back: session.canGoBack
        case .forward: session.canGoForward
        case .parent: session.parent != nil
        case .editPath: true
        case .find: session.directory != nil
        case .clearSearch: session.search != nil
        case .open: session.selectedEntry != nil
        case .rename: session.renameDraft == nil && session.selectedEntry != nil
        case .trash: session.canMoveSelectionToTrash
        case .copyFiles, .cutFiles: !session.selection.isEmpty
        case .pasteFiles: session.directory != nil
        case .newTab, .closeTab: true
        }
    }

    private func performMenuAction(_ action: ExplorerAction) {
        let window = NSApp.keyWindow
        if ExplorerAction.tabActions.contains(action) || action == .find {
            guard let window, window.attachedSheet == nil, window.sheetParent == nil else { return }
        } else {
            guard action == .editPath || !(window?.firstResponder is NSTextView) else { return }
        }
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
            let activation = tabActivation
            session.cancelRename()
            focus = .path
            Task { @MainActor in
                if tabActivation == activation, focus == .path, window?.isKeyWindow == true,
                   let editor = window?.firstResponder as? NSTextView {
                    editor.selectAll(nil)
                }
            }
        case .find:
            guard available(.find) else { return }
            session.beginSearch()
            focus = searchFocus
        case .clearSearch:
            session.endSearch()
            focus = detailsFocus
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
        case .newTab:
            let previous = session
            let request = tabs.open(at: initialDirectory)
            didSwitchTab(from: previous)
            follow(request)
        case .closeTab:
            let previous = session
            if tabs.closeActive() {
                didSwitchTab(from: previous)
            } else {
                closeWindow()
            }
        }
    }

    private func didSwitchTab(from previous: BrowserSession) {
        guard previous !== session else { return }
        if previous.renameDraft?.isSubmitting == false { previous.cancelRename() }
        tabActivation = UUID()
        pathDraft = nil
        focus = detailsFocus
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
        focus = detailsFocus
    }

    private func follow(_ request: Task<Void, Never>?) {
        guard let request else { return }
        let session = self.session
        let activation = tabActivation
        Task {
            await request.value
            guard tabActivation == activation, !request.isCancelled,
                  session.error == nil, session.directory != nil else { return }
            pathDraft = nil
            focus = detailsFocus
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
            guard !presenting, let replacement, let respond, let window, window.attachedSheet == nil else { return }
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
                if self.replacement == replacement { self.replacement = nil }
                respond(replacement, response == .alertFirstButtonReturn)
            }
        }
    }
}
