import AppKit
import SwiftUI

enum BrowserChrome {
    static let windowInset: CGFloat = 5.6
    static let tabHeight: CGFloat = 34
    static let cornerRadius: CGFloat = 8
    static let pane = Color(nsColor: .controlBackgroundColor)
    static let icon = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua {
            return NSColor(srgbRed: 112 / 255, green: 181 / 255, blue: 237 / 255, alpha: 1)
        }
        return NSColor(srgbRed: 48 / 255, green: 112 / 255, blue: 172 / 255, alpha: 1)
    })
    static let selectedIcon = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua {
            return NSColor(srgbRed: 80 / 255, green: 168 / 255, blue: 245 / 255, alpha: 1)
        }
        return NSColor(srgbRed: 24 / 255, green: 104 / 255, blue: 185 / 255, alpha: 1)
    })
}

private struct WindowFrost: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .sidebar
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private extension View {
    @ViewBuilder
    func clearWindowBackground() -> some View {
        if #available(macOS 26, *) {
            containerBackground(.clear, for: .window)
        } else {
            self
        }
    }
}

enum FolderSymbols {
    static let home = FileManager.default.homeDirectoryForCurrentUser.path
    static let icons = [
        "/": "internaldrive",
        "/Users": "person.2",
        "/Volumes": "externaldrive",
        "/Applications": "square.grid.2x2",
        home: "house.fill",
        "\(home)/Applications": "square.grid.2x2",
        "\(home)/Desktop": "macwindow",
        "\(home)/Documents": "doc.text",
        "\(home)/Downloads": "arrow.down.circle",
        "\(home)/Music": "music.note",
        "\(home)/Pictures": "photo",
        "\(home)/Movies": "film",
        "\(home)/Library": "books.vertical",
        "\(home)/Public": "person.2.fill"
    ]
}

struct ExplorerView: View {
    private enum Control: Hashable {
        case search(BrowserSession.ID)
    }

    fileprivate enum DefaultsKey {
        static let browseLayout = "browseLayout"
        static let detailsSize = "detailsSize"
        static let iconGridSize = "iconGridSize"
        static let showsDetailsPane = "showsDetailsPane"
    }

    private final class WindowReference {
        weak var window: NSWindow?
    }

    private struct CommandSnapshot {
        let window: NSWindow
        let session: BrowserSession
        let scope: BrowserTabs.CommandScope
        let layout: BrowseLayout?
    }

    private struct PendingPrompt {
        let prompt: BrowserSheetPrompt
        let command: CommandSnapshot
    }

    let recentHistory: RecentHistory
    let sidebarFavorites: SidebarFavorites
    let mountedVolumes: MountedVolumes
    let softwareUpdates: SoftwareUpdates
    let closeWindow: () -> Void
    private let preferences: UserDefaults

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var controlActiveState
    @State private var sidebarIsVisible = true
    @State private var sidebarWidth: CGFloat = 196
    @GestureState private var sidebarDrag: CGFloat = 0
    @State private var showsDetailsPane: Bool
    @State private var detailsPaneRevealed: Bool
    @State private var detailPaneContainerWidth: CGFloat = 0
    @State private var tabs: BrowserTabs
    @State private var pathDraft: String?
    @State private var pathFocusRequest = UUID()
    @State private var browserFocusRequest: UUID?
    @State private var browserIsFocused = false
    @State private var detailsState = DetailsTableState()
    @State private var gridColumnCount = 1
    @State private var quickLook = QuickLookPreview()
    @State private var previewedSelection: URL?
    @State private var windowReference = WindowReference()
    @State private var usesCompactSidebar = false
    @State private var detailsSize: DetailsSize
    @State private var pathCopyConfirmation: PathCopyConfirmation?
    @State private var overlayExclusions: [CGRect] = []
    @State private var pendingPrompt: PendingPrompt?
    @FocusState private var focus: Control?

    private let clipboard = FileClipboard.shared
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private let environment = ProcessInfo.processInfo.environment

    private var session: BrowserSession { tabs.active }
    private var chromeAnimation: Animation? { reduceMotion ? nil : .easeOut(duration: 0.16) }
    private var searchFocus: Control { .search(session.id) }
    private var initialDirectory: URL {
        environment["FILE_EXPLORER_INITIAL_DIRECTORY"].map {
            URL(fileURLWithPath: $0, isDirectory: true)
        } ?? home
    }

    init(
        recentHistory: RecentHistory,
        sidebarFavorites: SidebarFavorites,
        mountedVolumes: MountedVolumes,
        softwareUpdates: SoftwareUpdates,
        preferences: UserDefaults,
        closeWindow: @escaping () -> Void
    ) {
        self.recentHistory = recentHistory
        self.sidebarFavorites = sidebarFavorites
        self.mountedVolumes = mountedVolumes
        self.softwareUpdates = softwareUpdates
        self.preferences = preferences
        self.closeWindow = closeWindow
        let tabs = BrowserTabs { BrowserSession(recentHistory: recentHistory) }
        if let savedLayout = preferences.string(forKey: DefaultsKey.browseLayout).flatMap(BrowseLayout.init(rawValue:)) {
            tabs.active.browseLayout = savedLayout
        }
        _tabs = State(initialValue: tabs)
        let savedSize = (preferences.object(forKey: DefaultsKey.detailsSize) as? Int).flatMap(DetailsSize.init(rawValue:))
        _detailsSize = State(initialValue: savedSize ?? .standard)
        let showDetails = preferences.bool(forKey: DefaultsKey.showsDetailsPane)
        _showsDetailsPane = State(initialValue: showDetails)
        _detailsPaneRevealed = State(initialValue: showDetails)
    }

