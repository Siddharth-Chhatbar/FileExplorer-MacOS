import AppKit
import Foundation
import Testing
@testable import FileExplorer

@MainActor
struct DetailsPaneTests {
    @Test func subjectDerivationCoversEmptySingleAndMultipleSelections() async throws {
        try await withTempFolder { root in
            let subfolder = root.appending(path: "Subfolder", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: false)
            try Data("hello".utf8).write(to: root.appending(path: "alpha.txt"))
            try Data("world!".utf8).write(to: root.appending(path: "beta.txt"))

            let rows = try await DirectoryReader.read(root).sorted(using: EntrySort())
            var listing = FileListing(rows: rows)
            let folderEntry = try #require(rows.first { $0.name == "Subfolder" })
            let alphaEntry = try #require(rows.first { $0.name == "alpha.txt" })
            let betaEntry = try #require(rows.first { $0.name == "beta.txt" })

            #expect(DetailsPaneSubject(directory: root, targets: CommandTargets(listing: listing)) == .single(folderEntry))

            listing.select([])
            #expect(DetailsPaneSubject(directory: root, targets: CommandTargets(listing: listing)) == .folder(root))
            #expect(DetailsPaneSubject(directory: nil, targets: CommandTargets(listing: listing)) == nil)

            listing.select([alphaEntry.url])
            #expect(DetailsPaneSubject(directory: root, targets: CommandTargets(listing: listing)) == .single(alphaEntry))

            listing.select([alphaEntry.url, betaEntry.url])
            #expect(DetailsPaneSubject(directory: root, targets: CommandTargets(listing: listing)) == .multiple([alphaEntry, betaEntry]))

            listing.select([root.appending(path: "missing.txt")])
            #expect(DetailsPaneSubject(directory: root, targets: CommandTargets(listing: listing)) == .folder(root))

            #expect(DetailsPaneSubject(directory: root, targets: CommandTargets(entries: [])) == .folder(root))
            #expect(DetailsPaneSubject(directory: nil, targets: CommandTargets(entries: [])) == nil)
            #expect(DetailsPaneSubject(directory: root, targets: CommandTargets(entries: [alphaEntry])) == .single(alphaEntry))
            #expect(DetailsPaneSubject(directory: root, targets: CommandTargets(entries: [alphaEntry, betaEntry])) == .multiple([alphaEntry, betaEntry]))
        }
    }

