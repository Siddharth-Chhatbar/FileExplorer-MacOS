import AppKit
import SwiftUI

struct ExplorerView: View {
    private enum Control: Hashable {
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

    @State private var sidebarIsVisible = true
    @State private var tabs: BrowserTabs
    @State private var tabActivation = UUID()
    @State private var pathDraft: String?
    @State private var pathFocusRequest = UUID()
    @State private var gridFocusRequest: UUID?
    @State private var gridIsFocused = false
    @State private var quickLook = QuickLookPreview()
    @FocusState private var focus: Control?

    private let clipboard = FileClipboard.shared
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private let environment = ProcessInfo.processInfo.environment

    private var session: BrowserSession { tabs.active }
    private var searchFocus: Control { .search(session.id) }
    private var detailsFocus: Control { .details(session.id) }
    private var browserIsFocused: Bool { session.visibleLayout == .details ? focus == detailsFocus : gridIsFocused }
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
        VStack(spacing: 0) {
            titleBar
            Divider()
            browserSplit
        }
        .ignoresSafeArea(.container, edges: .top)
        .focusedSceneValue(\.explorerActions, ExplorerWindowActions(perform: performMenuAction, enabled: menuActions))
        .background(BrowserInputAliases(quickLook: quickLook) { action, eventType in
            if ExplorerAction.tabActions.contains(action) || action == .editPath {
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
            if action == .quickLook {
                guard available(action) else { return false }
                perform(action)
                return true
            }
            if eventType == .keyDown {
                guard !isEditingText, action != .back || browserIsFocused else { return false }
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
            if focus == searchFocus { session.cancelRename() }
            if focus == detailsFocus || focus == searchFocus { pathDraft = nil }
        }
        .onChange(of: session.renameDraft?.source) { previous, current in
            if session === self.session, previous != nil, current == nil, !isEditingText { focusBrowser() }
        }
        .onChange(of: session.selection) { _, selection in
            if session === self.session, let draft = session.renameDraft, selection != [draft.source] {
                session.cancelRename()
            }
        }
        .onChange(of: session.id) { quickLook.dismiss() }
        .onChange(of: session.directory) { quickLook.dismiss() }
        .onDisappear {
            quickLook.dismiss()
            tabs.closeAll()
        }
    }

    private func folderContents(for session: BrowserSession) -> some View {
        let layout = session.visibleLayout
        let showDetails = layout == .details
        let pendingCut = clipboard.pendingURLs
        return ZStack {
            DetailsTable(session: session, pendingCut: pendingCut, isVisible: showDetails) { entry in
                if session === self.session { activate(entry) }
            }
            .focused($focus, equals: .details(session.id))
            .opacity(showDetails ? 1 : 0)
            .disabled(!showDetails)
            .allowsHitTesting(showDetails)
            .accessibilityHidden(!showDetails)

            if case let .icons(size) = layout {
                IconGrid(
                    session: session, size: size, pendingCut: pendingCut, focusRequest: gridFocusRequest,
                    mayTakeFocus: {
                        session === self.session && session.visibleLayout != .details && !isEditingText && session.renameDraft == nil
                    },
                    focusChanged: { focused in
                        if session === self.session { gridIsFocused = focused }
                    },
                    takeFocus: {
                        guard session === self.session else { return }
                        session.cancelRename()
                        focusBrowser()
                    },
                    activate: {
                        if session === self.session { perform(.open) }
                    }
                )
                .id(session.id)
            }
        }
    }

    private var browserSplit: some View {
        HSplitView {
            if sidebarIsVisible {
                sidebar.frame(minWidth: 150, idealWidth: 185, maxWidth: 280)
            }
            browserDetail.frame(minWidth: 360)
        }
    }

    private var browserDetail: some View {
        let session = self.session
        return VStack(spacing: 0) {
            browserControls
            Divider()
            if let error = session.error {
                pathError(error)
                Divider()
            }
            if let search = session.search, !search.query.isEmpty {
                searchFeedback(search)
                Divider()
            }
            folderContents(for: session)
        }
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
                if session === self.session, !isEditingText, session.renameDraft == nil { focusBrowser() }
            }
        }
    }

