import AppKit
import SwiftUI

struct BrowserSidebar: View {
    private struct Location {
        let name: String
        let icon: String
        let url: URL
    }

    private struct FavoriteFrames: PreferenceKey {
        static let defaultValue: [URL: Anchor<CGRect>] = [:]

        static func reduce(value: inout [URL: Anchor<CGRect>], nextValue: () -> [URL: Anchor<CGRect>]) {
            value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
        }
    }

    let sidebarFavorites: SidebarFavorites
    let directory: URL?
    let visit: (URL) -> Void

    private let home = FileManager.default.homeDirectoryForCurrentUser

    var body: some View {
        List {
            Section {
                ForEach(sidebarFavorites.folders, id: \.self) { folder in
                    favoriteRow(folder)
                }
                if let path = ProcessInfo.processInfo.environment["FILE_EXPLORER_SIDEBAR_DIRECTORY"] {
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
        let selected = directory == location.url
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

    private func favoriteLocation(for folder: URL) -> Location {
        Location(name: folder.lastPathComponent, icon: FolderSymbols.icons[folder.path] ?? "folder", url: folder)
    }
}
