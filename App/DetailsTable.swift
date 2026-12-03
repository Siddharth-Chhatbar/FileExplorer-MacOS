import SwiftUI

struct DetailsTable: View {
    @Bindable var session: BrowserSession
    let pendingCut: Set<URL>
    let activate: (FileEntry) -> Void

    var body: some View {
        Table(session.rows, selection: $session.selection, sortOrder: sortOrder) {
            TableColumn("Name", sortUsing: EntrySort(column: .name)) { entry in
                Label {
                    Text(entry.name)
                } icon: {
                    Image(systemName: entry.isFolder ? "folder.fill" : "doc")
                        .foregroundStyle(entry.isFolder ? Color.accentColor : Color.secondary)
                }
                .opacity(opacity(for: entry))
                .accessibilityValue(pendingCut.contains(entry.url) ? "Pending move" : "")
                .accessibilityIdentifier(entry.name)
            }
            .width(min: 160, ideal: 320)
            TableColumn("Date Modified", sortUsing: EntrySort(column: .modified)) { entry in
                Text(entry.modified?.formatted(.dateTime.year().month().day().hour().minute()) ?? "")
                    .opacity(opacity(for: entry))
            }
            .width(min: 140, ideal: 170)
            TableColumn("Type", sortUsing: EntrySort(column: .kind)) { entry in
                Text(entry.kind)
                    .opacity(opacity(for: entry))
            }
            .width(min: 80, ideal: 120)
            TableColumn("Size", sortUsing: EntrySort(column: .size)) { entry in
                Text(entry.size.map { Int64($0).formatted(.byteCount(style: .file)) } ?? "")
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .opacity(opacity(for: entry))
            }
            .width(min: 64, ideal: 84)
        }
        .accessibilityLabel("Folder contents")
        .accessibilityIdentifier("folder-contents")
        .contextMenu(forSelectionType: URL.self) { urls in
            if let entry = singleEntry(in: urls) {
                Button("Open") { activate(entry) }
            }
        } primaryAction: { urls in
            if let entry = singleEntry(in: urls) { activate(entry) }
        }
    }

    private func opacity(for entry: FileEntry) -> Double {
        pendingCut.contains(entry.url) ? 0.5 : 1
    }

    private var sortOrder: Binding<[EntrySort]> {
        Binding {
            [session.sort]
        } set: { comparators in
            if let sort = comparators.first { session.applySort(sort) }
        }
    }

    private func singleEntry(in urls: Set<URL>) -> FileEntry? {
        guard urls.count == 1, let url = urls.first else { return nil }
        return session.rows.first { $0.url == url }
    }
}
