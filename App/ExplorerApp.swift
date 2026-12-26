import AppKit
import SwiftUI

@main
struct ExplorerApp: App {
    @AppStorage("hasAcknowledgedAccessSetup", store: ExplorerApp.preferences)
    private var hasAcknowledgedAccessSetup = false
    @State private var hasOfferedAccessSetup = false
    @State private var recentHistory = RecentHistory(preferences: ExplorerApp.preferences)
    @State private var sidebarFavorites = SidebarFavorites(preferences: ExplorerApp.preferences)
    @State private var mountedVolumes = MountedVolumes()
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
            ExplorerWindow(
                recentHistory: recentHistory,
                sidebarFavorites: sidebarFavorites,
                mountedVolumes: mountedVolumes,
                softwareUpdates: softwareUpdates,
                preferences: Self.preferences,
                requestAccessSetup: requestAccessSetup
            ) {
                hasAcknowledgedAccessSetup = true
            }
            .task {
                mountedVolumes.start()
                await softwareUpdates.checkPeriodically()
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 960, height: 580)
        .defaultLaunchBehavior(.presented)
        .commands {
            ExplorerCommands()
        }

        Settings {
            SettingsView(
                recentHistory: recentHistory,
                sidebarFavorites: sidebarFavorites,
                softwareUpdates: softwareUpdates,
                preferences: Self.preferences
            )
        }
        .restorationBehavior(.disabled)
    }

    private func requestAccessSetup() -> Bool {
        guard !hasAcknowledgedAccessSetup, !hasOfferedAccessSetup else { return false }
        hasOfferedAccessSetup = true
        return true
    }
}

private struct ExplorerWindow: View {
    let recentHistory: RecentHistory
    let sidebarFavorites: SidebarFavorites
    let mountedVolumes: MountedVolumes
    let softwareUpdates: SoftwareUpdates
    let preferences: UserDefaults
    let requestAccessSetup: () -> Bool
    let acknowledgeAccessSetup: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var presentsAccessSetup = false

    var body: some View {
        ExplorerView(
            recentHistory: recentHistory,
            sidebarFavorites: sidebarFavorites,
            mountedVolumes: mountedVolumes,
            softwareUpdates: softwareUpdates,
            preferences: preferences,
            closeWindow: { dismiss() }
        )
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
