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

    private let home = FileManager.default.homeDirectoryForCurrentUser
    private let environment = ProcessInfo.processInfo.environment

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            VStack(spacing: 0) {
                pathBar
                Divider()
                DetailsTable(session: session, activate: activate)
                    .focused($focus, equals: .details)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                navigationButton(.back)
                navigationButton(.forward)
                navigationButton(.parent)
            }
        }
        .focusedSceneValue(\.explorerActions, ExplorerWindowActions(perform: performMenuAction, enabled: menuActions))
        .background(BrowserInputAliases { action, eventType in
            if eventType == .keyDown {
                guard focus != .path, action != .back || focus == .details else { return false }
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
        .onDisappear { session.cancelNavigation() }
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
                Label(error, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
                    .font(.callout)
                    .accessibilityIdentifier("path-error")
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
        .navigationSplitViewColumnWidth(min: 150, ideal: 185, max: 280)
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

    private func navigationButton(_ action: ExplorerAction) -> some View {
        Button { perform(action) } label: {
            Label(action.title, systemImage: action.icon)
        }
        .help(action.title)
        .accessibilityIdentifier(action.title)
        .disabled(!available(action))
    }

    private var menuActions: Set<ExplorerAction> {
        if focus == .path { return [.editPath] }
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
            focus = .path
            Task { @MainActor in
                if focus == .path, window?.isKeyWindow == true,
                   let editor = window?.firstResponder as? NSTextView {
                    editor.selectAll(nil)
                }
            }
        case .open:
            if let entry = session.selectedEntry { activate(entry) }
        }
    }

    private func activate(_ entry: FileEntry) {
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