    private var titleBar: some View {
        let toggleLabel = sidebarIsVisible ? "Hide Sidebar" : "Show Sidebar"
        return HStack(spacing: 0) {
            Button {
                sidebarIsVisible.toggle()
            } label: {
                Label(toggleLabel, systemImage: "sidebar.left")
                    .labelStyle(.iconOnly)
                    .frame(width: 32, height: 26)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .help(toggleLabel)
            .accessibilityIdentifier("sidebar-toggle")

            tabBar
        }
        .padding(.leading, 84)
        .frame(height: 44)
        .background {
            Rectangle()
                .fill(.bar)
                .gesture(WindowDragGesture())
        }
    }

    private var browserControls: some View {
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
            navigationBar
            Divider()
            fileActionBar
        }
        .background(.bar, ignoresSafeAreaEdges: [])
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
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { _ in
                        scroll.scrollTo(session.id)
                    }
                }
                .scrollIndicators(.never)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { _ in
                    scroll.scrollTo(session.id)
                }
                .onChange(of: session.id) { _, id in scroll.scrollTo(id) }
            }
            chromeButton(.newTab)
            chromeButton(.closeTab)
        }
        .padding(.horizontal, 8)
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

    private var navigationBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                chromeButton(.back)
                chromeButton(.forward)
                chromeButton(.parent)
            }
            addressBar
                .frame(minWidth: 132)
            let session = self.session
            recentMenu("Recent Locations", entries: recentHistory.locations, emptyTitle: "No recent locations", identifier: "recent-locations") { path in
                guard session === self.session else { return }
                follow(session.visit(path: path))
            }
            if session.search != nil {
                searchControls
                    .id(session.id)
                    .frame(minWidth: 148, idealWidth: 190, maxWidth: 210)
            } else {
                Button { perform(.find) } label: {
                    Label("Search", systemImage: ExplorerAction.find.icon)
                }
                .buttonStyle(.bordered)
                .help(ExplorerAction.find.title)
                .accessibilityIdentifier(ExplorerAction.find.title)
                .disabled(!available(.find))
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private var fileActionBar: some View {
        HStack(spacing: 4) {
            chromeButton(.cutFiles)
            chromeButton(.copyFiles)
            chromeButton(.pasteFiles)
            Divider()
                .frame(height: 14)
                .padding(.horizontal, 3)
            chromeButton(.rename)
            chromeButton(.trash)
            Spacer(minLength: 0)
            layoutMenu
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("file-actions")
    }

    private var layoutMenu: some View {
        Menu {
            Picker("View", selection: Binding(get: { session.visibleLayout }, set: setLayout)) {
                Text("Details")
                    .tag(BrowseLayout.details)
                    .accessibilityIdentifier("layout-details")
                Text("Small Icons")
                    .tag(BrowseLayout.icons(.small))
                    .accessibilityIdentifier("layout-small")
                Text("Medium Icons")
                    .tag(BrowseLayout.icons(.medium))
                    .accessibilityIdentifier("layout-medium")
                Text("Large Icons")
                    .tag(BrowseLayout.icons(.large))
                    .accessibilityIdentifier("layout-large")
            }
            .pickerStyle(.inline)
        } label: {
            Label("View", systemImage: session.visibleLayout == .details ? "list.bullet" : "square.grid.2x2")
        }
        .menuStyle(.borderlessButton)
        .controlSize(.small)
        .fixedSize()
        .help("View")
        .accessibilityIdentifier("browse-layout")
        .disabled(session.search != nil || session.renameDraft != nil)
    }

    private func setLayout(_ layout: BrowseLayout) {
        guard session.search == nil, session.renameDraft == nil else { return }
        session.browseLayout = layout
        if !isEditingText { focusBrowser() }
    }

    private var addressBar: some View {
        let session = self.session
        return Group {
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
                .id(session.id)
            } else {
                Breadcrumbs(directory: session.directory, visit: { ancestor in
                    if session === self.session { follow(session.visit(ancestor)) }
                }, edit: { perform(.editPath) })
            }
        }
        .frame(height: 26)
        .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(pathDraft == nil ? Color(nsColor: .separatorColor) : .accentColor)
                .allowsHitTesting(false)
        }
    }

    private func pathError(_ error: BrowserSession.NavigationError) -> some View {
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
            Spacer(minLength: 0)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var searchControls: some View {
        let session = self.session
        return HStack(spacing: 5) {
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
            chromeButton(.clearSearch)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search-bar")
    }

    private func searchFeedback(_ search: BrowserSession.Search) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            let status = search.isSearching ? "Searching…" : search.rows.isEmpty ? "No results" :
                (search.rows.count == 1 ? "1 result" : "\(search.rows.count.formatted()) results")
            Text(status)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("search-status")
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
                .frame(height: CGFloat(min(search.skippedFolders.count, 3) * 20))
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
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
        focusBrowser()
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
                if !isEditingText, session.renameDraft == nil { focusBrowser() }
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
                if !isEditingText, session.renameDraft == nil { focusBrowser() }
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

    private func chromeButton(_ action: ExplorerAction) -> some View {
        Button { perform(action) } label: {
            Label(action.title, systemImage: action.icon)
                .labelStyle(.iconOnly)
                .frame(width: 26, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .help(action.title)
        .accessibilityLabel(action.title)
        .accessibilityIdentifier(action.title)
        .disabled(!available(action))
    }

    private var menuActions: Set<ExplorerAction> {
        if isEditingText || session.renameDraft != nil {
            let editingActions: Set<ExplorerAction> = available(.find) ? [.editPath, .find] : [.editPath]
            return ExplorerAction.tabActions.union(editingActions)
        }
        return Set(ExplorerAction.allCases.filter { action in
            available(action) && (action != .open || browserIsFocused)
        })
    }

    private var isEditingText: Bool { pathDraft != nil || focus == searchFocus }

    private func available(_ action: ExplorerAction) -> Bool {
        switch action {
        case .back: session.canGoBack
        case .forward: session.canGoForward
        case .parent: session.parent != nil
        case .editPath: true
        case .find: session.directory != nil
        case .clearSearch: session.search != nil
        case .open: session.selectedEntry != nil
        case .quickLook:
            browserIsFocused && !isEditingText && session.renameDraft == nil && previewURL != nil
        case .rename: session.renameDraft == nil && session.selectedEntry != nil
        case .trash: session.canMoveSelectionToTrash
        case .copyFiles, .cutFiles: !session.selection.isEmpty
        case .pasteFiles: session.directory != nil
        case .newTab, .closeTab: true
        }
    }

    private func performMenuAction(_ action: ExplorerAction) {
        let window = NSApp.keyWindow
        if ExplorerAction.tabActions.contains(action) || action == .editPath || action == .find {
            guard let window, window.attachedSheet == nil, window.sheetParent == nil else { return }
        } else {
            guard !(window?.firstResponder is NSTextView) else { return }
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
            session.cancelRename()
            gridFocusRequest = nil
            focus = nil
            if pathDraft == nil { pathDraft = session.directory?.path ?? "" }
            pathFocusRequest = UUID()
        case .find:
            guard available(.find) else { return }
            gridFocusRequest = nil
            pathDraft = nil
            session.beginSearch()
            focus = searchFocus
        case .clearSearch:
            session.endSearch()
            focusBrowser()
        case .open:
            if let entry = session.selectedEntry { activate(entry) }
        case .quickLook:
            guard available(action), let previewURL, let window = NSApp.keyWindow,
                  window.attachedSheet == nil, window.sheetParent == nil else { return }
            quickLook.show(previewURL, in: window)
        case .rename:
            guard available(.rename) else { return }
            gridFocusRequest = nil
            pathDraft = nil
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
        focusBrowser()
    }

    private var previewURL: URL? {
        guard let entry = session.selectedEntry, !entry.isFolder else { return nil }
        return entry.url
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
        focusBrowser()
    }

    private func focusBrowser() {
        pathDraft = nil
        if session.visibleLayout == .details {
            gridFocusRequest = nil
            gridIsFocused = false
            focus = detailsFocus
        } else {
            focus = nil
            gridFocusRequest = UUID()
        }
    }

    private func follow(_ request: Task<Void, Never>?) {
        guard let request else { return }
        let session = self.session
        let activation = tabActivation
        let editRequest = pathFocusRequest
        Task {
            await request.value
            guard tabActivation == activation, pathFocusRequest == editRequest, !request.isCancelled,
                  session.error == nil, session.directory != nil else { return }
            focusBrowser()
        }
    }
}

private struct Breadcrumbs: View {
    let directory: URL?
    let visit: (URL) -> Void
    let edit: () -> Void

    private let font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    private let spacing: CGFloat = 4
    private let overflowWidth: CGFloat = 34
    private let editWidth: CGFloat = 28
    private let chevronWidth: CGFloat = 7
    private let segmentPadding: CGFloat = 4
    private let horizontalPadding: CGFloat = 4

    var body: some View {
        let ancestors = directory.map(ancestorURLs) ?? []
        GeometryReader { geometry in
            let hiddenCount = hiddenAncestorCount(ancestors, width: geometry.size.width)
            HStack(spacing: spacing) {
                if hiddenCount > 0 {
                    overflowMenu(ancestors.prefix(hiddenCount))
                }
                ForEach(ancestors.dropFirst(hiddenCount), id: \.self) { ancestor in
                    ancestorButton(ancestor)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: chevronWidth)
                        .accessibilityHidden(true)
                }
                if let directory {
                    Text(folderName(directory))
                        .font(Font(font).weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(1)
                        .help(directory.path)
                        .accessibilityIdentifier("breadcrumb-current-folder")
                }
                Button(action: edit) {
                    Image(systemName: "pencil")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 4)
                        .frame(minWidth: editWidth, maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Edit Path")
                .accessibilityLabel("Edit Path")
                .accessibilityIdentifier("edit-path")
            }
            .padding(.horizontal, horizontalPadding)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(directory.map { "Address \($0.path)" } ?? "Address")
        .accessibilityIdentifier("explorer-address")
    }

    private func ancestorButton(_ url: URL) -> some View {
        Button { visit(url) } label: {
            Text(folderName(url))
                .font(Font(font))
                .fixedSize()
                .padding(.horizontal, segmentPadding)
                .frame(height: 22)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .help(url.path)
        .accessibilityLabel("Go to \(folderName(url))")
        .accessibilityIdentifier("breadcrumb-\(url.path)")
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
        url.path == "/" ? "/" : url.lastPathComponent
    }

    private func ancestorURLs(_ directory: URL) -> [URL] {
        var parent = URL(fileURLWithPath: "/", isDirectory: true)
        return directory.pathComponents.dropLast().map { component in
            if component != "/" { parent = parent.appending(component: component, directoryHint: .isDirectory) }
            return parent
        }
    }

    private func hiddenAncestorCount(_ ancestors: [URL], width: CGFloat) -> Int {
        guard let directory, !ancestors.isEmpty else { return 0 }
        let currentWidth = min(labelWidth(folderName(directory), font: .systemFont(ofSize: font.pointSize, weight: .semibold)), 150)
        let availableWidth = width - 2 * horizontalPadding - currentWidth - editWidth - spacing
        let widths = ancestors.map { url in
            labelWidth(folderName(url), font: font) + 2 * segmentPadding + chevronWidth + 2 * spacing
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
