import AppKit
import SwiftUI

struct BrowserTitleBar<NewTab: View>: View {
    let tabs: BrowserTabs
    let sidebarIsVisible: Bool
    let visibleSidebarWidth: CGFloat
    let chromeAnimation: Animation?
    let toggleSidebar: () -> Void
    let selectTab: (BrowserSession) -> Void
    let closeTab: (BrowserSession) -> Void
    let newTab: NewTab

    @State private var hoveredTab: TabHover?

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
                    .onChange(of: tabs.sessions.count) {
                        if let hoveredTab, !tabs.sessions.contains(where: { $0.id == hoveredTab.id }) {
                            self.hoveredTab = nil
                        }
                        scroll.scrollTo(session.id, anchor: .trailing)
                    }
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

    private func tabButton(_ tab: BrowserSession, title: String, width: CGFloat) -> some View {
        BrowserTabButton(id: tab.id, title: title, help: tab.directory?.path ?? title, width: width, isSelected: tab === session,
            hover: hoveredTab, select: { selectTab(tab) }, close: { closeTab(tab) })
            .titleBarRegion(.tab(tab.id))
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
