import AppKit
import ImageIO
import Observation
import SwiftUI
import UniformTypeIdentifiers

enum DetailsPaneSubject: Equatable, Hashable, Sendable {
    case folder(URL)
    case single(FileEntry)
    case multiple([FileEntry])

    init?(directory: URL?, listing: FileListing) {
        if listing.selection.isEmpty {
            guard let directory else { return nil }
            self = .folder(directory)
            return
        }
        if let entry = listing.singleEntry(in: listing.selection) {
            self = .single(entry)
            return
        }
        if let entries = listing.entries(matching: listing.selection), !entries.isEmpty {
            self = entries.count == 1 ? .single(entries[0]) : .multiple(entries)
            return
        }
        guard let directory else { return nil }
        self = .folder(directory)
    }

    init?(directory: URL?, targets: CommandTargets) {
        if let single = targets.single {
            self = .single(single)
            return
        }
        if targets.count > 1 {
            let entries = targets.entries
            if entries.count > 1 {
                self = .multiple(entries)
                return
            }
            if let single = entries.first {
                self = .single(single)
                return
            }
        }
        guard let directory else { return nil }
        self = .folder(directory)
    }

    var shareableURL: URL? {
        guard case let .single(entry) = self, !entry.isFolder else { return nil }
        return entry.url
    }

    var fallbackTitle: String {
        switch self {
        case let .folder(url):
            ItemProperties.folderDisplayName(for: url)
        case let .single(entry):
            entry.name
        case let .multiple(entries):
            "\(entries.count.formatted()) items selected"
        }
    }

    var previewEntry: FileEntry? {
        switch self {
        case let .folder(url):
            FileEntry(
                url: url,
                name: ItemProperties.folderDisplayName(for: url),
                isFolder: true,
                isRegularFile: false,
                kind: "Folder",
                size: nil,
                modified: nil
            )
        case let .single(entry):
            entry
        case .multiple:
            nil
        }
    }

    var allFolders: Bool {
        switch self {
        case .folder:
            true
        case let .single(entry):
            entry.isFolder
        case let .multiple(entries):
            entries.allSatisfy(\.isFolder)
        }
    }
}

struct ItemProperties: Equatable, Sendable {
    struct PixelDimensions: Equatable, Sendable {
        let width: Int
        let height: Int

        var label: String { "\(width) × \(height)" }
    }

    let name: String
    let kind: String
    let fullPath: String?
    let location: String
    let size: Int64?
    let folderItemCount: Int?
    let selectionCount: Int?
    let created: Date?
    let modified: Date?
    let permissions: String?
    let defaultApplication: String?
    let imageDimensions: PixelDimensions?

