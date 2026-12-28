import AppKit
import Darwin
import ImageIO
import Observation
import SwiftUI
import UniformTypeIdentifiers

enum DetailsPaneSubject: Equatable, Hashable, Sendable {
    case folder(URL)
    case single(FileEntry)
    case multiple([FileEntry])

    init?(directory: URL?, targets: CommandTargets) {
        let entries = targets.entries
        switch entries.count {
        case 0:
            guard let directory else { return nil }
            self = .folder(directory)
        case 1:
            self = .single(entries[0])
        default:
            self = .multiple(entries)
        }
    }

    var shareableURLs: [URL] {
        let entries: [FileEntry] = switch self {
        case .folder: []
        case let .single(entry): [entry]
        case let .multiple(entries): entries
        }
        return CommandTargets(entries: entries).shareableURLs
    }

    var fallbackTitle: String {
        switch self {
        case let .folder(url):
            ItemProperties.folderDisplayName(for: url)
        case let .single(entry):
            entry.name
        case let .multiple(entries):
            ItemProperties.selectionSummary(count: entries.count)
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

    func hasSameIdentity(as other: DetailsPaneSubject) -> Bool {
        switch (self, other) {
        case let (.folder(lhs), .folder(rhs)):
            lhs == rhs
        case let (.single(lhs), .single(rhs)):
            lhs.url == rhs.url && lhs.isFolder == rhs.isFolder
        case let (.multiple(lhs), .multiple(rhs)):
            lhs.count == rhs.count && Set(lhs.lazy.map(\.url)) == Set(rhs.lazy.map(\.url))
        default:
            false
        }
    }

    func reusableSheetProperties(from cached: ItemProperties?) -> ItemProperties? {
        switch self {
        case .folder, .multiple:
            nil
        case let .single(entry):
            entry.isFolder ? nil : cached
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
        await load(for: subject, includeCurrentFolderCount: true)
    }

    static func load(for subject: DetailsPaneSubject, includeCurrentFolderCount: Bool) async -> ItemProperties {
        await withTaskGroup(of: ItemProperties.self) { group in
            group.addTask(priority: .userInitiated) {
                read(for: subject, includeCurrentFolderCount: includeCurrentFolderCount)
            }
            return await group.next() ?? read(for: subject, includeCurrentFolderCount: includeCurrentFolderCount)
        }
    }

    static func folderDisplayName(for url: URL) -> String {
        if url.path == "/" { return "/" }
        let name = url.lastPathComponent
        return name.isEmpty ? url.path : name
    }

    static func parentPath(for url: URL) -> String {
        url.path == "/" ? "/" : url.deletingLastPathComponent().path
    }

    static func itemCountLabel(_ count: Int) -> String {
        if count == 0 { return "No visible items" }
        return count == 1 ? "1 item" : "\(count.formatted()) items"
    }

    static func selectionCountLabel(_ count: Int) -> String {
        "\(count.formatted()) items"
    }

    static func selectionSummary(count: Int) -> String {
        "\(selectionCountLabel(count)) selected"
    }

    static func byteCountLabel(_ size: Int64) -> String {
        size.formatted(.byteCount(style: .file))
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

    private static func read(for subject: DetailsPaneSubject, includeCurrentFolderCount: Bool) -> ItemProperties {
        switch subject {
        case let .folder(url):
            readSingle(
                url: url,
                name: folderDisplayName(for: url),
                kind: "Folder",
                isFolder: true,
                includeFolderItemCount: includeCurrentFolderCount,
                fallbackSize: nil,
                fallbackModified: nil
            )
        case let .single(entry):
            readSingle(
                url: entry.url,
                name: entry.name,
                kind: entry.kind,
                isFolder: entry.isFolder,
                includeFolderItemCount: true,
                fallbackSize: entry.size,
                fallbackModified: entry.modified
            )
        case let .multiple(entries):
            readMultiple(entries)
        }
    }

    private static func readSingle(
        url: URL,
        name: String,
        kind: String,
        isFolder: Bool,
        includeFolderItemCount: Bool,
        fallbackSize: Int?,
        fallbackModified: Date?
    ) -> ItemProperties {
        var freshURL = url
        freshURL.removeAllCachedResourceValues()
        let values = try? freshURL.resourceValues(forKeys: metadataKeys)
        let isDirectory = isFolder || (values?.isDirectory == true && values?.isSymbolicLink != true && values?.isPackage != true)
        let isRegularFile = values?.isRegularFile == true && values?.isSymbolicLink != true
        let location = parentPath(for: url)
        let size: Int64? = isDirectory ? nil : (values?.fileSize ?? fallbackSize).map(Int64.init)
        let folderItemCount: Int?
        if isDirectory, includeFolderItemCount, !Task.isCancelled {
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
            defaultApplication = NSWorkspace.shared.urlForApplication(toOpen: url)?.applicationDisplayName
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

    private enum InspectedKind {
        case regularFile(Int64)
        case directory
        case other
    }

    private static func readMultiple(_ entries: [FileEntry]) -> ItemProperties {
        let totalSize = combinedSize(for: entries)
        let parents = Set(entries.map(\.containingFolder))
        let commonParent = parents.count == 1 ? parents.first?.path : nil
        let kinds = Set(entries.map(\.kind))
        let kind = kinds.count == 1 ? (kinds.first ?? "Multiple Types") : "Multiple Types"
        return ItemProperties(
            name: selectionSummary(count: entries.count),
            kind: kind,
            fullPath: commonParent,
            location: commonParent ?? "Multiple Locations",
            size: totalSize,
            folderItemCount: nil,
            selectionCount: entries.count,
            created: nil,
            modified: nil,
            permissions: nil,
            defaultApplication: nil,
            imageDimensions: nil
        )
    }

    private static func combinedSize(for entries: [FileEntry]) -> Int64? {
        guard !entries.isEmpty, !Task.isCancelled else { return nil }
        var items: [(url: URL, kind: InspectedKind)] = []
        items.reserveCapacity(entries.count)
        var directoryPaths: Set<String> = []
        var regularTotal: Int64 = 0
        var hasCountedRegularFile = false
        var hasOther = false
        var regularOverflow = false

        for entry in entries {
            guard !Task.isCancelled else { return nil }
            var info = stat()
            let statResult: Int32 = entry.url.withUnsafeFileSystemRepresentation { path in
                guard let path else { return -1 }
                return lstat(path, &info)
            }
            guard statResult == 0 else { return nil }

            switch info.st_mode & S_IFMT {
            case S_IFLNK:
                continue
            case S_IFDIR:
                directoryPaths.insert(normalizedPath(for: entry.url))
                items.append((entry.url, .directory))
            case S_IFREG:
                let fileSize = Int64(info.st_size)
                if directoryPaths.isEmpty, !regularOverflow {
                    let (sum, overflow) = regularTotal.addingReportingOverflow(fileSize)
                    if overflow {
                        regularOverflow = true
                    } else {
                        regularTotal = sum
                        hasCountedRegularFile = true
                    }
                }
                items.append((entry.url, .regularFile(fileSize)))
            default:
                hasOther = true
                items.append((entry.url, .other))
            }
        }

        if directoryPaths.isEmpty {
            return !hasOther && !regularOverflow && hasCountedRegularFile && !Task.isCancelled ? regularTotal : nil
        }

        var ancestorCache: [String: Bool] = [:]
        var total: Int64 = 0
        var hasCountedItem = false
        for item in items {
            guard !Task.isCancelled else { return nil }
            let path = normalizedPath(for: item.url)
            if hasAncestor(ofPath: path, in: directoryPaths, cache: &ancestorCache) {
                continue
            }
            switch item.kind {
            case .directory:
                guard let folderSize = FileOperations.regularFileSize(
                    in: item.url,
                    skipNonRegularFiles: true,
                    isCancelled: { Task.isCancelled }
                ) else {
                    return nil
                }
                let (sum, overflow) = total.addingReportingOverflow(folderSize)
                if overflow { return nil }
                total = sum
                hasCountedItem = true
            case let .regularFile(fileSize):
                let (sum, overflow) = total.addingReportingOverflow(fileSize)
                if overflow { return nil }
                total = sum
                hasCountedItem = true
            case .other:
                return nil
            }
        }
        return hasCountedItem && !Task.isCancelled ? total : nil
    }

    private static func normalizedPath(for url: URL) -> String {
        let raw = url.path
        let path: String
        if raw.hasPrefix("/"),
           !raw.contains("//"),
           !raw.contains("/./"),
           !raw.contains("/../"),
           !raw.hasSuffix("/."),
           !raw.hasSuffix("/..") {
            path = raw
        } else {
            path = url.standardizedFileURL.path
        }
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    private static func hasAncestor(
        ofPath path: String,
        in directoryPaths: Set<String>,
        cache: inout [String: Bool]
    ) -> Bool {
        guard path != "/" else { return false }
        return isOrHasAncestor(parentDirectoryPath(of: path), in: directoryPaths, cache: &cache)
    }

    private static func isOrHasAncestor(
        _ path: String,
        in directoryPaths: Set<String>,
        cache: inout [String: Bool]
    ) -> Bool {
        if let cached = cache[path] { return cached }
        let matched = directoryPaths.contains(path)
            || (path != "/" && isOrHasAncestor(parentDirectoryPath(of: path), in: directoryPaths, cache: &cache))
        cache[path] = matched
        return matched
    }

    private static func parentDirectoryPath(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/"), slash != path.startIndex else { return "/" }
        return String(path[..<slash])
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
    let metadataGeneration: Int
    let directory: URL?
    let subject: DetailsPaneSubject

    init(
        tabID: BrowserSession.ID,
        itemScope: UUID,
        metadataGeneration: Int = 0,
        directory: URL?,
        subject: DetailsPaneSubject
    ) {
        self.tabID = tabID
        self.itemScope = itemScope
        self.metadataGeneration = metadataGeneration
        self.directory = directory
        self.subject = subject
    }

    @MainActor
    init(session: BrowserSession, subject: DetailsPaneSubject) {
        self.init(
            tabID: session.id,
            itemScope: session.itemScope,
            metadataGeneration: session.metadataGeneration(for: subject),
            directory: session.directory,
            subject: subject
        )
    }

    func hasSameSubject(as other: DetailsPaneRequest) -> Bool {
        tabID == other.tabID
            && itemScope == other.itemScope
            && directory == other.directory
            && subject.hasSameIdentity(as: other.subject)
    }
}

@MainActor
@Observable
final class ItemPropertiesLoader {
    typealias LoadProperties = @Sendable (DetailsPaneSubject) async -> ItemProperties

    private let loadProperties: LoadProperties
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var propertiesRequest: DetailsPaneRequest?
    private(set) var currentRequest: DetailsPaneRequest?
    private(set) var properties: ItemProperties?
    private(set) var isLoading = false

    init(
        initialRequest: DetailsPaneRequest? = nil,
        initialProperties: ItemProperties? = nil,
        revalidateOnUpdate: Bool = false,
        loadProperties: @escaping LoadProperties = ItemProperties.load
    ) {
        self.loadProperties = loadProperties
        if let initialRequest, let initialProperties {
            propertiesRequest = initialRequest
            properties = initialProperties
            if !revalidateOnUpdate {
                currentRequest = initialRequest
            }
        }
    }

    static func forPropertiesSheet(
        request: DetailsPaneRequest,
        cachedProperties: ItemProperties?,
        loadProperties: @escaping LoadProperties = ItemProperties.load
    ) -> ItemPropertiesLoader {
        ItemPropertiesLoader(
            initialRequest: request,
            initialProperties: request.subject.reusableSheetProperties(from: cachedProperties),
            revalidateOnUpdate: true,
            loadProperties: loadProperties
        )
    }

    @discardableResult
    func update(for request: DetailsPaneRequest?) -> Task<Void, Never>? {
        guard request != currentRequest else { return task }
        task?.cancel()
        task = nil
        currentRequest = request
        guard let request else {
            propertiesRequest = nil
            properties = nil
            isLoading = false
            return nil
        }
        if propertiesRequest?.hasSameSubject(as: request) != true {
            propertiesRequest = nil
            properties = nil
        }
        isLoading = true
        let load = loadProperties
        let pending = Task { [weak self] in
            let loaded = await load(request.subject)
            guard let self, !Task.isCancelled, self.currentRequest == request else { return }
            self.propertiesRequest = request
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
        propertiesRequest = nil
        properties = nil
        isLoading = false
    }
}

struct DetailsPane: View {
    let session: BrowserSession
    let width: CGFloat
    let canPerform: (ExplorerAction) -> Bool
    let onShare: ([URL]) -> Void
    let onProperties: (DetailsPaneSubject, ItemProperties?) -> Void

    @State private var loader = ItemPropertiesLoader { subject in
        await ItemProperties.load(for: subject, includeCurrentFolderCount: false)
    }

    private var previewSize: CGFloat {
        width < 235 ? 96 : 128
    }

    var body: some View {
        let subject = session.isUnavailable ? nil : DetailsPaneSubject(directory: session.directory, targets: session.commandTargets)
        let request = subject.map { DetailsPaneRequest(session: session, subject: $0) }
        return ScrollView {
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
                DetailsSubjectIcon(subject: subject, size: previewSize, fallbackSymbolSize: previewSize * 0.48)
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
    private func quickActions(for subject: DetailsPaneSubject) -> some View {
        let shareableURLs = subject.shareableURLs
        if !shareableURLs.isEmpty {
            let enabled = canPerform(.share)
            HStack(spacing: 8) {
                Button {
                    guard canPerform(.share) else { return }
                    onShare(shareableURLs)
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!enabled)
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
                if let count = session.snapshot?.rows.count ?? properties?.folderItemCount {
                    metadataRow("Items", value: ItemProperties.itemCountLabel(count), identifier: "details-pane-items")
                }
                metadataRow("Location", value: properties?.location ?? ItemProperties.parentPath(for: url), identifier: "details-pane-location")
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
                    metadataRow("Size", value: ItemProperties.byteCountLabel(size), identifier: "details-pane-size")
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
                metadataRow("Selected", value: ItemProperties.selectionCountLabel(entries.count), identifier: "details-pane-selection-count")
                if let size = properties?.size {
                    metadataRow("Total size", value: ItemProperties.byteCountLabel(size), identifier: "details-pane-size")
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
        let enabled = canPerform(.properties)
        return Button {
            guard canPerform(.properties) else { return }
            let cached = !loader.isLoading && loader.currentRequest?.subject == subject ? loader.properties : nil
            onProperties(subject, subject.reusableSheetProperties(from: cached))
        } label: {
            Label("Properties", systemImage: "info.circle")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(!enabled)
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
    static let sheetWidth: CGFloat = 440
    static let defaultMaxHeight: CGFloat = 480
    static let minimumMaxHeight: CGFloat = 260

    let request: DetailsPaneRequest
    let maxHeight: CGFloat
    let dismiss: () -> Void

    @State private var loader: ItemPropertiesLoader

    private var subject: DetailsPaneSubject { request.subject }

    init(
        request: DetailsPaneRequest,
        initialProperties: ItemProperties?,
        maxHeight: CGFloat = PropertiesSheet.defaultMaxHeight,
        loadProperties: @escaping ItemPropertiesLoader.LoadProperties = ItemProperties.load,
        dismiss: @escaping () -> Void
    ) {
        self.request = request
        self.maxHeight = maxHeight
        self.dismiss = dismiss
        _loader = State(initialValue: ItemPropertiesLoader.forPropertiesSheet(
            request: request,
            cachedProperties: initialProperties,
            loadProperties: loadProperties
        ))
    }

    static func clampedMaxHeight(for availableHeight: CGFloat) -> CGFloat {
        guard availableHeight > 0 else { return defaultMaxHeight }
        return min(defaultMaxHeight, max(minimumMaxHeight, availableHeight))
    }

    var body: some View {
        let properties = loader.properties
        BoundedHeightLayout(maxHeight: maxHeight) {
            VStack(alignment: .leading, spacing: 0) {
                header(properties: properties)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
                    .padding(.top, 20)
                    .padding(.bottom, 14)

                Divider()
                    .padding(.horizontal, 20)

                metadataArea(properties: properties)

                Divider()
                    .padding(.horizontal, 20)

                footer
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
                    .padding(.top, 14)
                    .padding(.bottom, 20)
            }
        }
        .frame(width: Self.sheetWidth)
        .onAppear {
            loader.update(for: request)
        }
        .onDisappear {
            loader.cancel()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Properties")
        .accessibilityIdentifier("properties-sheet")
    }

    private func header(properties: ItemProperties?) -> some View {
        HStack(spacing: 12) {
            DetailsSubjectIcon(subject: subject, size: 48, fallbackSymbolSize: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(properties?.name ?? subject.fallbackTitle)
                    .font(.title3.weight(.semibold))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("properties-name")
                if let kind = properties?.kind {
                    Text(kind)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("properties-kind")
                }
            }
            Spacer(minLength: 0)
            if loader.isLoading {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    private func metadataArea(properties: ItemProperties?) -> some View {
        ViewThatFits(in: .vertical) {
            metadataGrid(properties: properties)
            ScrollView(.vertical) {
                metadataGrid(properties: properties)
            }
        }
    }

    private func metadataGrid(properties: ItemProperties?) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 8) {
            if let properties {
                if let count = properties.selectionCount {
                    propertyRow("Selected", value: ItemProperties.selectionCountLabel(count), identifier: "properties-selected")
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button("Done", action: dismiss)
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("properties-done")
        }
    }

    private func propertyRow(_ label: String, value: String, selectable: Bool = false, identifier: String) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: true, vertical: false)
                .gridColumnAlignment(.trailing)
            Group {
                if selectable {
                    Text(value).textSelection(.enabled)
                } else {
                    Text(value)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier(identifier)
        }
    }

    private static func detailedSize(_ size: Int64) -> String {
        let formatted = ItemProperties.byteCountLabel(size)
        guard size > 0 else { return formatted }
        let unit = size == 1 ? "byte" : "bytes"
        return "\(formatted) (\(size.formatted()) \(unit))"
    }

    private static func fullDate(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .long, time: .shortened))
    }
}

private struct DetailsSubjectIcon: View {
    let subject: DetailsPaneSubject
    let size: CGFloat
    let fallbackSymbolSize: CGFloat

    var body: some View {
        if let entry = subject.previewEntry {
            FileEntryIcon(entry: entry, size: size, showsPreview: !entry.isFolder)
                .accessibilityHidden(true)
        } else {
            Image(systemName: subject.allFolders ? "folder.fill" : "doc.on.doc.fill")
                .font(.system(size: fallbackSymbolSize, weight: .regular))
                .foregroundStyle(BrowserChrome.icon)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

private struct BoundedHeightLayout: Layout {
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let heightCap = proposal.height.map { min($0, maxHeight) } ?? maxHeight
        let ideal = subview.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        if ideal.height <= heightCap {
            return ideal
        }
        let bounded = subview.sizeThatFits(ProposedViewSize(width: proposal.width, height: heightCap))
        return CGSize(width: bounded.width, height: min(bounded.height, maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        subview.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}
