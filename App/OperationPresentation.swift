import AppKit
import Carbon.HIToolbox
import SwiftUI

struct FilePaneOverlayFrames: PreferenceKey {
    static let defaultValue: [CGRect] = []

    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

struct PathCopyConfirmation {
    let id = UUID()
    let count: Int

    var message: String { count == 1 ? "Path copied" : "\(count) paths copied" }
}

struct OperationOverlay: View {
    let session: BrowserSession
    let softwareUpdates: SoftwareUpdates
    @Binding var pathCopyConfirmation: PathCopyConfirmation?
    let restoreFocus: () -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            pathCopyToast
            operationProgress
            updateNotification
        }
        .padding(10)
    }

    @ViewBuilder
    private var updateNotification: some View {
        if let release = softwareUpdates.notifiedUpdate {
            UpdateNotificationCard(
                release: release,
                updates: softwareUpdates,
                restoreFocus: restoreFocus
            )
            .excludeFromFilePane()
        }
    }

    @ViewBuilder
    private var pathCopyToast: some View {
        if let confirmation = pathCopyConfirmation {
            Label(confirmation.message, systemImage: "checkmark.circle.fill")
                .font(.callout.weight(.medium))
                .symbolRenderingMode(.hierarchical)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: .capsule)
                .overlay { Capsule().strokeBorder(.quaternary) }
                .shadow(color: .black.opacity(0.12), radius: 5, y: 2)
                .allowsHitTesting(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(confirmation.message)
                .accessibilityIdentifier("path-copy-confirmation")
                .task(id: confirmation.id) {
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    guard pathCopyConfirmation?.id == confirmation.id else { return }
                    pathCopyConfirmation = nil
                }
        }
    }

    @ViewBuilder
    private var operationProgress: some View {
        if session.transferPresentation != nil || session.showsTrashProgress {
            VStack(alignment: .trailing, spacing: 6) {
                if let transfer = session.transferPresentation {
                    transferCard(transfer)
                }
                if session.showsTrashProgress {
                    trashCard
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func transferCard(_ transfer: BrowserSession.TransferPresentation) -> some View {
        let status = transfer.isCanceling ? "Canceling…" : (transfer.operation == .move ? "Moving…" : "Copying…")
        return HStack(spacing: 8) {
            Text(status)
                .accessibilityIdentifier("transfer-status")
            transferIndicator(transfer.progress)
                .frame(width: 130)
                .accessibilityLabel(status)
                .accessibilityIdentifier("transfer-progress")
            Button("Cancel") {
                session.cancelTransfer(transfer.jobID)
                restoreFocus()
            }
            .controlSize(.small)
            .disabled(transfer.isCanceling)
            .accessibilityIdentifier("cancel-transfer")
        }
        .modifier(OperationProgressCard(identifier: "transfer-progress-card"))
        .excludeFromFilePane()
    }

    private var trashCard: some View {
        HStack(spacing: 8) {
            Text("Moving to Trash…")
                .accessibilityIdentifier("trash-status")
            ProgressView()
                .controlSize(.small)
                .progressViewStyle(.linear)
                .frame(width: 96)
                .accessibilityLabel("Moving to Trash")
        }
        .modifier(OperationProgressCard(identifier: "trash-progress-card"))
    }

    @ViewBuilder
    private func transferIndicator(_ progress: TransferProgress) -> some View {
        switch progress {
        case .indeterminate:
            ProgressView()
                .progressViewStyle(.linear)
                .frame(maxWidth: .infinity)
        case let .bytes(copied, total):
            ProgressView(value: Double(copied), total: Double(total)) {
                EmptyView()
            } currentValueLabel: {
                Text("\(copied.formatted(.byteCount(style: .file))) of \(total.formatted(.byteCount(style: .file)))")
                    .monospacedDigit()
            }
        case let .items(moved, total):
            ProgressView(value: Double(moved), total: Double(total)) {
                EmptyView()
            } currentValueLabel: {
                Text("\(moved) of \(total) items")
                    .monospacedDigit()
            }
        }
    }
}

struct OperationSheet: View {
    let session: BrowserSession
    let windowPrompt: BrowserSheetPrompt?
    let restoreFocus: () -> Void

    var body: some View {
        BrowserSheetPresenter(prompt: prompt)
    }

    private var prompt: BrowserSheetPrompt? {
        if let draft = session.renameDraft {
            if let failure = draft.failure {
                let id = draft.failureID
                return BrowserSheetPrompt(id: id, style: .warning,
                    title: "Couldn’t rename “\(draft.source.lastPathComponent)”.", messages: [failure.description],
                    buttons: [.dismiss]) { _ in
                    session.dismissRenameFailure(draft, id: id)
                }
            }
            if let change = draft.extensionChange {
                return BrowserSheetPrompt(id: change.id, style: .warning,
                    title: "Change file extension?",
                    messages: ["Renaming this file to “\(change.name)” may change which apps can open it."],
                    buttons: [.init(title: "OK"), .init(title: "Cancel", key: "\u{1b}")]) { accepted in
                    if accepted {
                        session.confirmExtensionChange(change)
                    } else {
                        session.cancelExtensionChange(change)
                    }
                }
            }
        }
        if let replacement = session.copyReplacement {
            return BrowserSheetPrompt(id: replacement.id, style: .warning,
                title: "Replace “\(replacement.source.lastPathComponent)”?",
                messages: ["“\(replacement.destination.path)” already contains a file with that name."],
                buttons: [.init(title: "Replace", key: "", destructive: true), .init(title: "Skip", key: "\u{1b}")]) { replace in
                session.resolveCopyReplacement(replacement, replace: replace)
                restoreFocus()
            }
        }
        if let windowPrompt { return windowPrompt }
        let failures = session.operationFailures
        guard let first = failures.first else { return nil }
        let ids = Set(failures.map(\.id))
        let title = failures.count == 1 ? "File Operation Failed" : "File Operation Errors"
        return BrowserSheetPrompt(id: first.id, style: .warning, title: title,
            messages: failures.map(operationErrorMessage), buttons: [.dismiss]) { _ in
            session.dismissOperationFailures(ids)
            restoreFocus()
        }
    }

    private func operationErrorMessage(_ failure: BrowserSession.OperationFailure) -> String {
        let name = failure.source.lastPathComponent
        switch failure.kind {
        case let .application(.open, reason):
            return "Couldn’t open “\(name)”. \(reason)"
        case let .application(.openWith(application), reason):
            return "Couldn’t open “\(name)” with \(application.applicationDisplayName). \(reason)"
        case let .application(.setDefault(application), reason):
            return "Couldn’t set \(application.applicationDisplayName) as the default app for files of the same type as “\(name)”. \(reason)"
        case let .clipboard(operation):
            let verb = operation == .move ? "cut" : "copy"
            return "Couldn’t \(verb) \(name) to the clipboard. The clipboard rejected the file."
        case let .createFolder(folderName, reason):
            return "Couldn’t create folder “\(folderName)” in “\(name)”. \(reason.description)"
        case let .eject(volumeName, reason):
            return "Couldn’t eject “\(volumeName)”. \(reason)"
        case let .paste(_, destination, .nameCollision):
            return "Skipped \(name). That name already exists in \(destination.lastPathComponent)."
        case let .paste(_, destination, .destinationInsideSource):
            return "Skipped \(name). \(destination.lastPathComponent) is inside that folder."
        case let .paste(_, destination, .crossVolume):
            return "Skipped \(name). Moving to \(destination.lastPathComponent) requires the same volume."
        case let .paste(_, destination, .replacementSourceChanged):
            return "Couldn’t replace \(name) in \(destination.lastPathComponent). The source file changed."
        case let .paste(_, destination, .replacementDestinationChanged):
            return "Couldn’t replace \(name) in \(destination.lastPathComponent). The destination changed."
        case let .paste(_, destination, .replacementRecovery(location)):
            return "Couldn’t finish replacing \(name) in \(destination.lastPathComponent). Check \(location.path) for the displaced item."
        case let .paste(operation, destination, .filesystem(reason)):
            let verb = operation == .move ? "move" : "copy"
            return "Couldn’t \(verb) \(name) to \(destination.lastPathComponent). \(reason)"
        case let .renameRefresh(destination, reason):
            return "Renamed “\(name)” to “\(destination.lastPathComponent)”, but couldn’t refresh this folder. \(reason)"
        case let .refresh(reason):
            return "Couldn’t refresh “\(name)”. \(reason)"
        case let .trash(reason):
            return "Couldn’t move “\(name)” to Trash. \(reason)"
        }
    }
}

private extension View {
    func excludeFromFilePane() -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: FilePaneOverlayFrames.self, value: [geometry.frame(in: .named("filePane"))])
            }
        }
    }
}