    @Test func itemPropertiesLoadsFileSizePermissionsDefaultAppImageDimensionsAndFolderItemCount() async throws {
        try await withTempFolder { root in
            let imageURL = root.appending(path: "sample.png")
            try writePNG(width: 120, height: 80, to: imageURL)

            let textURL = root.appending(path: "notes.txt")
            let payload = Data(repeating: 65, count: 42)
            try payload.write(to: textURL)
            try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: textURL.path)

            let subfolder = root.appending(path: "Docs", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: false)
            try Data("one".utf8).write(to: subfolder.appending(path: "a.txt"))
            try Data("two".utf8).write(to: subfolder.appending(path: "b.txt"))
            try Data("hidden".utf8).write(to: subfolder.appending(path: ".hidden"))

            let rows = try await DirectoryReader.read(root)
            let imageEntry = try #require(rows.first { $0.name == "sample.png" })
            let textEntry = try #require(rows.first { $0.name == "notes.txt" })
            let folderEntry = try #require(rows.first { $0.name == "Docs" })

            let imageProperties = await ItemProperties.load(for: .single(imageEntry))
            #expect(imageProperties.name == "sample.png")
            #expect(imageProperties.fullPath == imageEntry.url.path)
            #expect(imageProperties.location == imageEntry.containingFolder.path)
            #expect((imageProperties.size ?? 0) > 0)
            #expect(imageProperties.folderItemCount == nil)
            #expect(imageProperties.selectionCount == nil)
            #expect(imageProperties.created != nil)
            #expect(imageProperties.modified != nil)
            #expect(imageProperties.permissions != nil)
            #expect(imageProperties.defaultApplication != nil)
            #expect(imageProperties.imageDimensions == ItemProperties.PixelDimensions(width: 120, height: 80))

            let textProperties = await ItemProperties.load(for: .single(textEntry))
            #expect(textProperties.name == "notes.txt")
            #expect(textProperties.size == 42)
            #expect(textProperties.permissions == "rw-r----- (640)")
            #expect(textProperties.imageDimensions == nil)
            #expect(textProperties.defaultApplication != nil)

            let folderProperties = await ItemProperties.load(for: .single(folderEntry))
            #expect(folderProperties.name == "Docs")
            #expect(folderProperties.kind == "Folder")
            #expect(folderProperties.fullPath == folderEntry.url.path)
            #expect(folderProperties.size == nil)
            #expect(folderProperties.folderItemCount == 2)
            #expect(folderProperties.defaultApplication == nil)
            #expect(folderProperties.imageDimensions == nil)

            let currentFolderProperties = await ItemProperties.load(for: .folder(subfolder))
            #expect(currentFolderProperties.folderItemCount == 2)
            #expect(currentFolderProperties.kind == "Folder")
            #expect(currentFolderProperties.fullPath == subfolder.path)
        }
    }

    @Test func itemPropertiesSummarizesMultipleSelectionCountsCombinedSizeAndLocations() async throws {
        try await withTempFolder { root in
            let firstFolder = root.appending(path: "First", directoryHint: .isDirectory)
            let secondFolder = root.appending(path: "Second", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: firstFolder, withIntermediateDirectories: false)
            try FileManager.default.createDirectory(at: secondFolder, withIntermediateDirectories: false)
            try Data(count: 150).write(to: firstFolder.appending(path: "a.txt"))
            try Data(count: 250).write(to: firstFolder.appending(path: "b.txt"))
            try Data(count: 100).write(to: secondFolder.appending(path: "c.txt"))

            let firstRows = try await DirectoryReader.read(firstFolder)
            let secondRows = try await DirectoryReader.read(secondFolder)
            let expectedParent = try #require(firstRows.first?.containingFolder.path)
            let sameFolderSummary = await ItemProperties.load(for: .multiple(firstRows))
            #expect(sameFolderSummary.selectionCount == 2)
            #expect(sameFolderSummary.size == 400)
            #expect(sameFolderSummary.fullPath == expectedParent)
            #expect(sameFolderSummary.location == expectedParent)

            let mixedSummary = await ItemProperties.load(for: .multiple(firstRows + secondRows))
            #expect(mixedSummary.selectionCount == 3)
            #expect(mixedSummary.size == 500)
            #expect(mixedSummary.fullPath == nil)
            #expect(mixedSummary.location == "Multiple Locations")
        }
    }

    @Test func itemPropertiesLoaderDropsStaleResultsOnSelectionNavigationTabSwitchAndCancel() async {
        let firstGate = PropertiesLoadGate()
        let secondGate = PropertiesLoadGate()
        let root = URL(filePath: "/tmp/details-pane-stale", directoryHint: .isDirectory)
        let firstEntry = FileEntry(url: root.appending(path: "first.txt"), name: "first.txt", isFolder: false, isRegularFile: true, kind: "Plain Text", size: 10, modified: nil)
        let secondEntry = FileEntry(url: root.appending(path: "second.txt"), name: "second.txt", isFolder: false, isRegularFile: true, kind: "Plain Text", size: 20, modified: nil)
        let firstProperties = stubProperties(name: "first.txt", size: 10)
        let secondProperties = stubProperties(name: "second.txt", size: 20)

        let loader = ItemPropertiesLoader { subject in
            switch subject {
            case .single(let entry) where entry.name == "first.txt":
                await firstGate.hold(firstProperties)
            case .single(let entry) where entry.name == "second.txt":
                await secondGate.hold(secondProperties)
            default:
                stubProperties(name: subject.fallbackTitle, size: nil)
            }
        }

        let tabA = BrowserSession()
        let tabB = BrowserSession()
        defer {
            tabA.close()
            tabB.close()
        }
        let scopeA = UUID()
        let scopeB = UUID()

        let firstRequest = DetailsPaneRequest(tabID: tabA.id, itemScope: scopeA, directory: root, subject: .single(firstEntry))
        let secondRequest = DetailsPaneRequest(tabID: tabA.id, itemScope: scopeA, directory: root, subject: .single(secondEntry))

        let firstTask = loader.update(for: firstRequest)
        await firstGate.waitUntilStarted()
        let secondTask = loader.update(for: secondRequest)
        await secondGate.waitUntilStarted()

        await secondGate.release()
        await secondTask?.value
        #expect(loader.properties == secondProperties)
        #expect(!loader.isLoading)

        await firstGate.release()
        await firstTask?.value
        #expect(loader.properties == secondProperties)

        let navigatedRequest = DetailsPaneRequest(tabID: tabA.id, itemScope: scopeB, directory: root.appending(path: "Other"), subject: .single(firstEntry))
        let navTask = loader.update(for: navigatedRequest)
        await firstGate.waitUntilStarted()
        let tabSwitchRequest = DetailsPaneRequest(tabID: tabB.id, itemScope: scopeB, directory: root, subject: .folder(root))
        let tabTask = loader.update(for: tabSwitchRequest)
        await tabTask?.value
        await firstGate.release()
        await navTask?.value
        #expect(loader.currentRequest == tabSwitchRequest)
        #expect(loader.properties?.name == root.lastPathComponent)

        let pendingBeforeCancel = loader.update(for: firstRequest)
        await firstGate.waitUntilStarted()
        loader.cancel()
        await firstGate.release()
        await pendingBeforeCancel?.value
        #expect(loader.properties == nil)
        #expect(!loader.isLoading)
    }

    nonisolated private func stubProperties(name: String, size: Int64?) -> ItemProperties {
        ItemProperties(
            name: name,
            kind: "Plain Text",
            fullPath: "/tmp/\(name)",
            location: "/tmp",
            size: size,
            folderItemCount: nil,
            selectionCount: nil,
            created: nil,
            modified: nil,
            permissions: nil,
            defaultApplication: nil,
            imageDimensions: nil
        )
    }

    private func writePNG(width: Int, height: Int, to url: URL) throws {
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let representation = NSBitmapImageRep(cgImage: image)
        let data = try #require(representation.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }

    private func withTempFolder(_ body: (URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(root)
    }
}

private actor PropertiesLoadGate {
    private var continuation: CheckedContinuation<ItemProperties, Never>?
    private var started: CheckedContinuation<Void, Never>?
    private var result: ItemProperties?

    func hold(_ result: ItemProperties) async -> ItemProperties {
        await withCheckedContinuation { continuation in
            self.result = result
            self.continuation = continuation
            started?.resume()
            started = nil
        }
    }

    func waitUntilStarted() async {
        if continuation != nil { return }
        await withCheckedContinuation { started = $0 }
    }

    func release() {
        guard let result else { return }
        continuation?.resume(returning: result)
        continuation = nil
        self.result = nil
    }
}
