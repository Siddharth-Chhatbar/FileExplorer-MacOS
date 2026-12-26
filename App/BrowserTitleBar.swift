import AppKit
import SwiftUI

struct TabDrag: Equatable {
    enum ScrollDirection: Equatable {
        case leading, trailing
    }

    let id: BrowserSession.ID
    let sourceIndex: Int
    let grabOffset: CGFloat
    var localPointerX: CGFloat
    var targetIndex: Int

    func leadingX(viewportWidth: CGFloat, tabWidth: CGFloat) -> CGFloat {
        min(max(localPointerX - grabOffset, 0), max(0, viewportWidth - tabWidth))
    }

    func resolvedTargetIndex(
        viewportWidth: CGFloat,
        tabWidth: CGFloat,
        stride: CGFloat,
        scrollOffset: CGFloat,
        count: Int
    ) -> Int {
        guard count > 1, stride > 0 else { return 0 }
        let centerContentX = leadingX(viewportWidth: viewportWidth, tabWidth: tabWidth) + tabWidth / 2 + scrollOffset
        return min(max(Int(floor(centerContentX / stride)), 0), count - 1)
    }

    func scrollDirection(
        viewportWidth: CGFloat,
        scrollOffset: CGFloat,
        maxScrollOffset: CGFloat
    ) -> ScrollDirection? {
        guard maxScrollOffset > 0.5 else { return nil }
        let edgeZone = min(36, viewportWidth * 0.25)
        if localPointerX <= edgeZone, scrollOffset > 0.5 { return .leading }
        if localPointerX >= viewportWidth - edgeZone, scrollOffset < maxScrollOffset - 0.5 { return .trailing }
        return nil
    }

    func siblingOffset(for index: Int, stride: CGFloat) -> CGFloat {
        guard index != sourceIndex else { return 0 }
        if sourceIndex < targetIndex, index > sourceIndex, index <= targetIndex { return -stride }
        if sourceIndex > targetIndex, index >= targetIndex, index < sourceIndex { return stride }
        return 0
    }
}

struct BrowserTitleBar<NewTab: View>: View {
    private let tabSpacing: CGFloat = 4

    let tabs: BrowserTabs
    let sidebarIsVisible: Bool
    let visibleSidebarWidth: CGFloat
    let chromeAnimation: Animation?
    let toggleSidebar: () -> Void
    let selectTab: (BrowserSession) -> Void
    let closeTab: (BrowserSession) -> Void
    let newTab: NewTab

    @State private var hoveredTab: TabHover?
    @State private var drag: TabDrag?
    @State private var settling: TabDrag?
    @State private var scrollOffset: CGFloat = 0
    @State private var pendingReveal: BrowserSession.ID?

    private var session: BrowserSession { tabs.active }