private struct UpdateNotificationCard: View {
    let release: ReleaseUpdate
    let updates: SoftwareUpdates
    let restoreFocus: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var title: String {
        release.prerelease ? "Prerelease Available" : "Update Available"
    }

    private var message: String {
        if updates.isInstalling { return updates.status }
        if let error = updates.installError { return error }
        if let notice = updates.notificationNotice { return notice }
        return release.prerelease
            ? "Prerelease \(release.version) is available."
            : "Version \(release.version) is available."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Group {
                    if updates.isInstalling {
                        ProgressView().controlSize(.small)
                    } else if updates.installError != nil {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    } else {
                        Image(systemName: "arrow.down.circle.fill")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .frame(width: 16, height: 16)
                .padding(.top, 1)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .accessibilityIdentifier("update-notification-title")
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(updates.installError != nil ? Color.primary : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("update-notification-message")
                }
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Dismiss") {
                    updates.dismissNotification()
                    restoreFocus()
                }
                .accessibilityIdentifier("update-notification-dismiss")
                if release.canInstallInApp {
                    Button("Install and Relaunch") {
                        Task {
                            await updates.install()
                            restoreFocus()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("update-notification-install")
                } else {
                    Button("Download Disk Image") {
                        updates.openDownload()
                        restoreFocus()
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("update-notification-download")
                }
            }
            .controlSize(.small)
            .disabled(updates.isBusy)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minWidth: 248, maxWidth: 304, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: BrowserChrome.cornerRadius)
            if reduceTransparency {
                shape.fill(Color(nsColor: .controlBackgroundColor))
            } else {
                shape.fill(.regularMaterial)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: BrowserChrome.cornerRadius)
                .strokeBorder(Color(nsColor: .separatorColor))
                .allowsHitTesting(false)
        }
        .contentShape(.rect)
        .shadow(color: .black.opacity(0.12), radius: 5, y: 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("update-notification")
    }
}

private struct OperationProgressCard: ViewModifier {
    let identifier: String
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        content
            .font(.callout)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                let shape = RoundedRectangle(cornerRadius: BrowserChrome.cornerRadius)
                if reduceTransparency {
                    shape.fill(Color(nsColor: .controlBackgroundColor))
                } else {
                    shape.fill(.regularMaterial)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: BrowserChrome.cornerRadius)
                    .strokeBorder(Color(nsColor: .separatorColor))
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(identifier)
    }
}

@MainActor
struct BrowserSheetPrompt {
    struct Button {
        static let dismiss = Button(title: "OK")

