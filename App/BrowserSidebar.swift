import AppKit
import SwiftUI

struct BrowserSidebar: View {
    private struct Location {
        let name: String
        let icon: String
        let url: URL
    }

    private enum GroupEditor: Identifiable {
        case create
        case rename(id: UUID, currentName: String)

        var id: String {
            switch self {
            case .create: "create"
            case let .rename(id, _): id.uuidString
            }
        }
    }

    private struct FavoriteDropAnchors: PreferenceKey {
        static let defaultValue: [FavoriteDropAnchor: Anchor<CGRect>] = [:]

        static func reduce(value: inout [FavoriteDropAnchor: Anchor<CGRect>], nextValue: () -> [FavoriteDropAnchor: Anchor<CGRect>]) {
            value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
        }
    }

    let sidebarFavorites: SidebarFavorites
    let mountedVolumes: MountedVolumes
    let directory: URL?
    let canonicalDirectoryPath: String?
    let isUnavailable: Bool
    let visit: (URL) -> Void
    let eject: (MountedVolume) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var favoritesExpanded = true
    @State private var locationsExpanded = true
    @State private var draggedFavorite: URL?
    @State private var targetedGroup: UUID?
    @State private var movingFavorites: Set<URL> = []
    @State private var groupEditor: GroupEditor?

    private let home = FileManager.default.homeDirectoryForCurrentUser

