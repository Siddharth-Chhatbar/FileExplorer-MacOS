import AppKit
import SwiftUI
import Testing
@testable import FileExplorer

@MainActor
struct BrowserSessionTests {
    @Test func aNewVisitAfterBackClearsForwardHistory() async throws {
        try await withFixture { root in
            let a = root.appending(path: "A", directoryHint: .isDirectory)
            let b = root.appending(path: "B", directoryHint: .isDirectory)
            let c = root.appending(path: "C", directoryHint: .isDirectory)
            let session = BrowserSession()

            await session.visit(a).value
            await session.visit(b).value
            await session.visit(c).value
            await session.back()?.value
            #expect(session.directory == b)
            #expect(session.canGoForward)

            await session.visit(a).value
            #expect(session.directory == a)
            #expect(!session.canGoForward)
            await session.back()?.value
            #expect(session.directory == b)
        }
    }

    @Test func rejectedDirectoryKeepsThePathRowsSelectionAndHistory() async throws {
        try await withFixture { root in
            let a = root.appending(path: "A", directoryHint: .isDirectory)
            let c = root.appending(path: "C", directoryHint: .isDirectory)
            let session = BrowserSession()
            await session.visit(a).value
            await session.visit(c).value
            await session.back()?.value

            let selection = session.selection
            #expect(selection.map(\.lastPathComponent) == ["Nested"])

            await session.visit(root.appending(path: "missing", directoryHint: .isDirectory)).value
            #expect(session.error != nil)
            #expect(session.directory == a)
            #expect(session.rows.map(\.name) == ["Nested"])
            #expect(session.selection == selection)
            #expect(!session.canGoBack)
            #expect(session.canGoForward)
            await session.forward()?.value
            #expect(session.directory == c)
            #expect(session.error == nil)
        }
    }

    @Test(arguments: [CocoaError(.fileReadNoPermission) as any Error, POSIXError(.EACCES), POSIXError(.EPERM)])
    func deniedDirectoryOffersAccessGuidanceAndKeepsBrowsingUsable(_ denial: any Error) async throws {
        try await withFixture { root in
            let a = root.appending(path: "A", directoryHint: .isDirectory)
            let b = root.appending(path: "B", directoryHint: .isDirectory)
            let c = root.appending(path: "C", directoryHint: .isDirectory)
            let session = BrowserSession { url in
                if url == b { throw denial }
                return try await DirectoryReader.read(url)
            }
            await session.visit(a).value
            await session.visit(c).value
            await session.back()?.value
            let selection = session.selection

            await session.visit(b).value
            #expect(session.error == .accessDenied(b))
            #expect(session.directory == a)
            #expect(session.rows.map(\.name) == ["Nested"])
            #expect(session.selection == selection)
            #expect(!session.canGoBack)
            #expect(session.canGoForward)

            await session.forward()?.value
            #expect(session.directory == c)
            #expect(session.error == nil)
        }
    }

    @Test func aLateDirectoryReadCannotReplaceANewerVisit() async throws {
        try await withFixture { root in
            let a = root.appending(path: "A", directoryHint: .isDirectory)
            let b = root.appending(path: "B", directoryHint: .isDirectory)
            let gate = DirectoryReadGate()
            let entries = try await DirectoryReader.read(a)
            let session = BrowserSession { url in
                if url == a { return await gate.hold(entries) }
                return try await DirectoryReader.read(url)
            }

            let firstVisit = session.visit(a)
            await gate.waitForRead()
            await session.visit(b).value
            await gate.release()
            await firstVisit.value

            #expect(session.directory == b)
            #expect(session.rows.isEmpty)
            #expect(!session.canGoBack)
            #expect(session.error == nil)
        }
    }

    @Test func sizeSortKeepsFoldersFirstNameTiesStableAndSelectionOnTheSameURLs() async throws {
        try await withFixture { root in
            let c = root.appending(path: "C", directoryHint: .isDirectory)
            let one = c.appending(path: "1.txt")
            let two = c.appending(path: "2.txt")
            let three = c.appending(path: "3.txt")
            try FileManager.default.createDirectory(at: c.appending(path: "Nested"), withIntermediateDirectories: false)
            try Data(count: 12).write(to: one)
            try Data(count: 2).write(to: two)
            try Data(count: 2).write(to: three)
            let session = BrowserSession()
            await session.visit(c).value
            session.selection = [one, two]

            session.applySort(EntrySort(column: .size, order: .forward))
            #expect(session.rows.map(\.name) == ["Nested", "2.txt", "3.txt", "1.txt"])
            #expect(session.rows.first?.size == nil)
            #expect(session.selection == [one, two])

            session.applySort(EntrySort(column: .size, order: .reverse))
            #expect(session.rows.map(\.name) == ["Nested", "1.txt", "2.txt", "3.txt"])
            #expect(session.selection == [one, two])
        }
    }

