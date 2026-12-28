import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct ShareDestination: Identifiable {
    enum Target {
        case service(NSSharingService)
        case application(URL, types: [UTType])
    }

    let id: String
    let target: Target

    var preferenceKey: String { "showShare" + id }

    let icon: NSImage

    init(id: String, target: Target) {
        self.id = id
        self.target = target
        switch target {
        case .service(let service): icon = service.image
        case .application(let url, _): icon = NSWorkspace.shared.icon(forFile: url.path)
        }
    }

    static let applications: [(name: String, bundleID: String, types: [UTType])] = [
        ("LocalSend", "org.localsend.localsendApp", []),
        ("Blip", "net.blip.macos", []),
        ("WhatsApp", "net.whatsapp.WhatsApp", [.image, .movie, .mp3, .mpeg4Audio, .aiff])
    ]

    static func available(
        resolve: (String) -> URL? = NSWorkspace.shared.urlForApplication(withBundleIdentifier:)
    ) -> [Self] {
        let system: [(String, NSSharingService.Name)] = [
            ("AirDrop", .sendViaAirDrop), ("Mail", .composeEmail), ("Messages", .composeMessage)
        ]
        let services = system.compactMap { name, service in
            NSSharingService(named: service).map { Self(id: name, target: .service($0)) }
        }
        return services + applications.compactMap { app in
            resolve(app.bundleID).map { Self(id: app.name, target: .application($0, types: app.types)) }
        }
    }

    func isEnabled(in preferences: UserDefaults) -> Bool {
        preferences.object(forKey: preferenceKey) as? Bool != false
    }

    func accepts(_ files: [URL]) -> Bool {
        switch target {
        case .service(let service):
            return service.canPerform(withItems: files)
        case .application(_, let types):
            return types.isEmpty || files.allSatisfy { file in
                guard let type = UTType(filenameExtension: file.pathExtension) else { return false }
                return types.contains { type.conforms(to: $0) }
            }
        }
    }
}

private struct ShareShortcutPicker: View {
    let preferences: UserDefaults
    @State private var isPresented = false
    @FocusState private var focusedShortcut: String?
    @State private var shortcuts: [ShareDestination] = []
    @State private var enabled: Set<String> = []