    var body: some View {
        let session = self.session
        VStack(spacing: 0) {
            BrowserTitleBar(
                tabs: tabs, sidebarIsVisible: sidebarIsVisible, visibleSidebarWidth: visibleSidebarWidth,
                chromeAnimation: chromeAnimation, toggleSidebar: { perform(.toggleSidebar) },
                selectTab: selectTab, closeTab: closeTab, newTab: chromeButton(.newTab)
            )
            browserSplit
        }
        .background {
            if reduceTransparency {
                Color(nsColor: .windowBackgroundColor)
                    .overlay(Color.primary.opacity(0.06))
            } else {
                WindowFrost().allowsHitTesting(false)
            }
        }
        .clearWindowBackground()
        .onGeometryChange(for: Bool.self, of: { $0.size.width < 850 }) { usesCompactSidebar = $0 }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .ignoresSafeArea(.container, edges: .top)
        .background {
            ExplorerFocusedActions(
                session: session,
                isEditingText: isEditingText,
                browserIsFocused: browserIsFocused,
                detailsSize: detailsSize,
                sidebarFavorites: sidebarFavorites,
                perform: performMenuAction
            )
            RenameSelectionObserver(session: session)
        }
        .background(BrowserInputAliases(
            quickLook: quickLook,
            windowChanged: { windowReference.window = $0 },
            handleSpace: {
                guard commandWindow != nil, browserIsFocused, !isEditingText,
                      session.renameDraft == nil, session.isTypeSelectActive() else { return false }
                _ = session.typeSelect(" ")
                return true
            }
        ) { action, eventType in
            handleInputAlias(action, eventType: eventType)
        })
        .task {
            guard !Task.isCancelled, session.directory == nil else { return }
            follow(session.visit(initialDirectory))
        }
        .onChange(of: focus) { _, focus in
            if focus == searchFocus {
                session.cancelRename()
                pathDraft = nil
            }
        }
        .onChange(of: browserIsFocused) { _, focused in
            if !focused { session.resetTypeSelect() }
        }
        .onChange(of: controlActiveState) { _, state in
            if state != .key { session.resetTypeSelect() }
        }
        .onChange(of: session.renameDraft?.source) { previous, current in
            if session === self.session, previous != nil, current == nil, !isEditingText { focusBrowser() }
        }
        .onChange(of: session.id) { quickLook.dismiss() }
        .onChange(of: session.itemScope) { quickLook.dismiss() }
        .onChange(of: tabs.commandScope) {
            pendingPrompt = nil
        }
        .onChange(of: session.visibleLayout) {
            if pendingPrompt?.command.layout != nil { pendingPrompt = nil }
        }
        .onDisappear {
            pendingPrompt = nil
            quickLook.dismiss()
            tabs.closeAll()
        }
    }