    static func load(for subject: DetailsPaneSubject) async -> ItemProperties {
        let worker = Task.detached(priority: .userInitiated) {
            read(for: subject)
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    static func folderDisplayName(for url: URL) -> String {
        if url.path == "/" { return "/" }
        let name = url.lastPathComponent
        return name.isEmpty ? url.path : name
    }

    static func itemCountLabel(_ count: Int) -> String {
        if count == 0 { return "Empty" }
        return count == 1 ? "1 item" : "\(count.formatted()) items"
    }

    static func formatPermissions(_ mode: Int) -> String {
        let bits = mode & 0o777
        let masks: [(Int, String)] = [
            (0o400, "r"), (0o200, "w"), (0o100, "x"),
            (0o040, "r"), (0o020, "w"), (0o010, "x"),
            (0o004, "r"), (0o002, "w"), (0o001, "x")
        ]
        let symbolic = masks.map { bits & $0.0 != 0 ? $0.1 : "-" }.joined()
        return "\(symbolic) (\(String(format: "%03o", bits)))"
    }

    private static let metadataKeys: Set<URLResourceKey> = [
        .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey,
        .fileSizeKey, .creationDateKey, .contentModificationDateKey
    ]

    private static func read(for subject: DetailsPaneSubject) -> ItemProperties {
        switch subject {
        case let .folder(url):
            readSingle(url: url, name: folderDisplayName(for: url), kind: "Folder", isFolder: true, fallbackSize: nil, fallbackModified: nil)
        case let .single(entry):
            readSingle(url: entry.url, name: entry.name, kind: entry.kind, isFolder: entry.isFolder, fallbackSize: entry.size, fallbackModified: entry.modified)
        case let .multiple(entries):
            readMultiple(entries)
        }
    }

    private static func readSingle(
        url: URL,
        name: String,
        kind: String,
        isFolder: Bool,
        fallbackSize: Int?,
        fallbackModified: Date?
    ) -> ItemProperties {
        let values = try? url.resourceValues(forKeys: metadataKeys)
        let isDirectory = isFolder || (values?.isDirectory == true && values?.isSymbolicLink != true && values?.isPackage != true)
        let isRegularFile = values?.isRegularFile == true && values?.isSymbolicLink != true
        let location = url.path == "/" ? "/" : url.deletingLastPathComponent().path
        let size: Int64? = isDirectory ? nil : (values?.fileSize ?? fallbackSize).map(Int64.init)
        let folderItemCount: Int?
        if isDirectory, !Task.isCancelled {
            folderItemCount = try? FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: nil,
                options: .skipsHiddenFiles
            ).count
        } else {
            folderItemCount = nil
        }
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let permissions = (attributes?[.posixPermissions] as? NSNumber).map { formatPermissions($0.intValue) }
        let defaultApplication: String?
        if !isDirectory, !Task.isCancelled {
            defaultApplication = NSWorkspace.shared.urlForApplication(toOpen: url)?
                .deletingPathExtension()
                .lastPathComponent
        } else {
            defaultApplication = nil
        }
        let imageDimensions: PixelDimensions?
        if isRegularFile, !Task.isCancelled, isImageFile(url) {
            imageDimensions = readImageDimensions(at: url)
        } else {
            imageDimensions = nil
        }
        return ItemProperties(
            name: name,
            kind: kind,
            fullPath: url.path,
            location: location,
            size: size,
            folderItemCount: folderItemCount,
            selectionCount: nil,
            created: values?.creationDate ?? (attributes?[.creationDate] as? Date),
            modified: values?.contentModificationDate ?? fallbackModified ?? (attributes?[.modificationDate] as? Date),
            permissions: permissions,
            defaultApplication: defaultApplication,
            imageDimensions: imageDimensions
        )
    }

    private static func readMultiple(_ entries: [FileEntry]) -> ItemProperties {
        var totalSize: Int64 = 0
        var hasFileSize = false
        for entry in entries where !entry.isFolder {
            if let size = entry.size {
                totalSize += Int64(size)
                hasFileSize = true
            } else if let size = try? entry.url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                totalSize += Int64(size)
                hasFileSize = true
            }
        }
        let parents = Set(entries.map(\.containingFolder))
        let commonParent = parents.count == 1 ? parents.first?.path : nil
        let kinds = Set(entries.map(\.kind))
        let kind = kinds.count == 1 ? (kinds.first ?? "Multiple Types") : "Multiple Types"
        return ItemProperties(
            name: "\(entries.count.formatted()) items selected",
            kind: kind,
            fullPath: commonParent,
            location: commonParent ?? "Multiple Locations",
            size: hasFileSize ? totalSize : nil,
            folderItemCount: nil,
            selectionCount: entries.count,
            created: nil,
            modified: nil,
            permissions: nil,
            defaultApplication: nil,
            imageDimensions: nil
        )
    }

    private static func isImageFile(_ url: URL) -> Bool {
        guard !url.pathExtension.isEmpty,
              let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image)
    }

    private static func readImageDimensions(at url: URL) -> PixelDimensions? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else { return nil }
        if let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue,
           (5...8).contains(orientation) {
            return PixelDimensions(width: height, height: width)
        }
        return PixelDimensions(width: width, height: height)
    }
}

