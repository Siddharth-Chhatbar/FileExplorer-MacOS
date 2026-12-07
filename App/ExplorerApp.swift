import AppKit
import SwiftUI

@main
struct ExplorerApp: App {
    @AppStorage("hasAcknowledgedAccessSetup", store: ExplorerApp.preferences)
    private var hasAcknowledgedAccessSetup = false
    @AppStorage(DevelopmentApplication.codeEditor.pathKey, store: ExplorerApp.preferences)
    private var codeEditorPath = ""
    @AppStorage(DevelopmentApplication.terminal.pathKey, store: ExplorerApp.preferences)
    private var terminalPath = ""
    @State private var hasOfferedAccessSetup = false
    @State private var recentHistory = RecentHistory(preferences: ExplorerApp.preferences)
    @State private var sidebarFavorites = SidebarFavorites(preferences: ExplorerApp.preferences)
    @State private var softwareUpdates = SoftwareUpdates(preferences: ExplorerApp.preferences)

    private static let preferences: UserDefaults = {
        guard let suite = ProcessInfo.processInfo.environment["FILE_EXPLORER_PREFERENCES_SUITE"],
              let preferences = UserDefaults(suiteName: suite) else { return .standard }
        return preferences
    }()

    init() {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    var body: some Scene {
        WindowGroup("File Explorer", id: "browser") {
            ExplorerWindow(recentHistory: recentHistory, sidebarFavorites: sidebarFavorites, preferences: Self.preferences, requestAccessSetup: requestAccessSetup) {
                hasAcknowledgedAccessSetup = true
            }
            .task { await softwareUpdates.checkPeriodically() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 960, height: 580)
        .defaultLaunchBehavior(.presented)
        .commands {
            ExplorerCommands()
        }

        Settings {
            VStack(alignment: .leading, spacing: 16) {
                SoftwareUpdateSettings(updates: softwareUpdates)
                Divider()
                FilesystemAccessView()
                Divider()
                FinderFavoritesControl(sidebarFavorites: sidebarFavorites)
                Divider()
                applicationSetting(.terminal, path: $terminalPath, defaultLabel: "Terminal (Default)")
                applicationSetting(.codeEditor, path: $codeEditorPath, defaultLabel: "Choose…")
                Divider()
                HStack {
                    Text("Recent Searches and Locations")
                    Spacer()
                    Button("Clear History") { recentHistory.clear() }
                        .accessibilityIdentifier("clear-history")
                }
            }
            .frame(width: 460)
            .padding(24)
        }
        .restorationBehavior(.disabled)
    }

    private func applicationSetting(_ application: DevelopmentApplication, path: Binding<String>, defaultLabel: String) -> some View {
        HStack {
            Text(application.title)
            Spacer()
            if application == .terminal, !path.wrappedValue.isEmpty {
                Button("Use Default") { path.wrappedValue = "" }
            }
            Button(path.wrappedValue.isEmpty ? defaultLabel : URL(filePath: path.wrappedValue).deletingPathExtension().lastPathComponent) {
                guard let window = NSApp.keyWindow else { return }
                Task {
                    if let url = await application.choose(in: window) { path.wrappedValue = url.path }
                }
            }
            .accessibilityIdentifier(application.pathKey)
        }
    }

    private func requestAccessSetup() -> Bool {
        guard !hasAcknowledgedAccessSetup, !hasOfferedAccessSetup else { return false }
        hasOfferedAccessSetup = true
        return true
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

private struct ExplorerWindow: View {
    let recentHistory: RecentHistory
    let sidebarFavorites: SidebarFavorites
    let preferences: UserDefaults
    let requestAccessSetup: () -> Bool
    let acknowledgeAccessSetup: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var presentsAccessSetup = false

    var body: some View {
        ExplorerView(recentHistory: recentHistory, sidebarFavorites: sidebarFavorites, preferences: preferences, closeWindow: { dismiss() })
            .frame(minWidth: 720, minHeight: 360)
            .onAppear {
                if requestAccessSetup() { presentsAccessSetup = true }
            }
            .sheet(isPresented: $presentsAccessSetup) {
                VStack(alignment: .leading, spacing: 16) {
                    FinderFavoritesControl(sidebarFavorites: sidebarFavorites)
                    Divider()
                    FilesystemAccessView {
                        acknowledgeAccessSetup()
                        presentsAccessSetup = false
                    }
                }
                .frame(width: 460)
                .padding(24)
                .interactiveDismissDisabled()
            }
    }
}

private struct FinderFavoritesControl: View {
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

private struct FilesystemAccessView: View {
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