    private var disclosureAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.15)
    }

    private let moveDuration = 0.18

    private func animateMove(_ folders: Set<URL>, _ change: () -> Void) {
        guard !reduceMotion else { return change() }
        movingFavorites = folders
        withAnimation(.easeOut(duration: moveDuration), change)
    }

    var body: some View {
        List {
            favoritesHeader
            if favoritesExpanded {
                ForEach(sidebarFavorites.folders, id: \.self) { folder in
                    favoriteRow(folder, placement: .ungrouped)
                }
                if let path = ProcessInfo.processInfo.environment["FILE_EXPLORER_SIDEBAR_DIRECTORY"] {
                    let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
                    if sidebarFavorites.canAdd(url) {
                        sidebarButton(favoriteLocation(for: url))
                    }
                }
                ForEach(sidebarFavorites.groups) { group in
                    groupRow(group)
                    if group.isExpanded {
                        if group.folders.isEmpty {
                            emptyGroupRow(group)
                        } else {
                            ForEach(group.folders, id: \.self) { folder in
                                favoriteRow(folder, placement: .group(group.id))
                            }
                        }
                    }
                }
            }
            sectionHeader("Locations", expanded: $locationsExpanded)
            if locationsExpanded {
                sidebarButton(Location(name: "Home", icon: FolderSymbols.icons[home.path] ?? "house", url: home))
                ForEach(mountedVolumes.volumes) { volume in
                    volumeRow(volume)
                }
            }
        }
        .listStyle(.sidebar)
        .task(id: movingFavorites) {
            guard !movingFavorites.isEmpty else { return }
            do { try await Task.sleep(for: .milliseconds(130)) } catch { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.09)) { movingFavorites = [] }
        }
        .environment(\.defaultMinListRowHeight, 29)
        .scrollContentBackground(.hidden)
        .padding(.top, 4)
        .overlayPreferenceValue(FavoriteDropAnchors.self) { anchors in
            GeometryReader { geometry in
                SidebarFavoriteDrag(
                    anchors: anchors.mapValues { geometry[$0] },
                    placements: sidebarFavorites.placements,
                    draggedFavorite: $draggedFavorite,
                    targetedGroup: $targetedGroup,
                    drop: { folder, target in
                        animateMove([folder]) { sidebarFavorites.move(folder, toDropTarget: target) }
                    }
                )
            }
        }
        .sheet(item: $groupEditor) { editor in
            switch editor {
            case .create:
                FavoriteGroupEditorSheet(
                    title: "New Group",
                    confirmTitle: "Create",
                    initialName: "",
                    commit: { name in
                        switch sidebarFavorites.createGroup(named: name) {
                        case .success:
                            favoritesExpanded = true
                            return nil
                        case let .failure(error): return error
                        }
                    },
                    cancel: { groupEditor = nil }
                )
            case let .rename(id, currentName):
                FavoriteGroupEditorSheet(
                    title: "Rename Group",
                    confirmTitle: "Rename",
                    initialName: currentName,
                    commit: { name in
                        switch sidebarFavorites.renameGroup(id, to: name) {
                        case .success: nil
                        case let .failure(error): error
                        }
                    },
                    cancel: { groupEditor = nil }
                )
            }
        }
        .accessibilityLabel("Locations")
        .accessibilityIdentifier("explorer-sidebar")
    }

    private func sectionHeader(_ title: String, expanded: Binding<Bool>) -> some View {
        Button {
            expanded.wrappedValue.toggle()
        } label: {
            HStack(spacing: 5) {
                disclosureChevron(expanded.wrappedValue)
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(expanded.wrappedValue ? "Expanded" : "Collapsed")
        .listRowInsets(EdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 8))
    }

    private func disclosureChevron(_ expanded: Bool) -> some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .rotationEffect(.degrees(expanded ? 90 : 0))
            .animation(disclosureAnimation, value: expanded)
            .frame(width: 12)
    }

    private var favoritesHeader: some View {
        HStack(spacing: 10) {
            sectionHeader("Favorites", expanded: $favoritesExpanded)
            Button {
                groupEditor = .create
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .modifier(HoverHighlight())
            .help("New Group")
            .accessibilityLabel("New Group")
        }
        .listRowInsets(EdgeInsets(top: 2, leading: 4, bottom: 2, trailing: 8))
        .anchorPreference(key: FavoriteDropAnchors.self, value: .bounds) {
            [.ungroupedHeader: $0]
        }
    }

    private func groupRow(_ group: FavoriteGroup) -> some View {
        Button {
            sidebarFavorites.toggleGroupExpanded(group.id)
        } label: {
            HStack(spacing: 6) {
                disclosureChevron(group.isExpanded)
                Text(group.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(group.name)
        .accessibilityValue(group.isExpanded ? "Expanded" : "Collapsed")
        .listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 8))
        .anchorPreference(key: FavoriteDropAnchors.self, value: .bounds) {
            [.group(group.id): $0]
        }
        .contextMenu {
            Button("Rename Group…") {
                groupEditor = .rename(id: group.id, currentName: group.name)
            }
            Divider()
            Button("Ungroup Favorites") {
                animateMove(Set(group.folders)) { sidebarFavorites.removeGroup(group.id) }
            }
        }
    }

    private func emptyGroupRow(_ group: FavoriteGroup) -> some View {
        Text("Drag Favorites here")
            .font(.callout)
            .foregroundStyle(.secondary)
            .opacity(targetedGroup == group.id ? 0 : 1)
            .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
            .contentShape(.rect)
            .listRowInsets(EdgeInsets(top: 2, leading: 28, bottom: 2, trailing: 8))
            .anchorPreference(key: FavoriteDropAnchors.self, value: .bounds) {
                [.groupEmpty(group.id): $0]
            }
    }

    private func favoriteRow(_ folder: URL, placement: FavoritePlacement) -> some View {
        let leadingInset: CGFloat = placement == .ungrouped ? 12 : 24
        return sidebarButton(favoriteLocation(for: folder), leadingInset: leadingInset)
            .opacity(movingFavorites.contains(folder) ? 0 : draggedFavorite == folder ? 0.4 : 1)
            .transaction { if movingFavorites.contains(folder) { $0.animation = nil } }
            .anchorPreference(key: FavoriteDropAnchors.self, value: .bounds) {
                [.favorite(folder): $0]
            }
            .contextMenu {
                Button("Move Up") { animateMove([folder]) { sidebarFavorites.move(folder, by: -1) } }
                    .disabled(!sidebarFavorites.canMove(folder, by: -1))
                Button("Move Down") { animateMove([folder]) { sidebarFavorites.move(folder, by: 1) } }
                    .disabled(!sidebarFavorites.canMove(folder, by: 1))
                if !sidebarFavorites.groups.isEmpty || placement != .ungrouped {
                    Divider()
                    Menu("Move to Group") {
                        if placement != .ungrouped {
                            Button("Ungrouped Favorites") {
                                animateMove([folder]) { sidebarFavorites.move(folder, to: .ungrouped) }
                            }
                            if !sidebarFavorites.groups.isEmpty {
                                Divider()
                            }
                        }
                        ForEach(sidebarFavorites.groups) { group in
                            Button(group.name) {
                                animateMove([folder]) { sidebarFavorites.move(folder, to: .group(group.id)) }
                            }
                            .disabled(placement == .group(group.id))
                        }
                    }
                }
                Divider()
                Button("Remove from Favorites") { sidebarFavorites.remove(folder) }
            }
    }

    private func volumeRow(_ volume: MountedVolume) -> some View {
        let selected = !isUnavailable && (directory == volume.url || canonicalDirectoryPath == volume.canonicalPath)
        let isEjecting = mountedVolumes.isEjecting(volume)
        return HStack(spacing: 4) {
            Button {
                visit(volume.url)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: volume.icon)
                        .font(.system(size: 15, weight: .medium))
                        .symbolVariant(selected ? .fill : .none)
                        .foregroundStyle(selected ? BrowserChrome.selectedIcon : BrowserChrome.icon)
                        .frame(width: 18)
                    Text(volume.displayName)
                        .fontWeight(selected ? .semibold : .regular)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(volume.url.path)
            .accessibilityLabel(volume.displayName)
            .accessibilityIdentifier("sidebar-volume")
            .accessibilityAddTraits(selected ? .isSelected : [])

            if volume.isEjectable {
                Button {
                    eject(volume)
                } label: {
                    Group {
                        if isEjecting {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "eject.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 20, height: 20)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .modifier(HoverHighlight())
                .help("Eject \(volume.displayName)")
                .accessibilityLabel("Eject \(volume.displayName)")
                .accessibilityIdentifier("sidebar-volume-eject")
                .disabled(isEjecting)
            }
        }
        .listRowInsets(EdgeInsets(top: 2, leading: 12, bottom: 2, trailing: 8))
        .listRowBackground(
            RoundedRectangle(cornerRadius: BrowserChrome.cornerRadius)
                .fill(selected ? BrowserChrome.pane.opacity(0.85) : Color.clear)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
        )
    }

    private func sidebarButton(_ location: Location, leadingInset: CGFloat = 12) -> some View {
        let selected = !isUnavailable && directory == location.url
        return Button {
            visit(location.url)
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
            .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(location.name)
        .listRowInsets(EdgeInsets(top: 2, leading: leadingInset, bottom: 2, trailing: 8))
        .listRowBackground(
            RoundedRectangle(cornerRadius: BrowserChrome.cornerRadius)
                .fill(selected ? BrowserChrome.pane.opacity(0.85) : Color.clear)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
        )
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func favoriteLocation(for folder: URL) -> Location {
        Location(name: folder.lastPathComponent, icon: FolderSymbols.icons[folder.path] ?? "folder", url: folder)
    }
}

private struct FavoriteGroupEditorSheet: View {
    let title: String
    let confirmTitle: String
    let initialName: String
    let commit: (String) -> FavoriteGroupError?
    let cancel: () -> Void

    @State private var name: String
    @State private var errorMessage: String?
    @State private var didCommit = false
    @FocusState private var nameFocused: Bool

    init(
        title: String,
        confirmTitle: String,
        initialName: String,
        commit: @escaping (String) -> FavoriteGroupError?,
        cancel: @escaping () -> Void
    ) {
        self.title = title
        self.confirmTitle = confirmTitle
        self.initialName = initialName
        self.commit = commit
        self.cancel = cancel
        _name = State(initialValue: initialName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
            TextField("Group Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)
                .accessibilityIdentifier("favorite-group-name")
                .onSubmit(submit)
                .onChange(of: name) {
                    errorMessage = nil
                }
            if let errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("favorite-group-error")
            }
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button(confirmTitle, action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmit)
            }
        }
        .padding(20)
        .frame(width: 300)
        .defaultFocus($nameFocused, true)
        .onAppear {
            nameFocused = true
        }
        .task {
            if !nameFocused { nameFocused = true }
        }
    }

    private var canSubmit: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !didCommit && !trimmed.isEmpty && trimmed != initialName && errorMessage == nil
    }

    private func submit() {
        guard canSubmit else { return }
        if let error = commit(name) {
            errorMessage = error.message
            nameFocused = true
        } else {
            didCommit = true
            cancel()
        }
    }
}