struct DetailsPaneRequest: Equatable, Hashable, Sendable {
    let tabID: BrowserSession.ID
    let itemScope: UUID
    let directory: URL?
    let subject: DetailsPaneSubject
    var revision: Int = 0
}

@MainActor
@Observable
final class ItemPropertiesLoader {
    typealias LoadProperties = @Sendable (DetailsPaneSubject) async -> ItemProperties

    private let loadProperties: LoadProperties
    @ObservationIgnored private var task: Task<Void, Never>?
    private(set) var currentRequest: DetailsPaneRequest?
    private(set) var properties: ItemProperties?
    private(set) var isLoading = false

    init(
        initialRequest: DetailsPaneRequest? = nil,
        initialProperties: ItemProperties? = nil,
        loadProperties: @escaping LoadProperties = ItemProperties.load
    ) {
        self.loadProperties = loadProperties
        if let initialRequest, let initialProperties {
            currentRequest = initialRequest
            properties = initialProperties
        }
    }

    @discardableResult
    func update(for request: DetailsPaneRequest?) -> Task<Void, Never>? {
        guard request != currentRequest else { return task }
        task?.cancel()
        task = nil
        currentRequest = request
        guard let request else {
            properties = nil
            isLoading = false
            return nil
        }
        properties = nil
        isLoading = true
        let load = loadProperties
        let pending = Task { [weak self] in
            let loaded = await load(request.subject)
            guard let self, !Task.isCancelled, self.currentRequest == request else { return }
            self.properties = loaded
            self.isLoading = false
            self.task = nil
        }
        task = pending
        return pending
    }

    func cancel() {
        task?.cancel()
        task = nil
        currentRequest = nil
        properties = nil
        isLoading = false
    }
}

struct DetailsPane: View {
    let session: BrowserSession
    let width: CGFloat
    let onShare: (URL) -> Void
    let onProperties: (DetailsPaneSubject, ItemProperties?) -> Void

    @State private var loader = ItemPropertiesLoader()

    private var subject: DetailsPaneSubject? {
        DetailsPaneSubject(directory: session.directory, listing: session.listing)
    }

    private var request: DetailsPaneRequest? {
        guard let subject else { return nil }
        let revision: Int
        if case .folder = subject, session.search == nil {
            revision = session.rows.count
        } else {
            revision = 0
        }
        return DetailsPaneRequest(
            tabID: session.id,
            itemScope: session.itemScope,
            directory: session.directory,
            subject: subject,
            revision: revision
        )
    }

    private var previewSize: CGFloat {
        width < 235 ? 96 : 128
    }

