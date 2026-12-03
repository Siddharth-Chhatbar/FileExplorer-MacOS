import AppKit
import SwiftUI

@main
struct ExplorerApp: App {
    @AppStorage("hasAcknowledgedAccessSetup", store: ExplorerApp.preferences)
    private var hasAcknowledgedAccessSetup = false
    @State private var hasOfferedAccessSetup = false

    private static var preferences: UserDefaults {
        guard let suite = ProcessInfo.processInfo.environment["FILE_EXPLORER_PREFERENCES_SUITE"],
              let preferences = UserDefaults(suiteName: suite) else { return .standard }
        return preferences
    }

    init() {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    var body: some Scene {
        WindowGroup("File Explorer", id: "browser") {
            ExplorerWindow(requestAccessSetup: requestAccessSetup) {
                hasAcknowledgedAccessSetup = true
            }
        }
        .defaultSize(width: 960, height: 580)
        .defaultLaunchBehavior(.presented)
        .commands {
            ExplorerCommands()
        }

        Settings {
            FilesystemAccessView()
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
    let requestAccessSetup: () -> Bool
    let acknowledgeAccessSetup: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var presentsAccessSetup = false

    var body: some View {
        ExplorerView(closeWindow: { dismiss() })
            .frame(minWidth: 720, minHeight: 360)
            .onAppear {
                if requestAccessSetup() { presentsAccessSetup = true }
            }
            .sheet(isPresented: $presentsAccessSetup) {
                FilesystemAccessView {
                    acknowledgeAccessSetup()
                    presentsAccessSetup = false
                }
                .interactiveDismissDisabled()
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
        .frame(width: 460)
        .padding(24)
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
