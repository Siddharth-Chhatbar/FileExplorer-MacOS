# File Explorer contributor guide

[PLAN.md](PLAN.md) defines milestone scope, architecture, keyboard behavior, and acceptance checks. Use it to find the files each milestone owns.

## Code conventions

- Keep application and test source free of explanatory comments. Express intent through identifiers, types, and function boundaries. Put architectural rationale and operating instructions in Markdown. Keep directives required by the toolchain.
- Keep SwiftUI views responsible for presentation and focus. Route toolbar, menu, and keyboard actions through the same commands. Keep browser state in its session and filesystem work at the filesystem boundary, off the main actor.
- Use file URLs for row identity and operation targets. Preserve selection across sorting, and reject stale asynchronous results after navigation or a tab closes.
- Keep the tab list and active tab window-local in `BrowserTabs`. Use the active `BrowserSession` for navigation and file commands.
- Reuse existing code and keep changes scoped to the behavior requested. Name tests for observable behavior, including focus, selection, and filesystem effects.

## Build and verify

- Every test, benchmark, and manual verification must use mock files created in a temporary folder. Never test with actual user files.
- Open `FileExplorer.xcodeproj` and run the shared `FileExplorer` scheme on My Mac. The deployment target is macOS 15. Use a logged-in macOS desktop session for the UI tests.
- Run these commands from the repository root.

  ```sh
  xcodebuild -project FileExplorer.xcodeproj -scheme FileExplorer -destination 'platform=macOS' -derivedDataPath .build build
  xcodebuild -project FileExplorer.xcodeproj -scheme FileExplorer -destination 'platform=macOS' -derivedDataPath .build test
  ```

- Use `FILE_EXPLORER_INITIAL_DIRECTORY` and `FILE_EXPLORER_SIDEBAR_DIRECTORY` as scheme environment variables to open a disposable fixture and add a sidebar entry. The UI tests set these variables and create their own fixtures.
- Use `FILE_EXPLORER_PREFERENCES_SUITE` with a unique suite name to isolate first-launch setup and recent history from your usual preferences. Omit `hasAcknowledgedAccessSetup` for a fresh launch or set it to `true` in that suite to start directly in the browser. The UI tests create and remove their own suites.
- Run the tests affected by a change and exercise its milestone's pass/fail scenarios in the running macOS app. Use disposable directories for filesystem operation checks.
- Verify tab creation and closure through Command+T, Command+W, and the corresponding File menu commands. Check the shortcuts with the path field focused.
- Open enough tabs to overflow the title bar. Resize the browser and toggle the sidebar. Verify that the active tab and both tab actions remain visible, other tabs can be reached by scrolling, and the empty title bar still supports window dragging.
- Verify Command+F from the details table and the path field. Search a fixture with nested files and sibling directories, replace a query during a large scan, and check that Escape restores folder rows, selection, and navigation history.
- Verify a visible breadcrumb and a hidden ancestor in a narrow window, then use Back to return. Click the empty address area or press Command+L or Option+D while browsing to edit the full path. Submit a temporary path to verify Recent Locations, then submit an invalid path and press Escape to restore the committed breadcrumbs.
- Submit a search and a folder path, relaunch, and reuse them from Recent Searches and Recent Locations next to their fields. Use Clear History in File Explorer Settings and verify both menus stay empty after another relaunch.
- Use View in the file actions row to switch between Details and each icon size. Verify that selection follows the same files, grid pointer and keyboard selection work, and activation and rename use the selected files. Check that search results show Containing Folder in Details and closing Search restores the browsing layout.
- Press Space on generated image and PDF fixtures in Details and Icon Grid, and preview a nested search result. Close Quick Look and verify that selection is retained and an arrow key reaches the file list. Verify that Space still types in the path and search fields.
- Apply the interaction timing rules in [PLAN.md](PLAN.md#verification-setup). Use Cua Driver or XCUITest for functional checks and Instruments or app signposts for timing.
- Update this guide in the same change when an entry point, verification command, or file ownership rule changes.