    var body: some View {
        ScrollView {
            if let subject {
                VStack(alignment: .leading, spacing: 14) {
                    previewHeader(for: subject)
                    quickActions(for: subject)
                    Divider()
                    detailsSection(for: subject)
                    Divider()
                    propertiesButton(for: subject)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("No item selected")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 200)
                .padding(14)
            }
        }
        .background(BrowserChrome.pane)
        .onChange(of: request, initial: true) { _, next in
            loader.update(for: next)
        }
        .onDisappear {
            loader.cancel()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Details pane")
        .accessibilityIdentifier("details-pane")
    }

    private func previewHeader(for subject: DetailsPaneSubject) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.primary.opacity(0.04))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6))
                    }
                previewVisual(for: subject)
                    .padding(12)
            }
            .frame(maxWidth: .infinity)
            .frame(height: previewSize + 28)

            Text(loader.properties?.name ?? subject.fallbackTitle)
                .font(.headline)
                .lineLimit(2)
                .truncationMode(.middle)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("details-pane-title")
        }
    }

    @ViewBuilder
    private func previewVisual(for subject: DetailsPaneSubject) -> some View {
        if let entry = subject.previewEntry {
            FileEntryIcon(entry: entry, size: previewSize, showsPreview: !entry.isFolder)
                .accessibilityHidden(true)
        } else {
            Image(systemName: subject.allFolders ? "folder.fill" : "doc.on.doc.fill")
                .font(.system(size: previewSize * 0.48, weight: .regular))
                .foregroundStyle(BrowserChrome.icon)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func quickActions(for subject: DetailsPaneSubject) -> some View {
        if let url = subject.shareableURL {
            HStack(spacing: 8) {
                Button {
                    onShare(url)
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("details-pane-share")
            }
        }
    }

    private func detailsSection(for subject: DetailsPaneSubject) -> some View {
        let properties = loader.properties
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Details")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if loader.isLoading {
                    ProgressView()
                        .controlSize(.mini)
                        .accessibilityHidden(true)
                }
            }
            switch subject {
            case let .folder(url):
                metadataRow("Type", value: properties?.kind ?? "Folder", identifier: "details-pane-kind")
                if let count = properties?.folderItemCount {
                    metadataRow("Items", value: ItemProperties.itemCountLabel(count), identifier: "details-pane-items")
                }
                metadataRow("Location", value: properties?.location ?? (url.path == "/" ? "/" : url.deletingLastPathComponent().path), identifier: "details-pane-location")
                if let modified = properties?.modified {
                    metadataRow("Date modified", value: Self.shortDate(modified), identifier: "details-pane-modified")
                }
                if let created = properties?.created {
                    metadataRow("Date created", value: Self.shortDate(created), identifier: "details-pane-created")
                }
            case let .single(entry):
                metadataRow("Type", value: properties?.kind ?? entry.kind, identifier: "details-pane-kind")
                if entry.isFolder {
                    if let count = properties?.folderItemCount {
                        metadataRow("Items", value: ItemProperties.itemCountLabel(count), identifier: "details-pane-items")
                    }
                } else if let size = properties?.size ?? entry.size.map(Int64.init) {
                    metadataRow("Size", value: size.formatted(.byteCount(style: .file)), identifier: "details-pane-size")
                }
                if let dimensions = properties?.imageDimensions {
                    metadataRow("Dimensions", value: dimensions.label, identifier: "details-pane-dimensions")
                }
                metadataRow("Location", value: properties?.location ?? entry.containingFolder.path, identifier: "details-pane-location")
                if let modified = properties?.modified ?? entry.modified {
                    metadataRow("Date modified", value: Self.shortDate(modified), identifier: "details-pane-modified")
                }
                if let created = properties?.created {
                    metadataRow("Date created", value: Self.shortDate(created), identifier: "details-pane-created")
                }
            case let .multiple(entries):
                metadataRow("Selected", value: "\(entries.count.formatted()) items", identifier: "details-pane-selection-count")
                if let size = properties?.size {
                    metadataRow("Total size", value: size.formatted(.byteCount(style: .file)), identifier: "details-pane-size")
                }
                if let kind = properties?.kind {
                    metadataRow("Type", value: kind, identifier: "details-pane-kind")
                }
                if let location = properties?.location {
                    metadataRow("Location", value: location, identifier: "details-pane-location")
                }
            }
        }
    }

    private func propertiesButton(for subject: DetailsPaneSubject) -> some View {
        Button {
            onProperties(subject, loader.properties)
        } label: {
            Label("Properties", systemImage: "info.circle")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityIdentifier("details-pane-properties")
    }

    private func metadataRow(_ label: String, value: String, identifier: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(minWidth: 78, alignment: .leading)
            Spacer(minLength: 4)
            Text(value)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .truncationMode(.middle)
                .help(value)
                .accessibilityIdentifier(identifier)
        }
        .font(.callout)
    }

    private static func shortDate(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened))
    }
}

struct PropertiesSheet: View {
    let subject: DetailsPaneSubject
    let request: DetailsPaneRequest
    let initialProperties: ItemProperties?
    let dismiss: () -> Void