        let title: String
        var key: String?
        var destructive = false
    }

    struct Alert {
        let style: NSAlert.Style
        let title: String
        let messages: [String]
        let buttons: [Button]
        var accessory: NSView? = nil
        let respond: (Bool) -> Void
    }

    enum Content {
        case alert(Alert)
        case sheet(makeView: (_ maxHeight: CGFloat, _ close: @escaping () -> Void) -> AnyView, dismiss: () -> Void)
    }

    let id: UUID
    let content: Content

    init(
        id: UUID,
        style: NSAlert.Style,
        title: String,
        messages: [String],
        buttons: [Button],
        accessory: NSView? = nil,
        respond: @escaping (Bool) -> Void
    ) {
        self.id = id
        content = .alert(Alert(
            style: style, title: title, messages: messages,
            buttons: buttons, accessory: accessory, respond: respond
        ))
    }

    init(id: UUID, content: Content) {
        self.id = id
        self.content = content
    }

    static func properties(
        id: UUID,
        request: DetailsPaneRequest,
        initialProperties: ItemProperties?,
        loadProperties: @escaping ItemPropertiesLoader.LoadProperties = ItemProperties.load,
        dismiss: @escaping () -> Void
    ) -> Self {
        Self(id: id, content: .sheet(makeView: { maxHeight, close in
            AnyView(PropertiesSheet(
                request: request,
                initialProperties: initialProperties,
                maxHeight: maxHeight,
                loadProperties: loadProperties,
                dismiss: close
            ))
        }, dismiss: dismiss))
    }

