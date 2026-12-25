import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers
import os

struct FileEntryIcon: View {
    let entry: FileEntry
    var size: CGFloat = 16
    var showsPreview = false

    @Environment(\.displayScale) private var scale
    @State private var rendered: RenderedIcon?

    private struct RenderedIcon {
        let key: String
        let image: NSImage
    }

    private static let signposter = OSSignposter(subsystem: "FileExplorer", category: "FileEntryIcon")
    private static let folderIcon = NSWorkspace.shared.icon(for: .folder)
    private static let fileIcon = NSWorkspace.shared.icon(for: .item)
    private static let icons: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 512
        return cache
    }()
    private static let previews: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    struct Keys {
        let file: String
        let preview: String?

        init(entry: FileEntry, size: CGFloat, previewScale: CGFloat?) {
            let file = "\(entry.url.absoluteString)\0\(entry.modified?.timeIntervalSinceReferenceDate ?? 0)\0\(entry.size ?? -1)"
            self.file = file
            preview = previewScale.map { "\(file)\0\(size)\0\($0)" }
        }
    }

    var body: some View {
        let keys = Keys(entry: entry, size: size, previewScale: showsPreview ? scale : nil)
        let key = keys.preview ?? keys.file
        let fallback = entry.isFolder ? Self.folderIcon : Self.fileIcon
        let current = rendered?.key == key ? rendered?.image : nil
        let cachedPreview = keys.preview.flatMap { Self.previews.object(forKey: $0 as NSString) }
        let image = current ?? cachedPreview ?? Self.icons.object(forKey: keys.file as NSString) ?? fallback
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .task(id: key) {
                guard !Task.isCancelled else { return }
                if let cached = cachedPreview {
                    rendered = RenderedIcon(key: key, image: cached)
                    return
                }

                let icon = await Self.nativeIcon(at: entry.url, key: keys.file)
                guard !Task.isCancelled else { return }
                rendered = RenderedIcon(key: key, image: icon)

                guard let previewKey = keys.preview, canShowThumbnail,
                      let preview = await thumbnail(), !Task.isCancelled else { return }
                let pixels = Int((size * scale).rounded(.up))
                Self.previews.setObject(preview, forKey: previewKey as NSString, cost: pixels * pixels * 4)
                rendered = RenderedIcon(key: key, image: preview)
            }
    }

    private var canShowThumbnail: Bool {
        guard entry.isRegularFile, let type = UTType(filenameExtension: entry.url.pathExtension) else { return false }
        return [.image, .audiovisualContent, .compositeContent, .rtf].contains { type.conforms(to: $0) }
    }

    static func fallbackIcon(for entry: FileEntry) -> NSImage {
        entry.isFolder ? folderIcon : fileIcon
    }

    static func cachedNativeIcon(for entry: FileEntry) -> (key: String, image: NSImage?) {
        let key = Keys(entry: entry, size: 16, previewScale: nil).file
        return (key, icons.object(forKey: key as NSString))
    }

    static func loadNativeIcon(for entry: FileEntry, key: String) async -> NSImage {
        await nativeIcon(at: entry.url, key: key)
    }

    private static func nativeIcon(at url: URL, key: String) async -> NSImage {
        if let cached = icons.object(forKey: key as NSString) { return cached }
        signposter.emitEvent("NativeIconRequest")
        let icon = await Task.detached(priority: .utility) {
            NSWorkspace.shared.icon(forFile: url.path)
        }.value
        icons.setObject(icon, forKey: key as NSString)
        return icon
    }

    private func thumbnail() async -> NSImage? {
        let generator = QLThumbnailGenerator.shared
        let request = QLThumbnailGenerator.Request(fileAt: entry.url, size: CGSize(width: size, height: size), scale: scale,
                                                   representationTypes: .thumbnail)
        return await withTaskCancellationHandler {
            guard !Task.isCancelled else { return nil }
            Self.signposter.emitEvent("ThumbnailRequest")
            return try? await generator.generateBestRepresentation(for: request).nsImage
        } onCancel: {
            generator.cancel(request)
        }
    }
}