    @State private var loader: ItemPropertiesLoader

    init(
        subject: DetailsPaneSubject,
        request: DetailsPaneRequest,
        initialProperties: ItemProperties?,
        dismiss: @escaping () -> Void
    ) {
        self.subject = subject
        self.request = request
        self.initialProperties = initialProperties
        self.dismiss = dismiss
        _loader = State(initialValue: ItemPropertiesLoader(initialRequest: request, initialProperties: initialProperties))
    }

    var body: some View {
        let properties = loader.properties
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                headerIcon
                VStack(alignment: .leading, spacing: 2) {
                    Text(properties?.name ?? subject.fallbackTitle)
                        .font(.title3.weight(.semibold))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .accessibilityIdentifier("properties-name")
                    if let kind = properties?.kind {
                        Text(kind)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("properties-kind")
                    }
                }
                Spacer(minLength: 0)
                if loader.isLoading {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            Divider()

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 8) {
                if let properties {
                    if let count = properties.selectionCount {
                        propertyRow("Selected", value: "\(count.formatted()) items", identifier: "properties-selected")
                    }
                    propertyRow("Kind", value: properties.kind, identifier: "properties-kind-row")
                    if let fullPath = properties.fullPath {
                        propertyRow(properties.selectionCount == nil ? "Full Path" : "Location", value: fullPath, selectable: true, identifier: "properties-path")
                    } else {
                        propertyRow("Location", value: properties.location, identifier: "properties-path")
                    }
                    if let size = properties.size {
                        propertyRow("Size", value: Self.detailedSize(size), identifier: "properties-size")
                    }
                    if let count = properties.folderItemCount {
                        propertyRow("Items", value: ItemProperties.itemCountLabel(count), identifier: "properties-items")
                    }
                    if let dimensions = properties.imageDimensions {
                        propertyRow("Dimensions", value: "\(dimensions.label) pixels", identifier: "properties-dimensions")
                    }
                    if let created = properties.created {
                        propertyRow("Created", value: Self.fullDate(created), identifier: "properties-created")
                    }
                    if let modified = properties.modified {
                        propertyRow("Modified", value: Self.fullDate(modified), identifier: "properties-modified")
                    }
                    if let permissions = properties.permissions {
                        propertyRow("Permissions", value: permissions, identifier: "properties-permissions")
                    }
                    if let defaultApplication = properties.defaultApplication {
                        propertyRow("Default App", value: defaultApplication, identifier: "properties-default-app")
                    }
                }
            }
            .font(.callout)

            Divider()

            HStack {
                Spacer()
                Button("Done", action: dismiss)
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("properties-done")
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            if loader.properties == nil {
                loader.update(for: request)
            }
        }
        .onDisappear {
            loader.cancel()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Properties")
        .accessibilityIdentifier("properties-sheet")
    }

    @ViewBuilder
    private var headerIcon: some View {
        if let entry = subject.previewEntry {
            FileEntryIcon(entry: entry, size: 48, showsPreview: !entry.isFolder)
                .accessibilityHidden(true)
        } else {
            Image(systemName: subject.allFolders ? "folder.fill" : "doc.on.doc.fill")
                .font(.system(size: 36))
                .foregroundStyle(BrowserChrome.icon)
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)
        }
    }

    private func propertyRow(_ label: String, value: String, selectable: Bool = false, identifier: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            if selectable {
                Text(value)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(identifier)
            } else {
                Text(value)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(identifier)
            }
        }
    }

    private static func detailedSize(_ size: Int64) -> String {
        let formatted = size.formatted(.byteCount(style: .file))
        guard size > 0 else { return formatted }
        let unit = size == 1 ? "byte" : "bytes"
        return "\(formatted) (\(size.formatted()) \(unit))"
    }

    private static func fullDate(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .long, time: .shortened))
    }
}