    var body: some View {
        HStack {
            Text("Share shortcuts").font(.headline).accessibilityAddTraits(.isHeader)
            Spacer()
            Button {
                if !isPresented { refresh() }
                isPresented.toggle()
            } label: {
                HStack(spacing: 8) {
                    Text("\(enabled.count) selected")
                    Image(systemName: "chevron.down").font(.caption)
                }
            }
            .accessibilityIdentifier("share-shortcuts")
            .accessibilityLabel("Share shortcuts")
            .accessibilityValue("\(enabled.count) selected")
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(shortcuts) { destination in
                            Toggle(isOn: selection(for: destination)) {
                                HStack(spacing: 8) {
                                    Image(nsImage: destination.icon).resizable().frame(width: 22, height: 22)
                                        .accessibilityHidden(true)
                                    Text(destination.id)
                                    Spacer()
                                }
                                .frame(height: 34)
                                .contentShape(Rectangle())
                            }
                            .toggleStyle(.checkbox)
                            .focusable()
                            .focused($focusedShortcut, equals: destination.id)
                            .onKeyPress(.space) {
                                selection(for: destination).wrappedValue.toggle()
                                return .handled
                            }
                            .accessibilityLabel(destination.id)
                        }
                    }
                    .padding(12)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: 210, height: min(296, CGFloat(shortcuts.count) * 34 + 24))
                .onAppear { focusedShortcut = shortcuts.first?.id }
                .onKeyPress(.escape) {
                    isPresented = false
                    return .handled
                }
            }
        }
        .onAppear(perform: refresh)
    }

    private func refresh() {
        shortcuts = ShareDestination.available()
        enabled = Set(shortcuts.filter { $0.isEnabled(in: preferences) }.map(\.id))
    }

    private func selection(for destination: ShareDestination) -> Binding<Bool> {
        Binding {
            enabled.contains(destination.id)
        } set: { selected in
            focusedShortcut = destination.id
            if selected { enabled.insert(destination.id) }
            else { enabled.remove(destination.id) }
            preferences.set(selected, forKey: destination.preferenceKey)
        }
    }
}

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
        preferences: UserDefaults,
        recentHistory: RecentHistory,
        sidebarFavorites: SidebarFavorites,
        softwareUpdates: SoftwareUpdates,
        terminalPath: Binding<String>,
        codeEditorPath: Binding<String>
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                switch self {
                case .general:
                    Text("Favorites").font(.headline).accessibilityAddTraits(.isHeader)
                    FinderFavoritesControl(sidebarFavorites: sidebarFavorites, inSettings: true)
                    Divider().padding(.vertical, 8)
                    Text("History").font(.headline).accessibilityAddTraits(.isHeader)
                    HStack {
                        Text("Recent Searches and Locations")
                        Spacer()
                        Button("Clear History") { recentHistory.clear() }
                            .accessibilityIdentifier("clear-history")
                    }
                case .apps:
                    Text("External applications").font(.headline).accessibilityAddTraits(.isHeader)
                    ApplicationSettingRow(application: .terminal, path: terminalPath, defaultLabel: "Terminal (Default)")
                    ApplicationSettingRow(application: .codeEditor, path: codeEditorPath, defaultLabel: "None")
                    Divider().padding(.vertical, 8)
                    ShareShortcutPicker(preferences: preferences)
                    Text("Choose which apps appear in Share. More… opens the macOS share menu.")
                        .font(.caption).foregroundStyle(.secondary)
                case .access:
                    FilesystemAccessView()
                case .updates:
                    SoftwareUpdateSettings(updates: softwareUpdates)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

struct SettingsView: View {
    let preferences: UserDefaults
    let recentHistory: RecentHistory
    let sidebarFavorites: SidebarFavorites
    let softwareUpdates: SoftwareUpdates
    @AppStorage private var terminalPath: String
    @AppStorage private var codeEditorPath: String
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var selection: SettingsSection = .general
    @FocusState private var focusedSection: SettingsSection?
    @State private var hoveredSection: SettingsSection?

    init(
        recentHistory: RecentHistory,
        sidebarFavorites: SidebarFavorites,
        softwareUpdates: SoftwareUpdates,
        preferences: UserDefaults
    ) {
        self.preferences = preferences
        self.recentHistory = recentHistory
        self.sidebarFavorites = sidebarFavorites
        self.softwareUpdates = softwareUpdates
        _terminalPath = AppStorage(wrappedValue: "", DevelopmentApplication.terminal.pathKey, store: preferences)
        _codeEditorPath = AppStorage(wrappedValue: "", DevelopmentApplication.codeEditor.pathKey, store: preferences)
    }

    var body: some View {
        VStack(spacing: 0) {
            navigation
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Settings sections")
            Divider()
            selection.content(
                preferences: preferences,
                recentHistory: recentHistory,
                sidebarFavorites: sidebarFavorites,
                softwareUpdates: softwareUpdates,
                terminalPath: $terminalPath,
                codeEditorPath: $codeEditorPath
            )
            .id(selection)
            .frame(height: 244)
        }
        .frame(width: 500)
        .navigationTitle(selection.title)
    }

    private var usesGlass: Bool {
        if #available(macOS 26, *) { return !reduceTransparency }
        return false
    }

    @ViewBuilder
    private var navigation: some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        let buttons = HStack(spacing: 6) {
            ForEach(SettingsSection.allCases) { sectionButton($0) }
        }
        .padding(4)

        if #available(macOS 26, *), usesGlass {
            buttons.glassEffect(.regular, in: shape)
        } else if reduceTransparency {
            buttons.background(Color(nsColor: .controlBackgroundColor), in: shape)
        } else {
            buttons.background(.bar, in: shape)
        }
    }

    private func sectionButton(_ section: SettingsSection) -> some View {
        let selected = selection == section
        let hovered = hoveredSection == section
        let highlight = usesGlass ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.10)
        return Button {
            selection = section
        } label: {
            HStack(spacing: 6) {
                Image(systemName: section.symbol)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                Text(section.title)
                    .fontWeight(selected ? .semibold : .regular)
                    .foregroundStyle(selected || hovered ? Color.primary : Color.secondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(selected ? highlight : Color.primary.opacity(hovered ? 0.05 : 0), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($focusedSection, equals: section)
        .focusEffectDisabled()
        .onKeyPress(keys: [.space, .return]) { _ in
            selection = section
            return .handled
        }
        .overlay {
            if focusedSection == section {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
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
        let name = path.isEmpty ? defaultLabel : URL(filePath: path).applicationDisplayName
        HStack {
            Text(application.title).frame(width: 100, alignment: .leading)
            Text(name)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(name)
            Spacer(minLength: 4)
            if application == .terminal, !path.isEmpty {
                Button("Use Default") { path = "" }
                    .fixedSize()
                    .accessibilityLabel("Use Default Terminal")
            }
            Button {
                guard let window = NSApp.keyWindow else { return }
                Task {
                    if let url = await application.choose(in: window) { path = url.path }
                }
            } label: {
                Text(path.isEmpty ? "Choose…" : "Change…").frame(width: 72)
            }
            .accessibilityLabel("Choose \(application.title)")
            .accessibilityValue(name)
            .accessibilityIdentifier(application.pathKey)
        }
    }
}

private struct SoftwareUpdateSettings: View {
    let updates: SoftwareUpdates

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Software Updates").font(.headline).accessibilityAddTraits(.isHeader)
            HStack(alignment: .firstTextBaseline) {
                if updates.isBusy {
                    ProgressView().controlSize(.small)
                } else if updates.hasError {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                Text(updates.status)
                    .foregroundStyle(updates.hasError ? Color.primary : Color.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Check for Updates") { Task { await updates.check() } }
                if let release = updates.available {
                    if release.canInstallInApp {
                        Button("Install and Relaunch") { Task { await updates.install() } }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button("Download Disk Image") { updates.openDownload() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            .disabled(updates.isBusy)
        }
    }
}

struct FinderFavoritesControl: View {
    let sidebarFavorites: SidebarFavorites

    var inSettings = false

    var body: some View {
        let action = Button("Use Finder-Style Favorites") { sidebarFavorites.applyFinderStyle() }
            .accessibilityIdentifier("apply-finder-style-favorites")
        let description = Text("Replaces Favorites with Applications, Desktop, Documents, and Downloads.")
            .foregroundStyle(.secondary)
        if inSettings {
            HStack(spacing: 16) {
                description.fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                action.fixedSize()
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                action
                description
            }
        }
    }
}

struct FilesystemAccessView: View {
    var acknowledgeSetup: (() -> Void)?
    @State private var settingsHandoffFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: acknowledgeSetup == nil ? 7 : 12) {
            Group {
                if acknowledgeSetup == nil {
                    Text("Full Disk Access").font(.headline)
                } else {
                    Label("Full Disk Access", systemImage: "lock.shield")
                        .font(.title2.weight(.semibold))
                }
            }
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("filesystem-access-title")
            Text("Full Disk Access lets File Explorer browse locations protected by macOS privacy settings. You can keep browsing accessible folders without it.")
            Text("To grant access, add and enable File Explorer in System Settings → Privacy & Security → Full Disk Access.")
                .accessibilityIdentifier("filesystem-access-settings-path")
            Text("Normal filesystem permissions still apply.")
                .foregroundStyle(.secondary)
            if settingsHandoffFailed {
                Label {
                    Text("File Explorer couldn’t open System Settings. Follow the path above to open it manually.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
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
