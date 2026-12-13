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

private enum FolderSymbols {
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
        case details(BrowserSession.ID)
    }

    private enum DefaultsKey {
        static let browseLayout = "browseLayout"
        static let detailsSize = "detailsSize"
        static let iconGridSize = "iconGridSize"
    }

    private struct Location {
        let name: String
        let icon: String
        let url: URL
    }

    private struct PathCopyConfirmation {
        let id = UUID()
        let count: Int

        var message: String { count == 1 ? "Path copied" : "\(count) paths copied" }
    }

    private struct FavoriteFrames: PreferenceKey {
        static let defaultValue: [URL: Anchor<CGRect>] = [:]

        static func reduce(value: inout [URL: Anchor<CGRect>], nextValue: () -> [URL: Anchor<CGRect>]) {
            value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
        }
    }

    private final class WindowReference {
        weak var window: NSWindow?
    }

    let recentHistory: RecentHistory
    let sidebarFavorites: SidebarFavorites
    let closeWindow: () -> Void
    private let preferences: UserDefaults

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sidebarIsVisible = true
    @State private var sidebarWidth: CGFloat = 196
    @GestureState private var sidebarDrag: CGFloat = 0
    @State private var tabs: BrowserTabs
    @State private var tabActivation = UUID()
    @State private var pathDraft: String?
    @State private var pathFocusRequest = UUID()
    @State private var gridFocusRequest: UUID?
    @State private var gridIsFocused = false
    @State private var gridColumnCount = 1
    @State private var quickLook = QuickLookPreview()
    @State private var previewedSelection: URL?
    @State private var windowReference = WindowReference()
    @State private var hoveredTab: TabHover?
    @State private var usesCompactSidebar = false
    @State private var detailsSize: DetailsSize
    @State private var pathCopyConfirmation: PathCopyConfirmation?
    @FocusState private var focus: Control?

    private let clipboard = FileClipboard.shared
    private let home = FileManager.default.homeDirectoryForCurrentUser
    private let environment = ProcessInfo.processInfo.environment

    private var session: BrowserSession { tabs.active }
    private var chromeAnimation: Animation? { reduceMotion ? nil : .easeOut(duration: 0.16) }
    private var searchFocus: Control { .search(session.id) }
    private var detailsFocus: Control { .details(session.id) }
    private var browserIsFocused: Bool { session.visibleLayout == .details ? focus == detailsFocus : gridIsFocused }
    private var initialDirectory: URL {
        environment["FILE_EXPLORER_INITIAL_DIRECTORY"].map {
            URL(fileURLWithPath: $0, isDirectory: true)
        } ?? home
    }

    init(recentHistory: RecentHistory, sidebarFavorites: SidebarFavorites, preferences: UserDefaults, closeWindow: @escaping () -> Void) {
        self.recentHistory = recentHistory
        self.sidebarFavorites = sidebarFavorites
        self.preferences = preferences
        self.closeWindow = closeWindow
        let tabs = BrowserTabs { BrowserSession(recentHistory: recentHistory) }
        if let savedLayout = preferences.string(forKey: DefaultsKey.browseLayout).flatMap(BrowseLayout.init(rawValue:)) {
            tabs.active.browseLayout = savedLayout
        }
        _tabs = State(initialValue: tabs)
        let savedSize = (preferences.object(forKey: DefaultsKey.detailsSize) as? Int).flatMap(DetailsSize.init(rawValue:))
        _detailsSize = State(initialValue: savedSize ?? .standard)
    }

    var body: some View {
        let session = self.session
        VStack(spacing: 0) {
            titleBar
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
        .containerBackground(.clear, for: .window)
        .onGeometryChange(for: Bool.self, of: { $0.size.width < 850 }) { usesCompactSidebar = $0 }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .ignoresSafeArea(.container, edges: .top)
        .focusedSceneValue(\.explorerActions, ExplorerWindowActions(perform: performMenuAction, enabled: menuActions))
        .background(BrowserInputAliases(quickLook: quickLook, windowChanged: { windowReference.window = $0 }) { action, eventType in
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
                if ExplorerAction.detailsSizeActions.contains(action) {
                    guard session.visibleLayout == .details else { return false }
                    perform(action)
                    return true
                }
                if (action == .rename || action == .trash || action == .newFolder || ExplorerAction.clipboardActions.contains(action)),
                   !available(action) { return false }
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
        .onChange(of: session.itemScope) { quickLook.dismiss() }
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
            DetailsTable(session: session, size: detailsSize, pendingCut: pendingCut, isVisible: showDetails, previewedSelection: previewedSelection, contextActions: { urls, clickedURL in
                contextActions(for: urls, clickedURL: clickedURL, in: session, layout: .details)
            }, sizeActions: detailsSizeMenuItems) { entry in
                if session === self.session { activate(entry) }
            }
            .environment(\.defaultMinListRowHeight, detailsSize.iconSize + 10)
            .focused($focus, equals: .details(session.id))
            .opacity(showDetails ? 1 : 0)
            .disabled(!showDetails)
            .allowsHitTesting(showDetails)
            .accessibilityHidden(!showDetails)
            .overlay {
                if showDetails { FilePaneDrag(session: session, detailsSize: detailsSize, takeFocus: focusBrowser) }
            }

            if case let .icons(size) = layout {
                IconGrid(
                    session: session, size: size, pendingCut: pendingCut, focusRequest: gridFocusRequest,
                    isFocused: gridIsFocused, previewedSelection: previewedSelection,
                    columnsChanged: { gridColumnCount = $0 },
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
                    },
                    contextActions: { urls, clickedURL in
                        contextActions(for: urls, clickedURL: clickedURL, in: session, layout: layout)
                    }
                )
                .id(session.id)
                .transition(.opacity)
            }
        }
        .animation(chromeAnimation, value: showDetails)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var visibleSidebarWidth: CGFloat {
        sidebarIsVisible ? limitedSidebarWidth(limitedSidebarWidth(sidebarWidth) + sidebarDrag) : 0
    }

    private var browserSplit: some View {
        let width = limitedSidebarWidth(sidebarWidth)
        return HStack(spacing: 0) {
            if sidebarIsVisible {
                sidebar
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
            folderContents(for: session)
                .overlay { emptyState?.disabled(!available(.newFolder)) }
                .overlay(alignment: .bottomTrailing) {
                    VStack(alignment: .trailing, spacing: 6) {
                        pathCopyToast
                        operationProgress(for: session)
                    }
                    .padding(10)
                }
            Divider()
            fileActionBar
        }
        .background(BrowserSheetPresenter(prompt: prompt(for: session)))
    }

    private var titleBar: some View {
        let toggleLabel = sidebarIsVisible ? "Hide Sidebar" : "Show Sidebar"
        let windowControlsWidth: CGFloat = 84
        let windowControlsCenterY: CGFloat = 16
        let sidebarButtonWidth: CGFloat = 32
        return GeometryReader { geometry in
            HStack(spacing: 0) {
                Button {
                    perform(.toggleSidebar)
                } label: {
                    Label(toggleLabel, systemImage: "sidebar.left")
                        .labelStyle(.iconOnly)
                        .frame(width: sidebarButtonWidth, height: 26)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .help("\(toggleLabel) (⌘B)")
                .accessibilityIdentifier("sidebar-toggle")
                .titleBarRegion(.sidebar)
                .offset(y: windowControlsCenterY - BrowserChrome.windowInset - BrowserChrome.tabHeight / 2)

                tabBar(windowWidth: geometry.size.width)
                    .padding(.leading, max(8, visibleSidebarWidth - windowControlsWidth - sidebarButtonWidth))
            }
            .padding(.leading, windowControlsWidth)
        }
        .frame(height: BrowserChrome.tabHeight)
        .padding(.top, BrowserChrome.windowInset)
        .background {
            Rectangle()
                .fill(.clear)
                .contentShape(.rect)
                .gesture(WindowDragGesture())
        }
        .overlayPreferenceValue(TitleBarRegions.self) { anchors in
            GeometryReader { geometry in
                TitleBarMouseEvents(regions: anchors.mapValues { geometry[$0] }) { id in
                    if let tab = tabs.sessions.first(where: { $0.id == id }) { closeTab(tab) }
                } hover: { target in
                    if hoveredTab != target { hoveredTab = target }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func tabBar(windowWidth: CGFloat) -> some View {
        let items = tabItems
        return GeometryReader { geometry in
            let width = min(236, max(156, (156 + (windowWidth - 720) / 6).rounded()))
            let spacing: CGFloat = 4
            let stride = width + spacing
            let contentWidth = CGFloat(items.count) * stride - spacing
            let tabSpace = geometry.size.width - 30
            let overflowing = contentWidth > tabSpace
            let available = max(0, tabSpace - (overflowing ? 44 : 0))
            let visibleCount = max(1, Int((available + spacing) / stride))
            let viewport = min(contentWidth, available, CGFloat(visibleCount) * stride - spacing)
            HStack(spacing: 4) {
                ScrollViewReader { scroll in
                    ScrollView(.horizontal) {
                        HStack(spacing: spacing) {
                            ForEach(items, id: \.tab.id) { tab, label in
                                tabButton(tab, title: label, width: width)
                                    .id(tab.id)
                                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .leading)))
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollIndicators(.never)
                    .scrollTargetBehavior(.viewAligned)
                    .defaultScrollAnchor(.trailing, for: .sizeChanges)
                    .task(id: viewport) {
                        guard overflowing else { return }
                        do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
                        scroll.scrollTo(session.id, anchor: .trailing)
                    }
                    .onChange(of: tabs.sessions.count) { scroll.scrollTo(session.id, anchor: .trailing) }
                    .onChange(of: session.id) { _, id in scroll.scrollTo(id, anchor: .trailing) }
                }
                .frame(width: viewport)
                .titleBarRegion(.viewport)
                if overflowing {
                    Spacer(minLength: 0)
                    tabOverflowMenu(items)
                        .frame(width: 36)
                        .titleBarRegion(.overflow)
                }
                chromeButton(.newTab)
                    .titleBarRegion(.newTab)
                if !overflowing { Spacer(minLength: 0) }
            }
            .frame(height: geometry.size.height)
            .animation(chromeAnimation, value: items.count)
        }
        .padding(.trailing, BrowserChrome.windowInset)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tabs")
        .accessibilityIdentifier("browser-tabs")
    }

    private func tabOverflowMenu(_ items: [(tab: BrowserSession, label: String)]) -> some View {
        let duplicates = Dictionary(grouping: items, by: \.label)
        let menuItems = items.enumerated().map { index, item in
            let label = duplicates[item.label]?.count == 1 ? item.label : "\(item.label) (Tab \(index + 1))"
            return (tab: item.tab, label: label)
        }
        return Menu {
            Picker("Tabs", selection: Binding(get: { session.id }, set: { id in
                if let tab = tabs.sessions.first(where: { $0.id == id }) { selectTab(tab) }
            })) {
                ForEach(menuItems, id: \.tab.id) { tab, label in
                    Text(label)
                        .tag(tab.id)
                        .help(tab.directory?.path ?? label)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 22, height: 24)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Show All Tabs")
        .accessibilityLabel("Show All Tabs")
        .accessibilityIdentifier("tab-overflow")
    }

    private var tabItems: [(tab: BrowserSession, label: String)] {
        let items = tabs.sessions.map { tab in
            let title = tab.directory.map { url in
                if url.path == home.path { return "Home" }
                return url.path == "/" ? "/" : url.lastPathComponent
            }
            return (tab: tab, label: title ?? "New Tab")
        }
        let paths = Dictionary(grouping: items, by: \.label).mapValues { group in
            Set(group.compactMap { $0.tab.directory?.path })
        }
        return items.map { item in
            guard let url = item.tab.directory, url.path != "/", let matches = paths[item.label], matches.count > 1 else { return item }
            let parent = url.deletingLastPathComponent()
            return (item.tab, "\(item.label) — \(parent.path == "/" ? "/" : parent.lastPathComponent)")
        }
    }

    private func selectTab(_ tab: BrowserSession) {
        let previous = session
        tabs.select(tab)
        didSwitchTab(from: previous)
    }

    private func tabButton(_ tab: BrowserSession, title: String, width: CGFloat) -> some View {
        BrowserTabButton(id: tab.id, title: title, help: tab.directory?.path ?? title, width: width, isSelected: tab === session,
            hover: hoveredTab, select: { selectTab(tab) }, close: { closeTab(tab) })
            .titleBarRegion(.tab(tab.id))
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

    private var fileActionBar: some View {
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
            .disabled(!available(.newFolder))
            Divider().frame(height: 14).padding(.horizontal, 4)
            chromeButton(.cutFiles)
            chromeButton(.copyFiles)
            chromeButton(.pasteFiles)
            Divider()
                .frame(height: 14)
                .padding(.horizontal, 3)
            chromeButton(.rename)
            Divider().frame(height: 14).padding(.horizontal, 3)
            chromeButton(.trash)
            Spacer(minLength: 0)
            if session.search == nil, session.directory != nil {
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
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("file-actions")
    }

    private var layoutMenu: some View {
        Menu {
            if session.visibleLayout == .details {
                Button("Icon Grid") {
                    let size = preferences.string(forKey: DefaultsKey.iconGridSize).flatMap(BrowseLayout.IconSize.init(rawValue:))
                    setLayout(.icons(size ?? .medium))
                }
            }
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
        .disabled(session.search != nil || session.renameDraft != nil)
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

    private var addressBar: some View {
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
                }, edit: { perform(.editPath) }, open: { entry in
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

    private var sidebar: some View {
        List {
            Section {
                ForEach(sidebarFavorites.folders, id: \.self) { folder in
                    favoriteRow(folder)
                }
                if let path = environment["FILE_EXPLORER_SIDEBAR_DIRECTORY"] {
                    let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
                    if sidebarFavorites.canAdd(url) {
                        sidebarButton(favoriteLocation(for: url))
                    }
                }
            } header: {
                Text("Favorites").foregroundStyle(.secondary)
            }
            Section {
                sidebarButton(Location(name: "Home", icon: FolderSymbols.icons[home.path] ?? "house", url: home))
            } header: {
                Text("Locations").foregroundStyle(.secondary)
            }
        }
        .listStyle(.sidebar)
        .environment(\.defaultMinListRowHeight, 29)
        .scrollContentBackground(.hidden)
        .padding(.top, 4)
        .overlayPreferenceValue(FavoriteFrames.self) { anchors in
            GeometryReader { geometry in
                SidebarFavoriteDrag(frames: anchors.mapValues { geometry[$0] }, move: sidebarFavorites.move(_:toPositionOf:))
            }
        }
        .accessibilityLabel("Locations")
        .accessibilityIdentifier("explorer-sidebar")
    }

    private func favoriteRow(_ folder: URL) -> some View {
        sidebarButton(favoriteLocation(for: folder))
            .anchorPreference(key: FavoriteFrames.self, value: .bounds) { [folder: $0] }
            .contextMenu {
                Button("Move Up") { sidebarFavorites.move(folder, by: -1) }
                    .disabled(!sidebarFavorites.canMove(folder, by: -1))
                Button("Move Down") { sidebarFavorites.move(folder, by: 1) }
                    .disabled(!sidebarFavorites.canMove(folder, by: 1))
                Divider()
                Button("Remove from Favorites") { sidebarFavorites.remove(folder) }
            }
    }

    private func sidebarButton(_ location: Location) -> some View {
        let selected = session.directory == location.url
        return Button {
            follow(session.visit(location.url))
        } label: {
            HStack(spacing: 7) {
                Image(systemName: location.icon)
                    .font(.system(size: 15, weight: .medium))
                    .symbolVariant(selected ? .fill : .none)
                    .foregroundStyle(selected ? BrowserChrome.selectedIcon : BrowserChrome.icon)
                    .frame(width: 18)
                Text(location.name)
                    .fontWeight(selected ? .semibold : .regular)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .accessibilityLabel(location.name)
        .listRowInsets(EdgeInsets(top: 2, leading: 12, bottom: 2, trailing: 8))
        .listRowBackground(
            RoundedRectangle(cornerRadius: BrowserChrome.cornerRadius)
                .fill(selected ? BrowserChrome.pane.opacity(0.85) : Color.clear)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
        )
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var pathCopyToast: some View {
        if let confirmation = pathCopyConfirmation {
            Label(confirmation.message, systemImage: "checkmark.circle.fill")
                .font(.callout.weight(.medium))
                .symbolRenderingMode(.hierarchical)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: .capsule)
                .overlay { Capsule().strokeBorder(.quaternary) }
                .shadow(color: .black.opacity(0.12), radius: 5, y: 2)
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(confirmation.message)
                .accessibilityIdentifier("path-copy-confirmation")
                .task(id: confirmation.id) {
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    guard pathCopyConfirmation?.id == confirmation.id else { return }
                    pathCopyConfirmation = nil
                }
        }
    }

    @ViewBuilder
    private func operationProgress(for session: BrowserSession) -> some View {
        if session.transferPresentation != nil || session.showsTrashProgress {
            VStack(alignment: .trailing, spacing: 6) {
                if let transfer = session.transferPresentation {
                    transferCard(transfer, in: session)
                }
                if session.showsTrashProgress {
                    trashCard
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func transferCard(_ transfer: BrowserSession.TransferPresentation, in session: BrowserSession) -> some View {
        let status = transfer.isCanceling ? "Canceling…" : (transfer.operation == .move ? "Moving…" : "Copying…")
        return HStack(spacing: 8) {
            Text(status)
                .accessibilityIdentifier("transfer-status")
            transferIndicator(transfer.progress)
                .frame(width: 130)
                .accessibilityLabel(status)
                .accessibilityIdentifier("transfer-progress")
            Button("Cancel") {
                session.cancelTransfer(transfer.jobID)
                if session === self.session, !isEditingText, session.renameDraft == nil { focusBrowser() }
            }
            .controlSize(.small)
            .disabled(transfer.isCanceling)
            .accessibilityIdentifier("cancel-transfer")
        }
        .modifier(OperationProgressCard(identifier: "transfer-progress-card"))
    }

    private var trashCard: some View {
        HStack(spacing: 8) {
            Text("Moving to Trash…")
                .accessibilityIdentifier("trash-status")
            ProgressView()
                .controlSize(.small)
                .progressViewStyle(.linear)
                .frame(width: 96)
                .accessibilityLabel("Moving to Trash")
        }
        .modifier(OperationProgressCard(identifier: "trash-progress-card"))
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

    private func prompt(for session: BrowserSession) -> BrowserSheetPrompt? {
        if let draft = session.renameDraft {
            if let failure = draft.failure {
                let id = draft.failureID
                return BrowserSheetPrompt(id: id, style: .warning,
                    title: "Couldn’t rename “\(draft.source.lastPathComponent)”.", messages: [failure.description],
                    buttons: [.dismiss]) { _ in
                    session.dismissRenameFailure(draft, id: id)
                }
            }
            if let change = draft.extensionChange {
                return BrowserSheetPrompt(id: change.id, style: .warning,
                    title: "Change file extension?",
                    messages: ["Renaming this file to “\(change.name)” may change which apps can open it."],
                    buttons: [.init(title: "OK"), .init(title: "Cancel", key: "\u{1b}")]) { accepted in
                    if accepted {
                        session.confirmExtensionChange(change)
                    } else {
                        session.cancelExtensionChange(change)
                    }
                }
            }
        }
        if let replacement = session.copyReplacement {
            return BrowserSheetPrompt(id: replacement.id, style: .warning,
                title: "Replace “\(replacement.source.lastPathComponent)”?",
                messages: ["“\(replacement.destination.path)” already contains a file with that name."],
                buttons: [.init(title: "Replace", key: "", destructive: true), .init(title: "Skip", key: "\u{1b}")]) { replace in
                session.resolveCopyReplacement(replacement, replace: replace)
                restoreFocus(afterPromptFor: session)
            }
        }
        let failures = session.operationFailures
        guard let first = failures.first else { return nil }
        let ids = Set(failures.map(\.id))
        let title = failures.count == 1 ? "File Operation Failed" : "File Operation Errors"
        return BrowserSheetPrompt(id: first.id, style: .warning, title: title,
            messages: failures.map(operationErrorMessage), buttons: [.dismiss]) { _ in
            session.dismissOperationFailures(ids)
            restoreFocus(afterPromptFor: session)
        }
    }

    private func restoreFocus(afterPromptFor session: BrowserSession) {
        if session === self.session, !isEditingText, session.renameDraft == nil { focusBrowser() }
    }

    private func operationErrorMessage(_ failure: BrowserSession.OperationFailure) -> String {
        let name = failure.source.lastPathComponent
        switch failure.kind {
        case let .application(.open, reason):
            return "Couldn’t open “\(name)”. \(reason)"
        case let .application(.openWith(application), reason):
            return "Couldn’t open “\(name)” with \(application.deletingPathExtension().lastPathComponent). \(reason)"
        case let .application(.setDefault(application), reason):
            return "Couldn’t set \(application.deletingPathExtension().lastPathComponent) as the default app for files of the same type as “\(name)”. \(reason)"
        case let .clipboard(operation):
            let verb = operation == .move ? "cut" : "copy"
            return "Couldn’t \(verb) \(name) to the clipboard. The clipboard rejected the file."
        case let .createFolder(folderName, reason):
            return "Couldn’t create folder “\(folderName)” in “\(name)”. \(reason.description)"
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
        case let .refresh(reason):
            return "Couldn’t refresh “\(name)”. \(reason)"
        case let .trash(reason):
            return "Couldn’t move “\(name)” to Trash. \(reason)"
        }
    }

    private func favoriteLocation(for folder: URL) -> Location {
        Location(name: folder.lastPathComponent, icon: FolderSymbols.icons[folder.path] ?? "folder", url: folder)
    }

    private func chromeButton(_ action: ExplorerAction) -> some View {
        Button { perform(action) } label: {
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
        .disabled(!available(action))
    }

    private var menuActions: Set<ExplorerAction> {
        if isEditingText || session.renameDraft != nil {
            let editingActions: Set<ExplorerAction> = available(.find) ? [.editPath, .find] : [.editPath]
            return ExplorerAction.tabActions.union(editingActions).union([.toggleSidebar])
        }
        return Set(ExplorerAction.allCases.filter { action in
            available(action) && (action != .open || browserIsFocused)
        })
    }

    private var isEditingText: Bool { pathDraft != nil || focus == searchFocus }

    private var commandWindow: NSWindow? {
        guard let window = windowReference.window, window.attachedSheet == nil, window.sheetParent == nil else { return nil }
        return window
    }

    private func contextActions(for urls: Set<URL>, clickedURL: URL?, in session: BrowserSession, layout: BrowseLayout) -> FileContextActions? {
        guard let window = commandWindow, window.isKeyWindow, !(window.firstResponder is NSTextView),
              !isEditingText, session === self.session, session.visibleLayout == layout, session.renameDraft == nil,
              let entries = urls.isEmpty ? [] : session.entries(matching: urls) else { return nil }
        let activation = tabActivation
        let scope = session.itemScope
        let candidates = urls.isEmpty ? ExplorerAction.folderContextGroups : ExplorerAction.fileContextGroups
        let groups = candidates.map { group in
            group.filter { available($0, targets: contextTargets(for: $0, entries: entries, clickedURL: clickedURL)) }
        }.filter { !$0.isEmpty }
        guard !groups.isEmpty else { return nil }
        let file = entries.count == 1 && entries.first?.isFolder == false ? entries.first?.url : nil
        let applications = file.map { NSWorkspace.shared.urlsForApplications(toOpen: $0) } ?? []
        let menuLocation = window.mouseLocationOutsideOfEventStream
        return FileContextActions(groups: groups, applications: applications, canShare: file != nil) { action in
            guard let window = commandWindow, window.isKeyWindow, !(window.firstResponder is NSTextView),
                  !isEditingText, session === self.session, session.visibleLayout == layout, session.renameDraft == nil,
                  tabActivation == activation, session.itemScope == scope,
                  let entries = urls.isEmpty ? [] : session.entries(matching: urls) else { return }
            switch action {
            case let .explorer(action):
                let targets = contextTargets(for: action, entries: entries, clickedURL: clickedURL)
                guard available(action, targets: targets) else { return }
                perform(action, targets: targets)
            case let .openWith(application):
                guard let file, entries.first?.isFolder == false else { return }
                performFileApplicationAction(.openWith(application), file: file, in: session, scope: scope)
            case .selectDefaultApplication:
                guard let file, entries.first?.isFolder == false, !applications.isEmpty else { return }
                Task { @MainActor in
                    guard let application = await FileContextActions.selectDefaultApplication(for: file, from: applications, in: window),
                          windowReference.window === window, session === self.session, tabActivation == activation,
                          session.visibleLayout == layout, session.itemScope == scope,
                          session.entries(matching: urls)?.first?.isFolder == false else { return }
                    performFileApplicationAction(.setDefault(application), file: file, in: session, scope: scope)
                }
            case .share:
                guard let file, entries.first?.isFolder == false, let view = window.contentView else { return }
                let point = view.convert(menuLocation, from: nil)
                let anchor = view.bounds.contains(point) ? NSRect(origin: point, size: .zero) : view.bounds
                NSSharingServicePicker(items: [file]).show(relativeTo: anchor, of: view, preferredEdge: .minY)
            }
        }
    }

    private func contextTargets(for action: ExplorerAction, entries: [FileEntry], clickedURL: URL?) -> [FileEntry] {
        if action == .copyPath || ExplorerAction.developmentActions.contains(action),
           let clickedURL, let entry = entries.first(where: { $0.url == clickedURL }) {
            return [entry]
        }
        return entries
    }

    private func performFileApplicationAction(_ action: FileApplicationAction, file: URL, in session: BrowserSession, scope: UUID) {
        Task { [weak session] in
            do {
                try await action.perform(on: file)
            } catch {
                session?.reportApplicationFailure(action, file: file, scope: scope, error: error)
            }
        }
    }

    private func available(_ action: ExplorerAction, targets: [FileEntry]? = nil) -> Bool {
        switch action {
        case .back: session.canGoBack
        case .forward: session.canGoForward
        case .parent: session.parent != nil
        case .editPath: true
        case .find: session.directory != nil
        case .clearSearch: session.search != nil
        case .open: targets.map { $0.count == 1 } ?? (session.selectedEntry != nil)
        case .quickLook:
            !isEditingText && session.renameDraft == nil && (targets.map { $0.count == 1 && $0.first?.isFolder == false }
                ?? (browserIsFocused && previewURL != nil))
        case .rename: session.renameDraft == nil && (targets.map { $0.count == 1 } ?? (session.selectedEntry != nil))
        case .trash: targets.map { !$0.isEmpty && session.canMoveToTrash } ?? session.canMoveSelectionToTrash
        case .copyFiles, .cutFiles: targets.map { !$0.isEmpty } ?? !session.selection.isEmpty
        case .copyPath: targets.map { !$0.isEmpty } ?? (session.directory != nil)
        case .pasteFiles, .copyCurrentFolderPath, .refresh: session.directory != nil
        case .newFolder: session.directory != nil && session.renameDraft == nil && !isEditingText
        case .openInTerminal, .openInCodeEditor: session.directory != nil && (targets?.count ?? 0) <= 1
        case .addToFavorites: folderToFavorite(from: targets) != nil
        case .newTab, .closeTab, .toggleSidebar: true
        case .increaseDetailsSize, .decreaseDetailsSize:
            session.visibleLayout == .details && session.renameDraft == nil && !isEditingText
                && detailsSize.adjusted(by: action == .increaseDetailsSize ? 1 : -1) != nil
        }
    }

    private func folderToFavorite(from targets: [FileEntry]?) -> URL? {
        if let targets, targets.count != 1 { return nil }
        guard let entry = targets?.first ?? session.selectedEntry, entry.isFolder,
              sidebarFavorites.canAdd(entry.url) else { return nil }
        return entry.url
    }

    private func performMenuAction(_ action: ExplorerAction) {
        guard let window = commandWindow, window.isKeyWindow else { return }
        if !ExplorerAction.tabActions.contains(action), action != .editPath, action != .find, action != .toggleSidebar {
            guard !(window.firstResponder is NSTextView) else { return }
        }
        perform(action)
    }

    private func perform(_ action: ExplorerAction, targets: [FileEntry]? = nil) {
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
            guard available(action) else { return }
            requestNewFolder(in: window)
        case .openInTerminal, .openInCodeEditor:
            openDevelopmentTool(action, entry: targets?.first, in: window)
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
            if let entry = targets?.first ?? session.selectedEntry { activate(entry) }
        case .quickLook:
            guard available(action, targets: targets), let url = targets?.first?.url ?? previewURL, window.isKeyWindow else { return }
            if targets != nil { focusBrowser() }
            showQuickLook(url, in: window)
        case .rename:
            if let entry = targets?.first { session.selection = [entry.url] }
            guard available(.rename) else { return }
            gridFocusRequest = nil
            pathDraft = nil
            focus = nil
            session.beginRename()
        case .trash:
            if let targets {
                session.moveToTrash(targets)
            } else {
                session.moveSelectionToTrash()
            }
        case .copyFiles, .cutFiles:
            let urls = targets?.map(\.url) ?? session.selectedURLs
            let operation: TransferOperation = action == .cutFiles ? .move : .copy
            if !urls.isEmpty, !clipboard.write(urls, for: operation) {
                session.reportClipboardFailure(for: urls, operation: operation)
            }
        case .copyPath, .copyCurrentFolderPath:
            let selection = action == .copyPath ? targets?.map(\.url) ?? session.selectedURLs : []
            let urls = selection.isEmpty ? [session.directory].compactMap { $0 } : selection
            if clipboard.writePaths(urls) {
                let confirmation = PathCopyConfirmation(count: urls.count)
                pathCopyConfirmation = confirmation
                AccessibilityNotification.Announcement(confirmation.message).post()
            }
        case .pasteFiles:
            session.paste(from: clipboard)
        case .addToFavorites:
            if let folder = folderToFavorite(from: targets) { sidebarFavorites.add(folder) }
        case .toggleSidebar:
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                sidebarIsVisible.toggle()
            }
        case .newTab:
            let previous = session
            let request = tabs.open(at: initialDirectory)
            didSwitchTab(from: previous)
            follow(request)
        case .closeTab:
            closeTab(session)
        case .increaseDetailsSize, .decreaseDetailsSize:
            guard available(action), let next = detailsSize.adjusted(by: action == .increaseDetailsSize ? 1 : -1) else { return }
            detailsSize = next
            preferences.set(next.rawValue, forKey: DefaultsKey.detailsSize)
        }
    }

    private func requestNewFolder(in window: NSWindow) {
        let session = self.session
        let scope = session.itemScope
        let activation = tabActivation
        Task { @MainActor in
            guard commandWindow === window, session === self.session, tabActivation == activation,
                  session.itemScope == scope, available(.newFolder) else { return }
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 250, height: 24))
            field.placeholderString = "Folder Name"
            field.setAccessibilityLabel("Folder Name")
            let alert = NSAlert()
            alert.messageText = "New Folder"
            alert.accessoryView = field
            alert.addButton(withTitle: "Create")
            alert.addButton(withTitle: "Cancel")
            alert.window.initialFirstResponder = field
            let response = await alert.beginSheetModal(for: window)
            guard windowReference.window === window, session === self.session, tabActivation == activation,
                  session.itemScope == scope else { return }
            if response == .alertFirstButtonReturn { session.createFolder(named: field.stringValue) }
            restoreFocus(afterPromptFor: session)
        }
    }

    private func openDevelopmentTool(_ action: ExplorerAction, entry: FileEntry?, in window: NSWindow) {
        let session = self.session
        guard let directory = session.directory else { return }
        let scope = session.itemScope
        let target = entry?.url ?? directory
        if action == .openInTerminal {
            let folder = entry?.isFolder == false ? target.deletingLastPathComponent() : target
            let terminal = configuredApplication(.terminal)
                ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
                ?? URL(filePath: "/System/Applications/Utilities/Terminal.app")
            performFileApplicationAction(.openWith(terminal), file: folder, in: session, scope: scope)
            return
        }
        if let editor = configuredApplication(.codeEditor) {
            performFileApplicationAction(.openWith(editor), file: target, in: session, scope: scope)
            return
        }
        let activation = tabActivation
        Task { @MainActor in
            guard commandWindow === window, session === self.session, tabActivation == activation, session.itemScope == scope,
                  let editor = await DevelopmentApplication.codeEditor.choose(in: window), windowReference.window === window,
                  session === self.session, tabActivation == activation, session.itemScope == scope else { return }
            if let entry, session.entries(matching: [entry.url]) == nil { return }
            preferences.set(editor.path, forKey: DevelopmentApplication.codeEditor.pathKey)
            performFileApplicationAction(.openWith(editor), file: target, in: session, scope: scope)
        }
    }

    private func configuredApplication(_ application: DevelopmentApplication) -> URL? {
        guard let path = preferences.string(forKey: application.pathKey), !path.isEmpty else { return nil }
        return URL(filePath: path)
    }

    private func closeTab(_ tab: BrowserSession) {
        guard commandWindow != nil else { return }
        if hoveredTab?.id == tab.id { hoveredTab = nil }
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
        tabActivation = UUID()
        pathDraft = nil
        focusBrowser()
    }

    private var previewURL: URL? {
        guard let entry = session.selectedEntry, !entry.isFolder else { return nil }
        return entry.url
    }

    private func showQuickLook(_ url: URL, in window: NSWindow) {
        let session = self.session
        let scope = session.itemScope
        let layout = session.visibleLayout
        previewedSelection = nil
        quickLook.show(url, in: window) { [weak session, tabs, columns = $gridColumnCount, revealed = $previewedSelection] current, arrow in
            guard let session, session === tabs.active, session.itemScope == scope, session.visibleLayout == layout,
                  let next = Self.previewNeighbor(of: current, in: session.rows, arrow: arrow,
                                                  columns: layout == .details ? nil : columns.wrappedValue) else { return nil }
            session.selection = [next]
            revealed.wrappedValue = next
            return next
        }
    }

    private static func previewNeighbor(of url: URL, in rows: [FileEntry], arrow: BrowserArrow, columns: Int?) -> URL? {
        guard let index = rows.firstIndex(where: { $0.url == url }) else { return nil }
        let bounds: Range<Int>
        switch arrow {
        case .left, .right:
            guard let columns else { return nil }
            let rowStart = index / columns * columns
            bounds = rowStart..<min(rowStart + columns, rows.count)
        case .up, .down:
            bounds = rows.indices
        }
        let offset = arrow.offset(columns: columns ?? 1)
        var next = index + offset
        while bounds.contains(next) {
            if !rows[next].isFolder { return rows[next].url }
            next += offset
        }
        return nil
    }

    private func activate(_ entry: FileEntry) {
        guard session.renameDraft == nil, commandWindow != nil else { return }
        if entry.isFolder {
            follow(session.visit(entry.url))
        } else {
            performFileApplicationAction(.open, file: entry.url, in: session, scope: session.itemScope)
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

private struct EmptyFolderView: View {
    let isSearch: Bool
    let newFolder: () -> Void

    init?(session: BrowserSession, newFolder: @escaping () -> Void) {
        guard session.directory != nil, session.error == nil, session.rows.isEmpty else { return nil }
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

private struct TabHover: Equatable {
    let id: BrowserSession.ID
    let overClose: Bool
}

private struct BrowserTabButton: View {
    let id: BrowserSession.ID
    let title: String
    let help: String
    let width: CGFloat
    let isSelected: Bool
    let hover: TabHover?
    let select: () -> Void
    let close: () -> Void

    var body: some View {
        let isHovered = hover?.id == id
        let closeHovered = isHovered && hover?.overClose == true
        let showsClose = isSelected || isHovered
        ZStack(alignment: .trailing) {
            Button(action: select) {
                HStack(spacing: 6) {
                    Image(systemName: "folder.fill")
                        .foregroundStyle(BrowserChrome.icon.opacity(isSelected ? 1 : 0.65))
                        .accessibilityHidden(true)
                    Text(title)
                        .fontWeight(isSelected ? .semibold : .regular)
                        .foregroundStyle(isSelected || isHovered ? .primary : .secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 12)
                .padding(.trailing, 34)
                .frame(width: width, height: BrowserChrome.tabHeight)
                .background {
                    if isSelected {
                        UnevenRoundedRectangle(topLeadingRadius: 9, topTrailingRadius: 9)
                            .fill(BrowserChrome.pane)
                    } else if isHovered {
                        RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.06))
                    }
                }
                .overlay(alignment: .trailing) {
                    if !isSelected && !isHovered {
                        Rectangle()
                            .fill(Color(nsColor: .separatorColor))
                            .frame(width: 1, height: 12)
                            .offset(x: 2)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(help)
            .accessibilityLabel(title)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityIdentifier("browser-tab")
            .accessibilityAction(named: Text("Close Tab"), close)

            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(closeHovered ? .primary : .secondary)
                    .frame(width: 20, height: 20)
                    .background(Color.primary.opacity(closeHovered ? 0.16 : 0), in: .rect(cornerRadius: 5))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .titleBarRegion(.close(id))
            .padding(.trailing, 7)
            .opacity(showsClose ? 1 : 0)
            .allowsHitTesting(showsClose)
            .accessibilityHidden(!showsClose)
            .accessibilityLabel("Close \(title) Tab")
            .accessibilityIdentifier("browser-tab-close")
            .help(isSelected ? ExplorerAction.closeTab.tooltip : "Close Tab")
        }
    }
}

private struct TitleBarRegions: PreferenceKey {
    enum Region: Hashable {
        case sidebar, viewport, overflow, newTab, tab(BrowserSession.ID), close(BrowserSession.ID)
    }

    static var defaultValue: [Region: Anchor<CGRect>] { [:] }

    static func reduce(value: inout [Region: Anchor<CGRect>], nextValue: () -> [Region: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, newest in newest })
    }
}

private extension View {
    func titleBarRegion(_ region: TitleBarRegions.Region) -> some View {
        transformAnchorPreference(key: TitleBarRegions.self, value: .bounds) { regions, bounds in
            regions[region] = bounds
        }
    }
}

private struct TitleBarMouseEvents: NSViewRepresentable {
    let regions: [TitleBarRegions.Region: CGRect]
    let close: (BrowserSession.ID) -> Void
    let hover: (TabHover?) -> Void

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.regions = regions
        view.close = close
        view.hover = hover
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
        view.stopMonitoring()
    }

    final class MonitorView: NSView {
        private struct MaximizedWindow {
            let frame: CGRect
            let previousFrame: CGRect
        }

        private struct RestoreDrag {
            let start: CGPoint
            let offset: CGPoint
            let size: CGSize
        }

        var regions: [TitleBarRegions.Region: CGRect] = [:]
        var close: ((BrowserSession.ID) -> Void)?
        var hover: ((TabHover?) -> Void)?
        private var monitor: Any?
        private var middleClickTab: BrowserSession.ID?
        private var trackingArea: NSTrackingArea?
        private var maximizedWindow: MaximizedWindow?
        private var restoreDrag: RestoreDrag?
        private var isAnimatingFrame = false

        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            maximizedWindow = nil
            if let window {
                window.acceptsMouseMovedEvents = true
                monitor = NSEvent.addLocalMonitorForEvents(matching: [
                    .leftMouseDown, .leftMouseDragged, .leftMouseUp, .otherMouseDown, .otherMouseUp, .mouseMoved
                ]) { [weak self] event in
                    self?.consume(event) == true ? nil : event
                }
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea { removeTrackingArea(trackingArea) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
            addTrackingArea(area)
            trackingArea = area
        }

        override func mouseEntered(with event: NSEvent) {
            hover?(tab(at: convert(event.locationInWindow, from: nil)))
        }

        override func mouseExited(with event: NSEvent) { hover?(nil) }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            middleClickTab = nil
            restoreDrag = nil
        }

        private func consume(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, window.attachedSheet == nil, window.sheetParent == nil else { return false }
            let point = convert(event.locationInWindow, from: nil)
            switch event.type {
            case .mouseMoved:
                hover?(tab(at: point))
                return false
            case .leftMouseDown:
                return titleBarMouseDown(event, at: point, in: window)
            case .leftMouseDragged:
                guard let drag = restoreDrag else { return false }
                let location = window.convertPoint(toScreen: event.locationInWindow)
                if maximizedWindow != nil, hypot(location.x - drag.start.x, location.y - drag.start.y) < 4 { return true }
                let frame = CGRect(origin: CGPoint(x: location.x - drag.offset.x, y: location.y - drag.offset.y), size: drag.size)
                if maximizedWindow != nil {
                    maximizedWindow = nil
                    window.setFrame(frame, display: true)
                } else {
                    window.setFrameOrigin(frame.origin)
                }
                return true
            case .leftMouseUp:
                guard restoreDrag != nil else { return false }
                restoreDrag = nil
                return true
            case .otherMouseDown where event.buttonNumber == 2:
                middleClickTab = tab(at: point)?.id
                return middleClickTab != nil
            case .otherMouseUp where event.buttonNumber == 2:
                guard let target = middleClickTab else { return false }
                middleClickTab = nil
                if target == tab(at: point)?.id { close?(target) }
                return true
            default:
                return false
            }
        }

        private func titleBarMouseDown(_ event: NSEvent, at point: CGPoint, in window: NSWindow) -> Bool {
            if isAnimatingFrame { return true }
            restoreDrag = nil
            if maximizedWindow?.frame != window.frame { maximizedWindow = nil }
            guard window.isZoomable, !window.styleMask.contains(.fullScreen), bounds.contains(point),
                  !regions.contains(where: { region, frame in
                      if region == .viewport { return false }
                      if case .close = region { return false }
                      if case .tab = region { return frame.intersection(regions[.viewport] ?? .null).contains(point) }
                      return frame.contains(point)
                  }),
                  ![NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].contains(where: { type in
                      guard let button = window.standardWindowButton(type), !button.isHidden else { return false }
                      return button.bounds.contains(button.convert(event.locationInWindow, from: nil))
                  }) else { return false }

            if event.clickCount == 2, let visibleFrame = window.screen?.visibleFrame {
                if maximizedWindow == nil, window.frame == visibleFrame {
                    window.zoom(nil)
                } else {
                    changeMaximizedFrame(in: window, visibleFrame: visibleFrame)
                }
                return true
            }

            guard event.clickCount == 1, window.isKeyWindow, let maximized = maximizedWindow else { return false }
            let location = window.convertPoint(toScreen: event.locationInWindow)
            let horizontalFraction = (location.x - maximized.frame.minX) / maximized.frame.width
            let size = maximized.previousFrame.size
            let offset = CGPoint(x: size.width * horizontalFraction, y: size.height - (maximized.frame.maxY - location.y))
            restoreDrag = RestoreDrag(start: location, offset: offset, size: size)
            return true
        }

        private func changeMaximizedFrame(in window: NSWindow, visibleFrame: CGRect) {
            let previousFrame = window.frame
            let restoring = maximizedWindow != nil
            let destination = maximizedWindow?.previousFrame ?? visibleFrame
            let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if !animate {
                window.setFrame(destination, display: true)
                maximizedWindow = restoring ? nil : MaximizedWindow(frame: window.frame, previousFrame: previousFrame)
                return
            }

            isAnimatingFrame = true
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                window.animator().setFrame(destination, display: true)
            } completionHandler: { [weak self, weak window] in
                Task { @MainActor in
                    guard let self else { return }
                    self.isAnimatingFrame = false
                    guard let window, self.window === window else { return }
                    self.maximizedWindow = restoring ? nil : MaximizedWindow(frame: window.frame, previousFrame: previousFrame)
                }
            }
        }

        private func tab(at point: CGPoint) -> TabHover? {
            guard bounds.contains(point), regions[.viewport]?.contains(point) == true else { return nil }
            for (region, frame) in regions where frame.contains(point) {
                if case let .tab(id) = region {
                    return TabHover(id: id, overClose: regions[.close(id)]?.contains(point) == true)
                }
            }
            return nil
        }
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

private struct HoverHighlight: ViewModifier {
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

private struct OperationProgressCard: ViewModifier {
    let identifier: String

    func body(content: Content) -> some View {
        content
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.regularMaterial, in: .rect(cornerRadius: BrowserChrome.cornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: BrowserChrome.cornerRadius)
                    .strokeBorder(Color(nsColor: .separatorColor))
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(identifier)
    }
}

private struct BrowserFieldFrame: ViewModifier {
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

private struct BrowserSheetPrompt {
    struct Button {
        static let dismiss = Button(title: "OK")

        let title: String
        var key: String?
        var destructive = false
    }

    let id: UUID
    let style: NSAlert.Style
    let title: String
    let messages: [String]
    let buttons: [Button]
    let respond: (Bool) -> Void
}

private struct BrowserSheetPresenter: NSViewRepresentable {
    let prompt: BrowserSheetPrompt?

    func makeNSView(context: Context) -> Presenter { Presenter() }

    func updateNSView(_ view: Presenter, context: Context) {
        view.prompt = prompt
        view.presentIfNeeded()
    }

    final class Presenter: NSView {
        var prompt: BrowserSheetPrompt?
        private var presentedID: UUID?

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
            guard presentedID == nil, let prompt, let window, window.attachedSheet == nil else { return }
            presentedID = prompt.id
            let alert = NSAlert()
            alert.alertStyle = prompt.style
            alert.messageText = prompt.title
            if prompt.messages.count > 4 {
                alert.informativeText = "\(prompt.messages.count) items need attention."
                alert.accessoryView = messageList(prompt.messages)
            } else {
                alert.informativeText = prompt.messages.joined(separator: "\n\n")
            }
            for button in prompt.buttons {
                let control = alert.addButton(withTitle: button.title)
                control.hasDestructiveAction = button.destructive
                if let key = button.key { control.keyEquivalent = key }
            }
            alert.beginSheetModal(for: window) { [weak self] response in
                guard let self else { return }
                if self.prompt?.id == prompt.id { self.prompt = nil }
                presentedID = nil
                prompt.respond(response == .alertFirstButtonReturn)
            }
        }

        private func messageList(_ messages: [String]) -> NSScrollView {
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 330, height: 128))
            let text = NSTextView(frame: scroll.bounds)
            text.string = messages.joined(separator: "\n\n")
            text.isEditable = false
            text.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            text.textContainerInset = NSSize(width: 4, height: 4)
            text.autoresizingMask = [.width]
            text.isVerticallyResizable = true
            scroll.documentView = text
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            scroll.setAccessibilityLabel("File operation errors")
            return scroll
        }
    }
}
