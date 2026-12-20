import AppKit
import SwiftUI

enum SettingsSection: CaseIterable, Hashable, Identifiable {
    case general
    case apps
    case access
    case updates

    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .apps: "Apps"
        case .access: "Access"
        case .updates: "Updates"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .apps: "square.grid.2x2"
        case .access: "lock.shield"
        case .updates: "arrow.triangle.2.circlepath"
        }
    }

    @MainActor
    @ViewBuilder
    func content(
        recentHistory: RecentHistory,
        sidebarFavorites: SidebarFavorites,
        softwareUpdates: SoftwareUpdates,
        terminalPath: Binding<String>,
        codeEditorPath: Binding<String>
    ) -> some View {
        Form {
            switch self {
            case .general:
                Section("Favorites") {
                    FinderFavoritesControl(sidebarFavorites: sidebarFavorites)
                }
                Section("History") {
                    HStack {
                        Text("Recent Searches and Locations")
                        Spacer()
                        Button("Clear History") { recentHistory.clear() }
                            .accessibilityIdentifier("clear-history")
                    }
                }
            case .apps:
                Section("External Applications") {
                    ApplicationSettingRow(application: .terminal, path: terminalPath, defaultLabel: "Terminal (Default)")
                    ApplicationSettingRow(application: .codeEditor, path: codeEditorPath, defaultLabel: "Choose…")
                }
            case .access:
                Section {
                    FilesystemAccessView()
                }
            case .updates:
                Section {
                    SoftwareUpdateSettings(updates: softwareUpdates)
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct SettingsView: View {
    let recentHistory: RecentHistory
    let sidebarFavorites: SidebarFavorites
    let softwareUpdates: SoftwareUpdates
    @AppStorage private var terminalPath: String
    @AppStorage private var codeEditorPath: String
    @State private var selection: SettingsSection = .general
    @State private var hoveredSection: SettingsSection?

    init(
        recentHistory: RecentHistory,
        sidebarFavorites: SidebarFavorites,
        softwareUpdates: SoftwareUpdates,
        preferences: UserDefaults
    ) {
        self.recentHistory = recentHistory
        self.sidebarFavorites = sidebarFavorites
        self.softwareUpdates = softwareUpdates
        _terminalPath = AppStorage(wrappedValue: "", DevelopmentApplication.terminal.pathKey, store: preferences)
        _codeEditorPath = AppStorage(wrappedValue: "", DevelopmentApplication.codeEditor.pathKey, store: preferences)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(SettingsSection.allCases) { sectionButton($0) }
            }
            .padding(.vertical, 8)
            Divider()
            selection.content(
                recentHistory: recentHistory,
                sidebarFavorites: sidebarFavorites,
                softwareUpdates: softwareUpdates,
                terminalPath: $terminalPath,
                codeEditorPath: $codeEditorPath
            )
            .id(selection)
            .frame(height: 300)
        }
        .frame(width: 500)
        .navigationTitle(selection.title)
    }

    private func sectionButton(_ section: SettingsSection) -> some View {
        let selected = selection == section
        let hovered = hoveredSection == section
        let background = selected
            ? Color.accentColor.opacity(hovered ? 0.2 : 0.13)
            : Color.primary.opacity(hovered ? 0.08 : 0)
        return Button {
            selection = section
        } label: {
            VStack(spacing: 4) {
                Image(systemName: section.symbol)
                    .font(.system(size: 19))
                    .frame(height: 22)
                Text(section.title).font(.caption)
            }
            .frame(width: 76, height: 54)
            .foregroundStyle(selected ? Color.accentColor : hovered ? Color.primary : Color.secondary)
            .background(background, in: .rect(cornerRadius: 9))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { inside in
            if inside { hoveredSection = section }
            else if hoveredSection == section { hoveredSection = nil }
        }
        .accessibilityLabel(section.title)
        .accessibilityIdentifier("settings-section-\(section.title)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct ApplicationSettingRow: View {
    let application: DevelopmentApplication
    @Binding var path: String
    let defaultLabel: String

    var body: some View {
        HStack {
            Text(application.title)
            Spacer()
            if application == .terminal, !path.isEmpty {
                Button("Use Default") { path = "" }
            }
            Button(path.isEmpty ? defaultLabel : URL(filePath: path).deletingPathExtension().lastPathComponent) {
                guard let window = NSApp.keyWindow else { return }
                Task {
                    if let url = await application.choose(in: window) { path = url.path }
                }
            }
            .accessibilityIdentifier(application.pathKey)
        }
    }
}

private struct SoftwareUpdateSettings: View {
    let updates: SoftwareUpdates

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Software Updates").font(.headline)
            Text(updates.status).foregroundStyle(.secondary)
            HStack {
                Button("Check for Updates") { Task { await updates.check() } }
                if let release = updates.available {
                    if release.canInstallInApp {
                        Button("Install and Relaunch") { Task { await updates.install() } }
                    } else {
                        Link("Download Disk Image", destination: release.downloadURL)
                    }
                }
            }
            .disabled(updates.isBusy)
        }
    }
}

struct FinderFavoritesControl: View {
    let sidebarFavorites: SidebarFavorites

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button("Use Finder-Style Favorites") { sidebarFavorites.applyFinderStyle() }
                .accessibilityIdentifier("apply-finder-style-favorites")
            Text("Replaces Favorites with Applications, Desktop, Documents, and Downloads.")
                .foregroundStyle(.secondary)
        }
    }
}

struct FilesystemAccessView: View {
    var acknowledgeSetup: (() -> Void)?
    @State private var settingsHandoffFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Full Disk Access", systemImage: "lock.shield")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("filesystem-access-title")
            Text("Full Disk Access lets File Explorer browse locations protected by macOS privacy settings. You can keep browsing accessible folders without it.")
            Text("To grant access, add and enable File Explorer in System Settings → Privacy & Security → Full Disk Access.")
                .accessibilityIdentifier("filesystem-access-settings-path")
            Text("Normal filesystem permissions still apply.")
                .foregroundStyle(.secondary)
            if settingsHandoffFailed {
                Text("File Explorer couldn’t open System Settings. Follow the path above to open it manually.")
            }
            HStack(spacing: 12) {
                Spacer()
                if let acknowledgeSetup {
                    Button("Continue Without Full Disk Access", action: acknowledgeSetup)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("continue-without-full-disk-access")
                }
                Button("Open System Settings", action: openSystemSettings)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("open-full-disk-access-settings")
            }
            .padding(.top, 4)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func openSystemSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")
        guard let url, NSWorkspace.shared.open(url) else {
            settingsHandoffFailed = true
            return
        }
        settingsHandoffFailed = false
        acknowledgeSetup?()
    }
}