    var body: some View {
        let toggleLabel = sidebarIsVisible ? "Hide Sidebar" : "Show Sidebar"
        let windowControlsWidth: CGFloat = 84
        let windowControlsCenterY: CGFloat = 16
        let sidebarButtonWidth: CGFloat = 32
        return GeometryReader { geometry in
            HStack(spacing: 0) {
                Button {
                    toggleSidebar()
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
                TitleBarMouseEvents(
                    regions: anchors.mapValues { geometry[$0] },
                    activeTabID: session.id,
                    hoveredTabID: hoveredTab?.id,
                    canReorderTabs: tabs.sessions.count > 1,
                    tabIDs: Set(tabs.sessions.map(\.id)),
                    select: { id in
                        if let tab = tabs.sessions.first(where: { $0.id == id }) { selectTab(tab) }
                    },
                    close: { id in
                        if let tab = tabs.sessions.first(where: { $0.id == id }) { closeTab(tab) }
                    },
                    hover: { target in
                        if hoveredTab != target { hoveredTab = target }
                    },
                    drag: handleDrag
                )
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func tabBar(windowWidth: CGFloat) -> some View {
        let items = tabItems
        return GeometryReader { geometry in
            let width = min(236, max(156, (156 + (windowWidth - 720) / 6).rounded()))
            let spacing = tabSpacing
            let stride = width + spacing
            let contentWidth = CGFloat(items.count) * stride - spacing
            let tabSpace = geometry.size.width - 30
            let overflowing = contentWidth > tabSpace
            let available = max(0, tabSpace - (overflowing ? 44 : 0))
            let visibleCount = max(1, Int((available + spacing) / stride))
            let viewport = min(contentWidth, available, CGFloat(visibleCount) * stride - spacing)
            let maxScrollOffset = max(0, contentWidth - viewport)
            let autoScrollDirection = drag?.scrollDirection(
                viewportWidth: viewport, scrollOffset: scrollOffset, maxScrollOffset: maxScrollOffset
            )
            HStack(spacing: 4) {
                ScrollViewReader { scroll in
                    ScrollView(.horizontal) {
                        HStack(spacing: spacing) {
                            ForEach(Array(items.enumerated()), id: \.element.tab.id) { index, item in
                                let isDragged = (drag ?? settling)?.id == item.tab.id
                                let siblingOffset = drag?.siblingOffset(for: index, stride: stride) ?? 0
                                tabButton(item.tab, title: item.label, width: width)
                                    .mask { (isDragged ? Color.clear : Color.white).padding(.horizontal, -spacing) }
                                    .offset(x: siblingOffset)
                                    .titleBarRegion(.tab(item.tab.id))
                                    .id(item.tab.id)
                                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .leading)))
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollIndicators(.never)
                    .scrollTargetBehavior(.viewAligned)
                    .defaultScrollAnchor(.trailing, for: .sizeChanges)
                    .onScrollGeometryChange(for: CGFloat.self) { geometry in
                        let limit = max(0, geometry.contentSize.width - geometry.containerSize.width)
                        return min(max(geometry.visibleRect.minX, 0), limit)
                    } action: { _, offset in
                        scrollOffset = offset
                    }
                    .task(id: viewport) {
                        guard overflowing, drag == nil else { return }
                        do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
                        guard drag == nil else { return }
                        scroll.scrollTo(session.id, anchor: .trailing)
                    }
                    .task(id: autoScrollDirection) {
                        guard let direction = autoScrollDirection else { return }
                        await autoScroll(
                            direction: direction, using: scroll, stride: stride,
                            spacing: spacing, viewport: viewport
                        )
                    }
                    .onChange(of: scrollOffset) {
                        updateTarget(viewport: viewport, width: width)
                    }
                    .onChange(of: pendingReveal) { _, id in
                        guard let id else { return }
                        pendingReveal = nil
                        if overflowing { scroll.scrollTo(id) }
                    }
                    .onChange(of: tabs.sessions.count) {
                        if let hoveredTab, !tabs.sessions.contains(where: { $0.id == hoveredTab.id }) {
                            self.hoveredTab = nil
                        }
                        if drag != nil { drag = nil }
                        scroll.scrollTo(session.id, anchor: .trailing)
                    }
                    .onChange(of: session.id) { _, id in scroll.scrollTo(id, anchor: .trailing) }
                }
                .transaction { if settling != nil { $0.animation = nil } }
                .frame(width: viewport)
                .overlay(alignment: .leading) {
                    if let preview = drag ?? settling, let item = items.first(where: { $0.tab.id == preview.id }) {
                        draggedTabPreview(item.tab, title: item.label, width: width)
                            .offset(x: drag?.leadingX(viewportWidth: viewport, tabWidth: width)
                                ?? (CGFloat(preview.targetIndex) * stride - scrollOffset))
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .clipped()
                .titleBarRegion(.viewport)
                if overflowing {
                    Spacer(minLength: 0)
                    tabOverflowMenu(items)
                        .frame(width: 36)
                        .titleBarRegion(.overflow)
                }
                newTab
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

    private func updateTarget(viewport: CGFloat, width: CGFloat) {
        guard let drag else { return }
        let target = drag.resolvedTargetIndex(
            viewportWidth: viewport, tabWidth: width, stride: width + tabSpacing,
            scrollOffset: scrollOffset, count: tabs.sessions.count
        )
        if target != drag.targetIndex {
            withAnimation(chromeAnimation) { self.drag?.targetIndex = target }
        }
    }

    private func handleDrag(_ event: TitleBarMouseEvents.DragEvent) {
        switch event {
        case let .began(id, grabOffset, x, viewport, width):
            guard let index = tabs.sessions.firstIndex(where: { $0.id == id }) else { return }
            settling = nil
            drag = TabDrag(id: id, sourceIndex: index, grabOffset: grabOffset, localPointerX: x, targetIndex: index)
            updateTarget(viewport: viewport, width: width)
        case let .moved(x, viewport, width):
            drag?.localPointerX = x
            updateTarget(viewport: viewport, width: width)
        case let .ended(x, viewport, width):
            drag?.localPointerX = x
            updateTarget(viewport: viewport, width: width)
            guard let current = drag else { return }
            if let tab = tabs.sessions.first(where: { $0.id == current.id }),
               tabs.move(tab, to: current.targetIndex) {
                pendingReveal = tab.id
            }
            if let chromeAnimation {
                settling = current
                withAnimation(chromeAnimation) {
                    drag = nil
                } completion: {
                    if settling == current { settling = nil }
                }
            } else {
                drag = nil
            }
        case .cancelled:
            withAnimation(chromeAnimation) { drag = nil }
        }
    }

    private func autoScroll(
        direction: TabDrag.ScrollDirection,
        using scroll: ScrollViewProxy,
        stride: CGFloat,
        spacing: CGFloat,
        viewport: CGFloat
    ) async {
        var index: Int = switch direction {
        case .leading:
            max(0, Int(floor((scrollOffset - 1) / stride)))
        case .trailing:
            min(tabs.sessions.count - 1, Int(floor((scrollOffset + viewport + spacing + 1) / stride)))
        }

        while !Task.isCancelled, drag != nil {
            guard tabs.sessions.indices.contains(index) else { return }
            let id = tabs.sessions[index].id
            withAnimation(chromeAnimation) {
                scroll.scrollTo(id, anchor: direction == .leading ? .leading : .trailing)
            }
            let reachedEnd = switch direction {
            case .leading: index == 0
            case .trailing: index == tabs.sessions.count - 1
            }
            if reachedEnd { return }
            index += direction == .leading ? -1 : 1
            do { try await Task.sleep(for: .milliseconds(190)) } catch { return }
        }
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
                if url.path == FolderSymbols.home { return "Home" }
                return url.path == "/" ? "/" : url.lastPathComponent
            } ?? tab.unavailableVolume?.volumeName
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

    private func tabButton(_ tab: BrowserSession, title: String, width: CGFloat) -> some View {
        BrowserTabButton(id: tab.id, title: title, help: tab.directory?.path ?? title, width: width, isSelected: tab === session,
            isUnavailable: tab.isUnavailable, hover: hoveredTab, select: { selectTab(tab) }, close: { closeTab(tab) })
    }

    private func draggedTabPreview(_ tab: BrowserSession, title: String, width: CGFloat) -> some View {
        let isSelected = tab === session
        return ZStack(alignment: .trailing) {
            BrowserTabLabel(title: title, width: width, isSelected: isSelected, isUnavailable: tab.isUnavailable, isHovered: false, isDragged: true)
            if isSelected {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .padding(.trailing, 7)
            }
        }
    }
}

private struct TabHover: Equatable {
    let id: BrowserSession.ID
    let overClose: Bool
}

private struct BrowserTabLabel: View {
    let title: String
    let width: CGFloat
    let isSelected: Bool
    let isUnavailable: Bool
    let isHovered: Bool
    let isDragged: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: isUnavailable ? "exclamationmark.triangle.fill" : "folder.fill")
                .foregroundStyle(isUnavailable ? Color.secondary : BrowserChrome.icon.opacity(isSelected || isDragged ? 1 : 0.65))
                .accessibilityHidden(true)
            Text(title)
                .fontWeight(isSelected ? .semibold : .regular)
                .foregroundStyle(isSelected || isHovered || isDragged ? .primary : .secondary)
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
            } else if isDragged {
                RoundedRectangle(cornerRadius: 8)
                    .fill(BrowserChrome.pane)
            } else if isHovered {
                RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.06))
            }
        }
        .overlay(alignment: .trailing) {
            if !isSelected && !isHovered && !isDragged {
                Rectangle()
                    .fill(Color(nsColor: .separatorColor))
                    .frame(width: 1, height: 12)
                    .offset(x: 2)
                    .allowsHitTesting(false)
            }
        }
        .shadow(color: isDragged ? .black.opacity(0.18) : .clear, radius: isDragged ? 4 : 0, y: isDragged ? 1 : 0)
        .contentShape(.rect)
    }
}

private struct BrowserTabButton: View {
    let id: BrowserSession.ID
    let title: String
    let help: String
    let width: CGFloat
    let isSelected: Bool
    let isUnavailable: Bool
    let hover: TabHover?
    let select: () -> Void
    let close: () -> Void

    var body: some View {
        let isHovered = hover?.id == id
        let closeHovered = isHovered && hover?.overClose == true
        let showsClose = isSelected || isHovered
        ZStack(alignment: .trailing) {
            Button(action: select) {
                BrowserTabLabel(title: title, width: width, isSelected: isSelected, isUnavailable: isUnavailable, isHovered: isHovered, isDragged: false)
            }
            .buttonStyle(.plain)
            .help(help)
            .accessibilityLabel(title)
            .accessibilityValue(isUnavailable ? "Unavailable" : "")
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
    enum DragEvent {
        case began(id: BrowserSession.ID, grabOffset: CGFloat, localPointerX: CGFloat, viewportWidth: CGFloat, tabWidth: CGFloat)
        case moved(localPointerX: CGFloat, viewportWidth: CGFloat, tabWidth: CGFloat)
        case ended(localPointerX: CGFloat, viewportWidth: CGFloat, tabWidth: CGFloat)
        case cancelled
    }

    let regions: [TitleBarRegions.Region: CGRect]
    let activeTabID: BrowserSession.ID
    let hoveredTabID: BrowserSession.ID?
    let canReorderTabs: Bool
    let tabIDs: Set<BrowserSession.ID>
    let select: (BrowserSession.ID) -> Void
    let close: (BrowserSession.ID) -> Void
    let hover: (TabHover?) -> Void
    let drag: (DragEvent) -> Void

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.regions = regions
        view.activeTabID = activeTabID
        view.hoveredTabID = hoveredTabID
        view.canReorderTabs = canReorderTabs
        view.select = select
        view.close = close
        view.hover = hover
        view.drag = drag
        view.invalidateTabPress(validTabIDs: tabIDs)
        view.refreshHoverAfterDrop()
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

        private struct TabPress {
            let id: BrowserSession.ID
            let start: CGPoint
            let grabOffset: CGFloat
            let tabWidth: CGFloat
            var isDragging = false
        }

        var regions: [TitleBarRegions.Region: CGRect] = [:]
        var activeTabID: BrowserSession.ID?
        var hoveredTabID: BrowserSession.ID?
        var canReorderTabs = false
        var select: ((BrowserSession.ID) -> Void)?
        var close: ((BrowserSession.ID) -> Void)?
        var hover: ((TabHover?) -> Void)?
        var drag: ((DragEvent) -> Void)?
        private var monitor: Any?
        private var resignKeyObserver: Any?
        private var middleClickTab: BrowserSession.ID?
        private var trackingArea: NSTrackingArea?
        private var maximizedWindow: MaximizedWindow?
        private var restoreDrag: RestoreDrag?
        private var tabPress: TabPress?
        private var needsDropHover = false
        private var isAnimatingFrame = false

        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            maximizedWindow = nil
            if let window {
                window.acceptsMouseMovedEvents = true
                monitor = NSEvent.addLocalMonitorForEvents(matching: [
                    .leftMouseDown, .leftMouseDragged, .leftMouseUp, .otherMouseDown, .otherMouseUp, .mouseMoved, .keyDown
                ]) { [weak self] event in
                    self?.consume(event) == true ? nil : event
                }
                resignKeyObserver = NotificationCenter.default.addObserver(
                    forName: NSWindow.didResignKeyNotification, object: window, queue: .main
                ) { [weak self] _ in
                    Task { @MainActor in
                        self?.cancelTabDrag()
                    }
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
            guard tabPress?.isDragging != true else { return }
            hover?(tab(at: convert(event.locationInWindow, from: nil)))
        }

        override func mouseExited(with event: NSEvent) { hover?(nil) }

        func invalidateTabPress(validTabIDs: Set<BrowserSession.ID>) {
            if let press = tabPress, (!canReorderTabs || !validTabIDs.contains(press.id)) {
                tabPress = nil
            }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            if let resignKeyObserver { NotificationCenter.default.removeObserver(resignKeyObserver) }
            resignKeyObserver = nil
            middleClickTab = nil
            restoreDrag = nil
            tabPress = nil
        }

        private func consume(_ event: NSEvent) -> Bool {
            guard let window, event.window === window else { return false }
            guard window.attachedSheet == nil, window.sheetParent == nil else {
                if tabPress != nil { cancelTabDrag() }
                return false
            }
            let point = convert(event.locationInWindow, from: nil)
            switch event.type {
            case .mouseMoved:
                if tabPress?.isDragging == true { return false }
                hover?(tab(at: point))
                return false
            case .keyDown:
                guard tabPress?.isDragging == true, event.keyCode == 53 else { return false }
                cancelTabDrag()
                return true
            case .leftMouseDown:
                if startTabPress(event, at: point, in: window) { return true }
                return titleBarMouseDown(event, at: point, in: window)
            case .leftMouseDragged:
                if updateTabPress(at: point) { return true }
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
                if finishTabPress(at: point) { return true }
                guard restoreDrag != nil else { return false }
                restoreDrag = nil
                return true
            case .otherMouseDown where event.buttonNumber == 2:
                guard tabPress == nil else { return false }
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

        private func startTabPress(_ event: NSEvent, at point: CGPoint, in window: NSWindow) -> Bool {
            guard !isAnimatingFrame, canReorderTabs, window.isKeyWindow,
                  event.clickCount == 1, !event.modifierFlags.contains(.control),
                  let hit = tab(at: point),
                  !(hit.overClose && showsClose(hit.id)),
                  let tabFrame = regions[.tab(hit.id)],
                  regions[.viewport] != nil else { return false }
            let grabOffset = min(max(point.x - tabFrame.minX, 0), tabFrame.width)
            tabPress = TabPress(id: hit.id, start: point, grabOffset: grabOffset, tabWidth: tabFrame.width)
            return true
        }

        private func updateTabPress(at point: CGPoint) -> Bool {
            guard var press = tabPress, let viewport = regions[.viewport] else { return false }
            let localPointerX = point.x - viewport.minX
            let tabWidth = regions[.tab(press.id)]?.width ?? press.tabWidth
            if !press.isDragging {
                guard abs(point.x - press.start.x) >= 4 else { return true }
                press.isDragging = true
                tabPress = press
                hover?(nil)
                drag?(.began(id: press.id, grabOffset: press.grabOffset, localPointerX: localPointerX, viewportWidth: viewport.width, tabWidth: tabWidth))
            } else {
                drag?(.moved(localPointerX: localPointerX, viewportWidth: viewport.width, tabWidth: tabWidth))
            }
            return true
        }

        func refreshHoverAfterDrop() {
            guard needsDropHover else { return }
            needsDropHover = false
            Task { @MainActor [weak self] in
                guard let self, let window, tabPress == nil else { return }
                hover?(tab(at: convert(window.mouseLocationOutsideOfEventStream, from: nil)))
            }
        }

        private func finishTabPress(at point: CGPoint) -> Bool {
            guard let press = tabPress else { return false }
            tabPress = nil
            if press.isDragging {
                needsDropHover = true
                let viewport = regions[.viewport] ?? .zero
                let localPointerX = point.x - viewport.minX
                let tabWidth = regions[.tab(press.id)]?.width ?? press.tabWidth
                drag?(.ended(localPointerX: localPointerX, viewportWidth: viewport.width, tabWidth: tabWidth))
            } else {
                if tab(at: point)?.id == press.id { select?(press.id) }
                hover?(tab(at: point))
            }
            return true
        }

        private func cancelTabDrag() {
            guard let press = tabPress else { return }
            tabPress = nil
            if press.isDragging {
                drag?(.cancelled)
            }
        }

        private func showsClose(_ id: BrowserSession.ID) -> Bool {
            id == activeTabID || id == hoveredTabID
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
