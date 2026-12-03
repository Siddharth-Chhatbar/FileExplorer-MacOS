import SwiftUI

@main
struct ExplorerApp: App {
    var body: some Scene {
        WindowGroup("File Explorer") {
            ExplorerView()
                .frame(minWidth: 720, minHeight: 360)
        }
        .defaultSize(width: 960, height: 580)
        .commands {
            ExplorerCommands()
        }
    }
}