    private func gridFocus(for session: BrowserSession) -> IconGrid.Focus {
        IconGrid.Focus(
            request: browserFocusRequest, isFocused: browserIsFocused,
            mayTakeFocus: {
                session === self.session && session.visibleLayout != .details && !isEditingText && session.renameDraft == nil
            },
            changed: { focused in
                if session === self.session && session.visibleLayout != .details { browserIsFocused = focused }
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
    }

    private func folderContents(for session: BrowserSession) -> some View {
        let layout = session.visibleLayout
        let pendingCut = clipboard.pendingURLs
        return ZStack {
            if layout == .details {
                DetailsTable(
                    session: session, size: detailsSize, pendingCut: pendingCut, state: detailsState,
                    focusRequest: browserFocusRequest, previewedSelection: previewedSelection,
                    mayTakeFocus: { session === self.session && session.visibleLayout == .details && !isEditingText && session.renameDraft == nil },
                    focusChanged: { focused in
                        guard session === self.session, session.visibleLayout == .details else { return }
                        browserIsFocused = focused
                        if focused {
                            pathDraft = nil
                            focus = nil
                        }
                    },
                    contextActions: { urls, clickedURL in
                        contextActions(for: urls, clickedURL: clickedURL, in: session, layout: .details)
                    },
                    sizeActions: detailsSizeMenuItems
                ) { entry in
                    if session === self.session { activate(entry) }
                }
                .transition(.identity)
                .overlay { FilePaneDrag(session: session, detailsState: detailsState, takeFocus: focusBrowser) }
            } else if case let .icons(size) = layout {
                IconGrid(
                    session: session, size: size, pendingCut: pendingCut,
                    previewedSelection: previewedSelection, columnsChanged: { gridColumnCount = $0 },
                    focus: gridFocus(for: session),
                    contextActions: { urls, clickedURL in
                        contextActions(for: urls, clickedURL: clickedURL, in: session, layout: layout)
                    }
                )
                .id(session.id)
                .transition(.opacity)
            }
        }
        .animation(chromeAnimation, value: layout == .details)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var visibleSidebarWidth: CGFloat {
        sidebarIsVisible ? limitedSidebarWidth(limitedSidebarWidth(sidebarWidth) + sidebarDrag) : 0
    }

    private var browserSplit: some View {
        let width = limitedSidebarWidth(sidebarWidth)
        return HStack(spacing: 0) {
            if sidebarIsVisible {
                BrowserSidebar(
                    sidebarFavorites: sidebarFavorites,
                    mountedVolumes: mountedVolumes,
                    directory: session.directory,
                    canonicalDirectoryPath: session.canonicalDirectoryPath,
                    isUnavailable: session.isUnavailable,
                    visit: { url in
                        follow(session.visit(url))
                    },
                    eject: { volume in
                        ejectVolume(volume)
                    }
                )
                    .frame(width: visibleSidebarWidth)
                    .transition(.move(edge: .leading))
                    .overlay(alignment: .trailing) {
                        Color.clear
                            .frame(width: 10)
                            .contentShape(.rect)
                            .pointerStyle(.columnResize)
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                                .updating($sidebarDrag) { value, offset, _ in offset = value.translation.width }
                                .onEnded { sidebarWidth = limitedSidebarWidth(width + $0.translation.width) })
                            .accessibilityElement()
                            .accessibilityLabel("Sidebar width")
                            .accessibilityValue("\(Int(width)) points")
                            .accessibilityAdjustableAction { direction in
                                sidebarWidth = limitedSidebarWidth(width + (direction == .increment ? 8 : -8))
                            }
                    }
            }
            browserDetail
                .frame(minWidth: 360, maxWidth: .infinity)
                .background(BrowserChrome.pane)
                .clipShape(UnevenRoundedRectangle(
                    topLeadingRadius: sidebarIsVisible && tabs.sessions.first === session ? 0 : 16,
                    bottomLeadingRadius: 16, bottomTrailingRadius: 16, topTrailingRadius: 16
                ))
                .padding(.leading, sidebarIsVisible ? 0 : BrowserChrome.windowInset)
                .padding([.bottom, .trailing], BrowserChrome.windowInset)
        }
    }

    private func limitedSidebarWidth(_ width: CGFloat) -> CGFloat {
        min(max(width, 136), usesCompactSidebar ? 176 : 232)
    }

    private var detailsPaneWidth: CGFloat {
        guard detailPaneContainerWidth > 0 else { return 256 }
        return min(288, max(210, (detailPaneContainerWidth * 0.32).rounded()))
    }

    private var browserDetail: some View {
        let session = self.session
        let emptyState = EmptyFolderView(session: session) { perform(.newFolder) }
        return VStack(spacing: 0) {
            navigationBar
            Divider()
            if let error = session.error {
                pathError(error)
                Divider()
            }
            if let search = session.search, !search.query.isEmpty, emptyState == nil {
                searchFeedback(search)
                Divider()
            }
            HStack(spacing: 0) {
                folderContents(for: session)
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .environment(\.filePaneExclusions, overlayExclusions)
                    .overlay {
                        if let unavailable = session.unavailableVolume {
                            UnavailableLocationView(unavailable: unavailable)
                        } else {
                            emptyState?.disabled(!available(.newFolder))
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        OperationOverlay(
                            session: session,
                            softwareUpdates: softwareUpdates,
                            pathCopyConfirmation: $pathCopyConfirmation
                        ) {
                            restoreFocus(afterPromptFor: session)
                        }
                    }
                    .coordinateSpace(name: "filePane")
                    .onPreferenceChange(FilePaneOverlayFrames.self) { overlayExclusions = $0 }
                if showsDetailsPane {
                    let scope = tabs.commandScope
                    DetailsPane(
                        session: session,
                        width: detailsPaneWidth,
                        canPerform: { available($0) },
                        onShare: { urls in
                            guard tabs.commandScope == scope,
                                  session === self.session,
                                  session.commandTargets.shareableURLs == urls else { return }
                            perform(.share)
                        },
                        onProperties: { subject, properties in
                            guard tabs.commandScope == scope,
                                  session === self.session,
                                  available(.properties),
                                  let window = commandWindow,
                                  DetailsPaneSubject(directory: session.directory, targets: session.commandTargets) == subject else { return }
                            presentProperties(for: subject, initialProperties: properties, in: window)
                        }
                    )
                    .frame(width: detailsPaneWidth)
                    .overlay(alignment: .leading) { Divider() }
                    .geometryGroup()
                    .frame(width: detailsPaneRevealed ? detailsPaneWidth : 0, alignment: .leading)
                    .clipped()
                    .onAppear {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                            detailsPaneRevealed = true
                        }
                    }
                    .transition(reduceMotion ? .identity : .move(edge: .trailing))
                }
            }
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { detailPaneContainerWidth = $0 }
            Divider()
            FileActionBar(
                session: session,
                showsDetailsPane: showsDetailsPane,
                preferences: preferences,
                canPerform: { available($0) },
                perform: { perform($0) },
                setLayout: setLayout,
                detailsSizeMenuItems: detailsSizeMenuItems
            )
        }
        .background {
            OperationSheet(session: session, windowPrompt: validWindowPrompt) { restoreFocus(afterPromptFor: session) }
        }
    }

    private func selectTab(_ tab: BrowserSession) {
        let previous = session
        tabs.select(tab)
        didSwitchTab(from: previous)
    }

    private var navigationBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                chromeButton(.back)
                chromeButton(.forward)
                chromeButton(.parent)
                chromeButton(.refresh)
            }
            .padding(.horizontal, 5)
            .frame(height: 30)
            .background {
                if #available(macOS 26, *), !reduceTransparency {
                    Capsule().fill(.clear).glassEffect()
                } else {
                    RoundedRectangle(cornerRadius: BrowserChrome.cornerRadius)
                        .fill(.quaternary)
                }
            }
            BrowserAddressBar(
                tabs: tabs, pathDraft: $pathDraft, pathFocusRequest: pathFocusRequest,
                chromeAnimation: chromeAnimation, editPath: { perform(.editPath) },
                restorePath: restorePath, follow: follow, activate: activate
            )
            .frame(minWidth: 132)
            let session = self.session
            recentMenu("Recent Locations", entries: recentHistory.locations, emptyTitle: "No recent locations", identifier: "recent-locations") { path in
                guard session === self.session else { return }
                follow(session.visit(path: path))
            }
            if session.search != nil {
                searchControls
                    .id(session.id)
                    .frame(minWidth: 148, idealWidth: 285, maxWidth: 315)
                    .layoutPriority(1)
                    .transition(.opacity.combined(with: .offset(x: 12)))
            } else {
                let search = Button { perform(.find) } label: {
                    Label("Search", systemImage: ExplorerAction.find.icon)
                        .frame(width: 112, alignment: .leading)
                        .contentShape(.rect)
                }
                .controlSize(.regular)
                .help(ExplorerAction.find.tooltip)
                .accessibilityIdentifier(ExplorerAction.find.title)
                .disabled(!available(.find))
                if #available(macOS 26, *), !reduceTransparency {
                    search.buttonStyle(.glass)
                } else {
                    search.buttonStyle(.bordered)
                }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .animation(chromeAnimation, value: session.search != nil)
    }

    private var detailsSizeMenuItems: DetailsSizeMenuItems {
        DetailsSizeMenuItems(canPerform: { available($0) }, perform: { perform($0) })
    }

    private func setLayout(_ layout: BrowseLayout) {
        guard session.search == nil, session.renameDraft == nil else { return }
        if case let .icons(size) = layout {
            preferences.set(size.rawValue, forKey: DefaultsKey.iconGridSize)
        } else if case let .icons(size) = session.browseLayout {
            preferences.set(size.rawValue, forKey: DefaultsKey.iconGridSize)
        }
        session.browseLayout = layout
        preferences.set(layout.rawValue, forKey: DefaultsKey.browseLayout)
        if !isEditingText { focusBrowser() }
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
            .textFieldStyle(.plain)
            .multilineTextAlignment(.leading)
            .focusEffectDisabled()
            .padding(.horizontal, 6)
            .modifier(BrowserFieldFrame(isFocused: focus == .search(session.id)))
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

    private func restoreFocus(afterPromptFor session: BrowserSession) {
        if session === self.session, !isEditingText, session.renameDraft == nil { focusBrowser() }
    }

    private func chromeButton(_ action: ExplorerAction) -> some View {
        ExplorerChromeButton(action: action, enabled: available(action)) { perform(action) }
    }

    fileprivate static let textEditorMenuActions = ExplorerAction.tabActions.union([.editPath, .find, .toggleSidebar, .toggleDetailsPane])

    private var isEditingText: Bool { pathDraft != nil || focus == searchFocus }

    private var validWindowPrompt: BrowserSheetPrompt? {
        guard let pendingPrompt, isValid(pendingPrompt.command, in: windowReference.window) else { return nil }
        return pendingPrompt.prompt
    }

    private var commandWindow: NSWindow? {
        guard validWindowPrompt == nil, let window = windowReference.window,
              window.attachedSheet == nil, window.sheetParent == nil else { return nil }
        return window
    }

    private func menuCommandWindow(allowingTextEditor: Bool = false) -> NSWindow? {
        guard let window = commandWindow, window.isKeyWindow,
              allowingTextEditor || !(window.firstResponder is NSTextView) else { return nil }
        return window
    }

    private func commandSnapshot(in window: NSWindow, layout: BrowseLayout? = nil) -> CommandSnapshot {
        CommandSnapshot(window: window, session: session, scope: tabs.commandScope, layout: layout)
    }

    private func contextMenuCommand(for session: BrowserSession, layout: BrowseLayout) -> CommandSnapshot? {
        guard let window = menuCommandWindow(), !isEditingText,
              session === self.session, session.visibleLayout == layout,
              session.renameDraft == nil else { return nil }
        return commandSnapshot(in: window, layout: layout)
    }

    private func isValid(_ command: CommandSnapshot, in window: NSWindow?) -> Bool {
        guard window === command.window, tabs.active === command.session,
              tabs.commandScope == command.scope else { return false }
        return command.layout.map { command.session.visibleLayout == $0 } ?? true
    }

    private func contextActions(for urls: Set<URL>, clickedURL: URL?, in session: BrowserSession, layout: BrowseLayout) -> FileContextActions? {
        guard let initial = contextMenuCommand(for: session, layout: layout),
              let entries = urls.isEmpty ? [] : session.listing.entries(matching: urls) else { return nil }
        let scope = initial.scope
        let context = CommandTargets(entries: entries, clickedURL: clickedURL)
        let file = context.single.flatMap { $0.isFolder ? nil : $0.url }
        let applications = file.map { NSWorkspace.shared.urlsForApplications(toOpen: $0) } ?? []
        let menuLocation = initial.window.mouseLocationOutsideOfEventStream
        return FileContextActions(context: context, applications: applications, available: {
            available($0, targets: $1, inContext: true)
        }) { action in
            guard let command = contextMenuCommand(for: session, layout: layout), command.scope == scope,
                  let entries = urls.isEmpty ? [] : session.listing.entries(matching: urls) else { return }
            switch action {
            case let .explorer(action):
                let context = CommandTargets(entries: entries, clickedURL: clickedURL)
                perform(action, context: context.forAction(action))
            case let .openWith(application):
                guard let file, entries.first?.isFolder == false else { return }
                performFileApplicationAction(.openWith(application), file: file, in: command.session, scope: command.scope)
            case .selectDefaultApplication:
                guard let file, entries.first?.isFolder == false, !applications.isEmpty else { return }
                let id = UUID()
                let prompt = BrowserSheetPrompt.selectDefaultApp(id: id, file: file, applications: applications) { application in
                    guard finishPrompt(id, for: command), let application,
                          session.listing.entries(matching: urls)?.first?.isFolder == false else { return }
                    performFileApplicationAction(.setDefault(application), file: file, in: session, scope: scope)
                }
                pendingPrompt = PendingPrompt(prompt: prompt, command: command)
            case .share:
                let targets = CommandTargets(entries: entries, clickedURL: clickedURL).forAction(.share)
                guard available(.share, targets: targets, inContext: true) else { return }
                Self.share(
                    targets,
                    in: command.window,
                    at: command.window.mouseLocationOutsideOfEventStream,
                    fallbackPoint: menuLocation
                )
            }
        }
    }

    static func share(
        _ targets: CommandTargets,
        in window: NSWindow,
        at windowPoint: NSPoint? = nil,
        fallbackPoint: NSPoint? = nil,
        present: ([URL], NSRect, NSView, NSRectEdge) -> Void = { files, anchor, view, edge in
            NSSharingServicePicker(items: files).show(relativeTo: anchor, of: view, preferredEdge: edge)
        }
    ) {
        let files = targets.shareableURLs
        guard !files.isEmpty, let view = window.contentView else { return }
        let candidates = [windowPoint ?? window.mouseLocationOutsideOfEventStream, fallbackPoint]
            .compactMap { $0 }
            .map { view.convert($0, from: nil) }
        let origin = candidates.first(where: { view.bounds.contains($0) })
            ?? NSPoint(x: view.bounds.midX, y: view.bounds.midY)
        let anchor = NSRect(origin: origin, size: NSSize(width: 1, height: 1))
        present(files, anchor, view, windowPoint == nil ? .minY : .maxX)
    }

    private func performFileApplicationAction(_ action: FileApplicationAction, file: URL, in session: BrowserSession, scope: BrowserTabs.CommandScope) {
        Task { [weak session, tabs] in
            guard let session, tabs.commandScope == scope, tabs.active === session else { return }
            do {
                try await action.perform(on: file)
                if case .setDefault = action {
                    session.invalidateSelectionMetadata()
                }
            } catch {
                guard tabs.commandScope == scope else { return }
                session.reportApplicationFailure(action, file: file, scope: scope.items, error: error)
            }
        }
    }

    static func isActionAvailable(
        _ action: ExplorerAction,
        session: BrowserSession,
        targets: CommandTargets,
        isEditingText: Bool,
        browserIsFocused: Bool,
        inContext: Bool = false,
        detailsSize: DetailsSize = .standard,
        canAddFavorite: (URL) -> Bool = { _ in false }
    ) -> Bool {
        guard session.canPerform(action, on: targets) else { return false }
        switch action {
        case .quickLook: return !isEditingText && (inContext || browserIsFocused)
        case .newFolder, .properties, .share: return !isEditingText
        case .addToFavorites: return targets.single.map { canAddFavorite($0.url) } == true
        case .increaseDetailsSize, .decreaseDetailsSize:
            return !isEditingText && detailsSize.adjusted(by: action == .increaseDetailsSize ? 1 : -1) != nil
        default: return true
        }
    }

    private func available(_ action: ExplorerAction, targets: CommandTargets? = nil, inContext: Bool = false) -> Bool {
        let resolvedTargets = targets ?? (action.usesTargets ? session.commandTargets : CommandTargets(entries: []))
        return Self.isActionAvailable(
            action,
            session: session,
            targets: resolvedTargets,
            isEditingText: isEditingText,
            browserIsFocused: browserIsFocused,
            inContext: inContext,
            detailsSize: detailsSize,
            canAddFavorite: { sidebarFavorites.canAdd($0) }
        )
    }

    private func performMenuAction(_ action: ExplorerAction) {
        guard menuCommandWindow(allowingTextEditor: Self.textEditorMenuActions.contains(action)) != nil else { return }
        perform(action)
    }

    private func handleInputAlias(_ action: ExplorerAction, eventType: NSEvent.EventType) -> Bool {
        switch action {
        case .newTab, .closeTab, .editPath:
            performMenuAction(action)
            return true
        case .find:
            guard available(action) else { return false }
            performMenuAction(action)
            return true
        case .clearSearch:
            guard !isEditingText || focus == searchFocus,
                  session.renameDraft == nil, NSApp.keyWindow?.attachedSheet == nil else { return false }
            let clearedTypeSelect = session.clearTypeSelect()
            if !available(.clearSearch) { return clearedTypeSelect }
        default:
            if eventType == .keyDown {
                guard !isEditingText, action != .back || browserIsFocused else { return false }
                if ExplorerAction.detailsSizeActions.contains(action) {
                    guard session.visibleLayout == .details else { return false }
                    perform(action)
                    return true
                }
            }
        }
        let targets = session.commandTargets
        guard available(action, targets: targets) else { return eventType == .keyDown && action == .back }
        execute(action, targets: targets, inContext: false)
        return true
    }

    private func perform(_ action: ExplorerAction, context: CommandTargets? = nil) {
        let targets = context ?? session.commandTargets
        guard available(action, targets: targets, inContext: context != nil) else { return }
        execute(action, targets: targets, inContext: context != nil)
    }

    private func execute(_ action: ExplorerAction, targets: CommandTargets, inContext: Bool) {
        guard let window = commandWindow else { return }
        switch action {
        case .back:
            follow(session.back())
        case .forward:
            follow(session.forward())
        case .parent:
            if let parent = session.parent { follow(session.visit(parent)) }
        case .refresh:
            session.refreshCurrentFolder()
        case .newFolder:
            browserFocusRequest = nil
            pathDraft = nil
            focus = nil
            session.createNewFolder()
        case .openInTerminal, .openInCodeEditor:
            openDevelopmentTool(action, entry: targets.single, in: window)
        case .editPath:
            session.cancelRename()
            browserFocusRequest = nil
            focus = nil
            if pathDraft == nil { pathDraft = session.directory?.path ?? "" }
            pathFocusRequest = UUID()
        case .find:
            browserFocusRequest = nil
            pathDraft = nil
            session.beginSearch()
            focus = searchFocus
        case .clearSearch:
            session.endSearch()
            focusBrowser()
        case .open:
            if let entry = targets.single { activate(entry) }
        case .quickLook:
            guard let url = targets.single?.url, window.isKeyWindow else { return }
            session.resetTypeSelect()
            if inContext { focusBrowser() }
            showQuickLook(url, in: window)
        case .rename:
            if inContext, let entry = targets.single { session.selection = [entry.url] }
            browserFocusRequest = nil
            pathDraft = nil
            focus = nil
            session.beginRename()
        case .trash:
            session.moveToTrash(targets.entries)
        case .copyFiles, .cutFiles:
            let urls = targets.urls
            let operation: TransferOperation = action == .cutFiles ? .move : .copy
            if !urls.isEmpty, !clipboard.write(urls, for: operation) {
                session.reportClipboardFailure(for: urls, operation: operation)
            }
        case .copyPath, .copyCurrentFolderPath:
            let selection = action == .copyPath ? targets.urls : []
            let urls = selection.isEmpty ? [session.directory].compactMap { $0 } : selection
            if clipboard.writePaths(urls) {
                let confirmation = PathCopyConfirmation(count: urls.count)
                pathCopyConfirmation = confirmation
                AccessibilityNotification.Announcement(confirmation.message).post()
            }
        case .pasteFiles:
            session.paste(from: clipboard)
        case .addToFavorites:
            if let folder = targets.single { sidebarFavorites.add(folder.url) }
        case .toggleSidebar:
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                sidebarIsVisible.toggle()
            }
        case .toggleDetailsPane:
            if showsDetailsPane {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    showsDetailsPane = false
                }
                detailsPaneRevealed = false
            } else {
                showsDetailsPane = true
            }
            preferences.set(showsDetailsPane, forKey: DefaultsKey.showsDetailsPane)
        case .properties:
            if let subject = DetailsPaneSubject(directory: session.directory, targets: targets) {
                presentProperties(for: subject, initialProperties: nil, in: window)
            }
        case .share:
            Self.share(targets, in: window)
        case .newTab:
            let previous = session
            let request = tabs.open(at: initialDirectory)
            didSwitchTab(from: previous)
            follow(request)
        case .closeTab:
            closeTab(session)
        case .increaseDetailsSize, .decreaseDetailsSize:
            guard let next = detailsSize.adjusted(by: action == .increaseDetailsSize ? 1 : -1) else { return }
            detailsSize = next
            preferences.set(next.rawValue, forKey: DefaultsKey.detailsSize)
        }
    }

    private func finishPrompt(_ id: UUID, for command: CommandSnapshot) -> Bool {
        guard pendingPrompt?.prompt.id == id else { return false }
        pendingPrompt = nil
        guard isValid(command, in: windowReference.window) else { return false }
        restoreFocus(afterPromptFor: command.session)
        return true
    }

    private func presentProperties(for subject: DetailsPaneSubject, initialProperties: ItemProperties?, in window: NSWindow) {
        let command = commandSnapshot(in: window)
        let id = UUID()
        let request = DetailsPaneRequest(session: command.session, subject: subject)
        let prompt = BrowserSheetPrompt.properties(id: id, request: request, initialProperties: initialProperties) {
            _ = finishPrompt(id, for: command)
        }
        pendingPrompt = PendingPrompt(prompt: prompt, command: command)
    }

    private func openDevelopmentTool(_ action: ExplorerAction, entry: FileEntry?, in window: NSWindow) {
        let command = commandSnapshot(in: window)
        guard let directory = command.session.directory else { return }
        let target = entry?.url ?? directory
        if action == .openInTerminal {
            let folder = entry?.isFolder == false ? target.deletingLastPathComponent() : target
            let terminal = configuredApplication(.terminal)
                ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
                ?? URL(filePath: "/System/Applications/Utilities/Terminal.app")
            performFileApplicationAction(.openWith(terminal), file: folder, in: command.session, scope: command.scope)
            return
        }
        if let editor = configuredApplication(.codeEditor) {
            performFileApplicationAction(.openWith(editor), file: target, in: command.session, scope: command.scope)
            return
        }
        Task { @MainActor in
            guard isValid(command, in: commandWindow),
                  let editor = await DevelopmentApplication.codeEditor.choose(in: command.window),
                  isValid(command, in: windowReference.window) else { return }
            if let entry, command.session.listing.entries(matching: [entry.url]) == nil { return }
            preferences.set(editor.path, forKey: DevelopmentApplication.codeEditor.pathKey)
            performFileApplicationAction(.openWith(editor), file: target, in: command.session, scope: command.scope)
        }
    }

    private func configuredApplication(_ application: DevelopmentApplication) -> URL? {
        guard let path = preferences.string(forKey: application.pathKey), !path.isEmpty else { return nil }
        return URL(filePath: path)
    }

    private func closeTab(_ tab: BrowserSession) {
        guard commandWindow != nil else { return }
        detailsState.removeScroll(for: tab.id)
        let previous = session
        if tabs.close(tab) {
            didSwitchTab(from: previous)
        } else {
            closeWindow()
        }
    }

    private func didSwitchTab(from previous: BrowserSession) {
        guard previous !== session else { return }
        if previous.renameDraft?.isSubmitting == false { previous.cancelRename() }
        pathDraft = nil
        focusBrowser()
    }

    private func showQuickLook(_ url: URL, in window: NSWindow) {
        let session = self.session
        let scope = session.itemScope
        let layout = session.visibleLayout
        previewedSelection = nil
        quickLook.show(url, in: window) { [weak session, tabs, columns = $gridColumnCount, revealed = $previewedSelection] current, arrow in
            guard let session, session === tabs.active, session.itemScope == scope, session.visibleLayout == layout,
                  let next = session.listing.previewNeighbor(of: current, arrow: arrow,
                                                             columns: layout == .details ? nil : columns.wrappedValue) else { return nil }
            session.selection = [next]
            revealed.wrappedValue = next
            return next
        }
    }

    private func activate(_ entry: FileEntry) {
        guard session.renameDraft == nil, commandWindow != nil else { return }
        if entry.isFolder {
            follow(session.visit(entry.url))
        } else {
            performFileApplicationAction(.open, file: entry.url, in: session, scope: tabs.commandScope)
        }
    }

    private func restorePath() {
        session.cancelNavigation()
        focusBrowser()
    }

    private func focusBrowser() {
        pathDraft = nil
        focus = nil
        browserFocusRequest = UUID()
    }

    private func ejectVolume(_ volume: MountedVolume) {
        let targetSession = session
        Task {
            if case let .failure(error) = await mountedVolumes.eject(volume) {
                let receiver = targetSession.isClosed ? tabs.active : targetSession
                guard !receiver.isClosed else { return }
                receiver.reportEjectFailure(volume: volume, reason: error.localizedDescription)
            }
        }
    }

    private func follow(_ request: Task<Void, Never>?) {
        guard let request else { return }
        let session = self.session
        let activation = tabs.activation
        let editRequest = pathFocusRequest
        Task {
            await request.value
            guard tabs.activation == activation, pathFocusRequest == editRequest, !request.isCancelled,
                  session.error == nil, session.directory != nil else { return }
            focusBrowser()
        }
    }
}