    static func selectDefaultApp(id: UUID, file: URL, applications: [URL], respond: @escaping (URL?) -> Void) -> Self {
        let picker = NSPopUpButton()
        picker.setAccessibilityLabel("Default app")
        let choices = FileContextActions.defaultApplicationChoices(for: file, from: applications)
        for item in choices.items { picker.menu?.addItem(item) }
        picker.selectItem(at: choices.selectedIndex)
        picker.sizeToFit()
        return Self(id: id, style: .warning, title: "Select Default App",
            messages: ["Choose the app macOS should use for all files of the same type as “\(file.lastPathComponent)”."],
            buttons: [.init(title: "Set Default"), .init(title: "Cancel", key: "\u{1b}")], accessory: picker) { accepted in
            let index = picker.indexOfSelectedItem
            respond(accepted && applications.indices.contains(index) ? applications[index] : nil)
        }
    }
}

private struct BrowserSheetPresenter: NSViewRepresentable {
    let prompt: BrowserSheetPrompt?

    func makeNSView(context: Context) -> Presenter { Presenter() }

    func updateNSView(_ view: Presenter, context: Context) {
        view.prompt = prompt
        view.presentIfNeeded()
    }

    final class Presenter: NSView {
        var prompt: BrowserSheetPrompt?
        private var presentedID: UUID?
        private weak var presentedSheet: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let notifications = NotificationCenter.default
            notifications.removeObserver(self, name: NSWindow.didEndSheetNotification, object: nil)
            if let window {
                notifications.addObserver(self, selector: #selector(sheetDidEnd(_:)), name: NSWindow.didEndSheetNotification, object: window)
            }
            presentIfNeeded()
        }

        @objc private func sheetDidEnd(_ notification: Notification) {
            Task { [weak self] in self?.presentIfNeeded() }
        }

        func presentIfNeeded() {
            if prompt == nil, let presentedSheet, let window, window.attachedSheet === presentedSheet {
                window.endSheet(presentedSheet)
                return
            }
            guard presentedID == nil, let prompt, let window, window.attachedSheet == nil else { return }
            presentedID = prompt.id
            switch prompt.content {
            case let .alert(spec):
                presentAlert(spec, id: prompt.id, in: window)
            case let .sheet(makeView, dismiss):
                presentSheet(makeView: makeView, id: prompt.id, in: window, dismiss: dismiss)
            }
        }