    @Test func directoryRowsOmitHiddenFilesAndTreatPackagesAndLinksAsFiles() async throws {
        try await withFixture { root in
            let c = root.appending(path: "C", directoryHint: .isDirectory)
            let package = c.appending(path: "Sample.app", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
            try FileManager.default.createSymbolicLink(
                at: c.appending(path: "Link"),
                withDestinationURL: root.appending(path: "A")
            )
            try Data().write(to: c.appending(path: ".hidden"))
            try Data().write(to: c.appending(path: "File with spaces.txt"))

            let entries = try await DirectoryReader.read(c)
            #expect(Set(entries.map(\.name)) == ["Sample.app", "Link", "File with spaces.txt"])
            #expect(entries.allSatisfy { !$0.isFolder })
        }
    }

    @Test func aLargeDirectorySortShowsTheFirstAndLastFileInBothDirections() async throws {
        try await withFixture { root in
            let a = root.appending(path: "A", directoryHint: .isDirectory)
            for index in 1...10_000 {
                let name = String(format: "%05d.txt", index)
                try Data().write(to: a.appending(path: name))
            }

            let session = BrowserSession()
            await session.visit(a).value
            #expect(session.rows.count == 10_001)
            #expect(session.rows.prefix(2).map(\.name) == ["Nested", "00001.txt"])
            #expect(session.rows.last?.name == "10000.txt")

            session.applySort(EntrySort(column: .name, order: .reverse))
            #expect(session.rows.prefix(2).map(\.name) == ["Nested", "10000.txt"])
            #expect(session.rows.last?.name == "00001.txt")
        }
    }

    private func withFixture(_ test: (URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        for directory in ["A/Nested", "B", "C"] {
            try FileManager.default.createDirectory(at: root.appending(path: directory), withIntermediateDirectories: true)
        }
        try await test(root)
    }
}

private actor DirectoryReadGate {
    private var pending: CheckedContinuation<[FileEntry], Never>?
    private var started: CheckedContinuation<Void, Never>?
    private var entries: [FileEntry] = []

    func hold(_ entries: [FileEntry]) async -> [FileEntry] {
        await withCheckedContinuation { continuation in
            self.entries = entries
            pending = continuation
            started?.resume()
            started = nil
        }
    }

    func waitForRead() async {
        if pending != nil { return }
        await withCheckedContinuation { started = $0 }
    }

    func release() {
        pending?.resume(returning: entries)
        pending = nil
    }
}

@MainActor
struct BrowserInputTests {
    @Test func sideButtonReleasesRequestBackAndForwardForTheirWindow() throws {
        let frame = NSRect(x: 0, y: 0, width: 240, height: 180)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        let otherWindow = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        otherWindow.isReleasedWhenClosed = false
        defer {
            window.close()
            otherWindow.close()
        }

        var actions: [ExplorerAction] = []
        window.contentView = NSHostingView(rootView: BrowserInputAliases { action, _ in
            actions.append(action)
            return true
        })
        window.contentView?.layoutSubtreeIfNeeded()

        try sendMouseRelease(button: 3, to: window)
        try sendMouseRelease(button: 4, to: window)
        try sendMouseRelease(button: 2, to: window)
        try sendMouseRelease(button: 3, to: otherWindow)

        #expect(actions == [.back, .forward])
    }

    private func sendMouseRelease(button: Int64, to window: NSWindow) throws {
        let release = try #require(NSEvent.mouseEvent(
            with: .otherMouseUp,
            location: NSPoint(x: 20, y: 20),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 0
        ))
        let mouseEvent = try #require(release.cgEvent)
        mouseEvent.setIntegerValueField(.mouseEventButtonNumber, value: button)
        mouseEvent.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
        mouseEvent.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
        let appEvent = try #require(NSEvent(cgEvent: mouseEvent))
        NSApp.sendEvent(appEvent)
    }
}