private struct ExplorerChromeButton: View {
    let action: ExplorerAction
    let enabled: Bool
    let perform: () -> Void

    var body: some View {
        Button(action: perform) {
            Label(action.title, systemImage: action.icon)
                .labelStyle(.iconOnly)
                .frame(width: 26, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .modifier(HoverHighlight(destructive: action == .trash))
        .help(action.tooltip)
        .accessibilityLabel(action.title)
        .accessibilityIdentifier(action.title)
        .disabled(!enabled)
    }
}

private struct ExplorerFocusedActions: View {
    let session: BrowserSession
    let isEditingText: Bool
    let browserIsFocused: Bool
    let detailsSize: DetailsSize
    let sidebarFavorites: SidebarFavorites
    let perform: (ExplorerAction) -> Void

    private var enabledActions: Set<ExplorerAction> {
        if isEditingText || session.renameDraft != nil {
            let findAvailable = ExplorerView.isActionAvailable(
                .find,
                session: session,
                targets: CommandTargets(entries: []),
                isEditingText: isEditingText,
                browserIsFocused: browserIsFocused,
                detailsSize: detailsSize,
                canAddFavorite: { sidebarFavorites.canAdd($0) }
            )
            return findAvailable
                ? ExplorerView.textEditorMenuActions
                : ExplorerView.textEditorMenuActions.subtracting([.find])
        }
        let targets = session.commandTargets
        return Set(ExplorerAction.allCases.filter { action in
            action != .share && ExplorerView.isActionAvailable(
                action,
                session: session,
                targets: targets,
                isEditingText: isEditingText,
                browserIsFocused: browserIsFocused,
                detailsSize: detailsSize,
                canAddFavorite: { sidebarFavorites.canAdd($0) }
            ) && (action != .open || browserIsFocused)
        })
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .focusedSceneValue(\.explorerActions, ExplorerWindowActions(perform: perform, enabled: enabledActions))
    }
}

private struct RenameSelectionObserver: View {
    let session: BrowserSession

    var body: some View {
        if let draft = session.renameDraft {
            Color.clear
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .onChange(of: session.selection) { _, selection in
                    if session.renameDraft === draft, !draft.isSubmitting, selection != [draft.source] {
                        session.cancelRename()
                    }
                }
        }
    }
}

private struct FileActionBar: View {
    let session: BrowserSession
    let showsDetailsPane: Bool
    let preferences: UserDefaults
    let canPerform: (ExplorerAction) -> Bool
    let perform: (ExplorerAction) -> Void
    let setLayout: (BrowseLayout) -> Void
    let detailsSizeMenuItems: DetailsSizeMenuItems

    var body: some View {
        HStack(spacing: 6) {
            Button { perform(.newFolder) } label: {
                Label(ExplorerAction.newFolder.title, systemImage: ExplorerAction.newFolder.icon)
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 6)
                    .frame(height: 24)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .tint(.primary)
            .help(ExplorerAction.newFolder.tooltip)
            .modifier(HoverHighlight())
            .disabled(!canPerform(.newFolder))
            Divider().frame(height: 14).padding(.horizontal, 4)
            actionButton(.cutFiles)
            actionButton(.copyFiles)
            actionButton(.pasteFiles)
            Divider()
                .frame(height: 14)
                .padding(.horizontal, 3)
            actionButton(.rename)
            Divider().frame(height: 14).padding(.horizontal, 3)
            actionButton(.trash)
            Spacer(minLength: 0)
            if session.search == nil, session.directory != nil, !session.isUnavailable {
                ViewThatFits(in: .horizontal) {
                    Text(session.selection.isEmpty
                         ? (session.rows.count == 1 ? "1 item" : "\(session.rows.count.formatted()) items")
                         : "\(session.selection.count.formatted()) of \(session.rows.count.formatted()) selected")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .padding(.trailing, 8)
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            layoutMenu
            Divider().frame(height: 14).padding(.horizontal, 3)
            detailsPaneToggle
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("file-actions")
    }

    private func actionButton(_ action: ExplorerAction) -> some View {
        ExplorerChromeButton(action: action, enabled: canPerform(action)) { perform(action) }
    }

    private var detailsPaneToggle: some View {
        let label = showsDetailsPane ? "Hide Details Pane" : "Show Details Pane"
        return Button { perform(.toggleDetailsPane) } label: {
            Label("Details", systemImage: ExplorerAction.toggleDetailsPane.icon)
                .font(.callout.weight(.medium))
                .padding(.horizontal, 6)
                .frame(height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(showsDetailsPane ? Color.accentColor : Color.primary)
        .background(showsDetailsPane ? Color.accentColor.opacity(0.14) : Color.clear, in: .rect(cornerRadius: 6))
        .modifier(HoverHighlight())
        .help("\(label) (⌥⌘I)")
        .accessibilityLabel(label)
        .accessibilityValue(showsDetailsPane ? "Shown" : "Hidden")
        .accessibilityIdentifier("details-pane-toggle")
        .disabled(!canPerform(.toggleDetailsPane))
    }

    private var layoutMenu: some View {
        Menu {
            if session.visibleLayout == .details {
                Button("Icon Grid") {
                    let size = preferences.string(forKey: ExplorerView.DefaultsKey.iconGridSize).flatMap(BrowseLayout.IconSize.init(rawValue:))
                    setLayout(.icons(size ?? .medium))
                }
            }
            Picker("View", selection: Binding(get: { session.visibleLayout }, set: { setLayout($0) })) {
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
            if session.visibleLayout == .details {
                Divider()
                detailsSizeMenuItems
            }
        } label: {
            Label("View", systemImage: session.visibleLayout == .details ? "list.bullet" : "square.grid.2x2")
        }
        .menuStyle(.borderlessButton)
        .controlSize(.small)
        .fixedSize()
        .padding(.horizontal, 5)
        .frame(height: 24)
        .modifier(HoverHighlight())
        .help("View")
        .accessibilityIdentifier("browse-layout")
        .disabled(session.search != nil || session.renameDraft != nil || session.isUnavailable)
    }
}

private struct EmptyFolderView: View {
    let isSearch: Bool
    let newFolder: () -> Void

    init?(session: BrowserSession, newFolder: @escaping () -> Void) {
        guard session.directory != nil, !session.isUnavailable, session.error == nil, session.rows.isEmpty else { return nil }
        if let search = session.search {
            guard !search.query.isEmpty, !search.isSearching, search.skippedFolders.isEmpty else { return nil }
        }
        isSearch = session.search != nil
        self.newFolder = newFolder
    }

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: isSearch ? "doc.text.magnifyingglass" : "folder.fill")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(Color.blue.gradient)
                .accessibilityHidden(true)
                .padding(.bottom, 8)
                .allowsHitTesting(false)
            Text(isSearch ? "No matching files" : "This folder is empty")
                .font(.title3.weight(.semibold))
                .accessibilityIdentifier(isSearch ? "search-status" : "empty-folder")
                .allowsHitTesting(false)
            if isSearch {
                Text("Try a shorter name or press Esc to exit search.")
                    .foregroundStyle(.secondary)
            } else {
                Button(ExplorerAction.newFolder.tooltip, action: newFolder)
                    .buttonStyle(.link)
                    .font(.body.weight(.medium))
                    .accessibilityIdentifier("empty-new-folder")
            }
        }
        .multilineTextAlignment(.center)
    }
}

private struct UnavailableLocationView: View {
    let unavailable: BrowserSession.UnavailableVolume

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "externaldrive.badge.xmark")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
                .padding(.bottom, 6)
            Text(unavailable.title)
                .font(.title3.weight(.semibold))
                .accessibilityIdentifier("unavailable-volume-title")
            Text(unavailable.message)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 360)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(unavailable.title)
        .accessibilityIdentifier("unavailable-volume")
    }
}

struct HoverHighlight: ViewModifier {
    var color: Color = .primary
    var destructive = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    func body(content: Content) -> some View {
        let highlighted = isEnabled && hovered
        return content
            .contentShape(.rect)
            .foregroundColor(destructive && highlighted ? .red : nil)
            .background((destructive ? Color.red : color).opacity(highlighted ? 0.12 : 0), in: .rect(cornerRadius: 6))
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: hovered)
    }
}

struct BrowserFieldFrame: ViewModifier {
    let isFocused: Bool

    func body(content: Content) -> some View {
        content
            .frame(height: 30)
            .background(BrowserChrome.pane, in: .rect(cornerRadius: BrowserChrome.cornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: BrowserChrome.cornerRadius)
                    .strokeBorder(isFocused ? .accentColor : Color(nsColor: .separatorColor), lineWidth: isFocused ? 2 : 1)
                    .allowsHitTesting(false)
            }
    }
}