        private func presentAlert(_ spec: BrowserSheetPrompt.Alert, id: UUID, in window: NSWindow) {
            let alert = NSAlert()
            alert.alertStyle = spec.style
            alert.messageText = spec.title
            if spec.messages.count > 4 {
                alert.informativeText = "\(spec.messages.count) items need attention."
                alert.accessoryView = messageList(spec.messages)
            } else {
                alert.informativeText = spec.messages.joined(separator: "\n\n")
            }
            for button in spec.buttons {
                let control = alert.addButton(withTitle: button.title)
                control.hasDestructiveAction = button.destructive
                if let key = button.key { control.keyEquivalent = key }
            }
            if let accessory = spec.accessory {
                alert.accessoryView = accessory
                alert.window.initialFirstResponder = accessory
            }
            alert.beginSheetModal(for: window) { [weak self] response in
                guard let self else { return }
                if self.prompt?.id == id { self.prompt = nil }
                presentedID = nil
                spec.respond(response == .alertFirstButtonReturn)
            }
        }

        private func presentSheet(
            makeView: (_ maxHeight: CGFloat, _ close: @escaping () -> Void) -> AnyView,
            id: UUID,
            in window: NSWindow,
            dismiss: @escaping () -> Void
        ) {
            let availableHeight = window.contentLayoutRect.height > 0
                ? window.contentLayoutRect.height - 48
                : PropertiesSheet.defaultMaxHeight
            let maxHeight = PropertiesSheet.clampedMaxHeight(for: availableHeight)
            let sheetWindow = SheetWindow(
                contentRect: .zero,
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            sheetWindow.isReleasedWhenClosed = false
            let close: () -> Void = { [weak window, weak sheetWindow] in
                guard let window, let sheetWindow else { return }
                window.endSheet(sheetWindow)
            }
            sheetWindow.cancel = close
            let hosting = SheetHostingController(rootView: makeView(maxHeight, close))
            hosting.sizingOptions = .preferredContentSize
            sheetWindow.contentViewController = hosting
            let initialSize = hosting.sizeThatFits(in: NSSize(width: CGFloat.greatestFiniteMagnitude, height: maxHeight))
            if initialSize.width > 0, initialSize.height > 0 {
                sheetWindow.setContentSize(initialSize)
            }
            presentedSheet = sheetWindow
            window.beginSheet(sheetWindow) { [weak self] _ in
                sheetWindow.cancel = nil
                sheetWindow.contentViewController = nil
                guard let self else { return }
                if self.prompt?.id == id { self.prompt = nil }
                presentedID = nil
                presentedSheet = nil
                dismiss()
            }
        }

        private func messageList(_ messages: [String]) -> NSScrollView {
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 330, height: 128))
            let text = NSTextView(frame: scroll.bounds)
            text.string = messages.joined(separator: "\n\n")
            text.isEditable = false
            text.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            text.textContainerInset = NSSize(width: 4, height: 4)
            text.autoresizingMask = [.width]
            text.isVerticallyResizable = true
            scroll.documentView = text
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            scroll.setAccessibilityLabel("File operation errors")
            return scroll
        }
    }
}

private final class SheetHostingController<Content: View>: NSHostingController<Content> {
    override var preferredContentSize: NSSize {
        didSet {
            syncWindowSize()
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        syncWindowSize()
    }

    private func syncWindowSize() {
        let target = preferredContentSize
        guard target.width > 0, target.height > 0, let window = view.window else { return }
        let current = window.contentRect(forFrameRect: window.frame).size
        guard abs(current.width - target.width) > 0.5 || abs(current.height - target.height) > 0.5 else { return }
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: target))
        if let parent = window.sheetParent {
            let parentContent = parent.contentLayoutRect.isEmpty
                ? parent.frame
                : parent.convertToScreen(parent.contentLayoutRect)
            frame.origin.x = parentContent.midX - frame.width / 2
            frame.origin.y = parentContent.midY - frame.height / 2
        } else {
            frame.origin.x = window.frame.midX - frame.width / 2
            frame.origin.y = window.frame.midY - frame.height / 2
        }
        window.setFrame(frame, display: true)
    }
}

private final class SheetWindow: NSPanel {
    var cancel: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        cancel?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.normalizedCommandModifiers.isEmpty, event.keyCode == UInt16(kVK_Escape) {
            cancel?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

struct ShareDialog: View {
    @FocusState private var focusedDestination: String?
    private let tileSize: CGFloat = 76
    private let spacing: CGFloat = 8
    let files: [URL]
    let services: [NSSharingService]
    let choose: (NSSharingService?) -> Void
    let cancel: () -> Void

    static func destinations(
        for files: [URL], preferences: UserDefaults, open: @escaping (URL, [URL]) -> Void
    ) -> [NSSharingService] {
        ShareDestination.allCases
            .filter { preferences.object(forKey: $0.preferenceKey) as? Bool != false }
            .compactMap { destination -> NSSharingService? in
                if let application = destination.applicationURL {
                    let icon = NSWorkspace.shared.icon(forFile: application.path)
                    return NSSharingService(title: destination.rawValue, image: icon, alternateImage: nil) {
                        open(application, files)
                    }
                }
                guard let service = destination.service, service.canPerform(withItems: files) else { return nil }
                return service
            }
    }

    static func present(
        _ targets: CommandTargets, in window: NSWindow, preferences: UserDefaults,
        open: @escaping (URL, [URL]) -> Void
    ) {
        let files = targets.shareableURLs
        guard !files.isEmpty, window.attachedSheet == nil else { return }
        let services = destinations(for: files, preferences: preferences, open: open)
        let panel = SheetWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = "Share"
        let cancel = { [weak window, weak panel] in
            guard let window, let panel else { return }
            window.endSheet(panel, returnCode: .cancel)
        }
        panel.cancel = cancel
        var selected: NSSharingService?
        let dialog = ShareDialog(files: files, services: services, choose: { [weak window, weak panel] service in
            guard let window, let panel else { return }
            selected = service
            window.endSheet(panel, returnCode: .OK)
        }, cancel: cancel)
        let host = NSHostingView(rootView: dialog)
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        window.beginSheet(panel) { [weak window] response in
            guard response == .OK, let view = window?.contentView else { return }
            if let selected {
                selected.perform(withItems: files)
            } else {
                let center = NSRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
                NSSharingServicePicker(items: files).show(relativeTo: center, of: view, preferredEdge: .minY)
            }
        }
        panel.setFrameOrigin(NSPoint(x: window.frame.midX - panel.frame.width / 2,
                                     y: window.frame.midY - panel.frame.height / 2))
    }

    var body: some View {
        VStack(spacing: 18) {
            Text(files.count == 1 ? "Share “\(files[0].lastPathComponent)”" : "Share \(files.count) files")
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack(spacing: spacing) {
                ForEach(services, id: \.self) { service in
                    destination(service.title, action: { choose(service) }) {
                        Image(nsImage: service.image).resizable().scaledToFit()
                    }
                }
                destination("More…", action: { choose(nil) }) {
                    Image(systemName: "ellipsis.circle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary)
                }
            }
            Divider()
            Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
        }
        .frame(width: max(256, tileSize + CGFloat(services.count) * (tileSize + spacing)))
        .padding(22)
    }

    private func destination(_ title: String, action: @escaping () -> Void, @ViewBuilder icon: () -> some View) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                icon().frame(width: 40, height: 40)
                Text(title).font(.callout)
            }
            .frame(width: tileSize, height: tileSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(ShareDestinationStyle())
        .focusable()
        .focused($focusedDestination, equals: title)
        .focusEffectDisabled()
        .onKeyPress(keys: [.space, .return]) { _ in
            action()
            return .handled
        }
        .overlay {
            if focusedDestination == title {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
    }
}

private struct ShareDestinationStyle: ButtonStyle {
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.16 : hovered ? 0.08 : 0), in: shape)
            .onHover { hovered = $0 }
    }
}
