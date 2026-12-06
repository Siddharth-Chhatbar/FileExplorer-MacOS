# File Explorer contributor guide

When available, the local `PLAN.md` defines milestone scope, architecture, keyboard behavior, and acceptance checks. Use it to find the files each milestone owns.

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
- Check the sidebar in light and dark appearances. Navigate with the disposable Favorites entry, verify that the current folder highlight follows navigation, and resize the sidebar at the minimum window width.
- Use **Add to Favorites** on a mock folder. Drag Favorites to reorder them and use the sidebar context menu to remove them. Relaunch with the same isolated preferences suite and check that the order and removals persist. Check **Use Finder-Style Favorites** during first launch and in File Explorer Settings. Verify the default shortcut labels without opening the real folders.
- Open enough tabs to overflow the title bar. Resize the browser and toggle the sidebar. Verify that the tabs are equal in width at each window size, the active tab and New Tab remain visible, and other tabs can be reached by scrolling or using Show All Tabs. Hover over a tab and verify that its close button appears on the right without moving the label. Close that tab from its button or by middle-clicking it. Verify that closing an inactive tab keeps the active tab and its selection in place, and closing the active tab activates a neighbor. Double-click empty title-bar space to maximize on the current desktop and double-click again to restore. Verify that dragging still restores the window after Window → Fill.
- Verify Command+F from the details table and the path field. Search a fixture with nested files and sibling directories, replace a query during a large scan, and check that Escape restores folder rows, selection, and navigation history.
- Verify a visible breadcrumb and a hidden ancestor in a narrow window, then use Back to return. Click the empty address area or press Command+L or Option+D while browsing to edit the full path. Submit a temporary path to verify Recent Locations, then submit an invalid path and press Escape to restore the committed breadcrumbs.
- Submit a search and a folder path, relaunch, and reuse them from Recent Searches and Recent Locations next to their fields. Use Clear History in File Explorer Settings and verify both menus stay empty after another relaunch.
- Use View in the file actions row to switch between Details and each icon size. Verify that selection follows the same files, grid pointer and keyboard selection work, and activation and rename use the selected files. Check the native file and folder icons in both layouts and Quick Look thumbnails for supported files in Icon Grid. Check that search results show Containing Folder in Details and closing Search restores the browsing layout.
- At minimum window width, check that the icon grid uses the available file-pane width with 2-point side insets and that Details still shows the primary columns. Widen the window and check that the grid uses 4-point insets. Maximize and restore while viewing generated thumbnails in Icon Grid.
- In Details, use Command+Plus and Command+Minus and the file-list context menu to resize rows and icons. Verify the minimum and maximum, then confirm selection and sort order are retained. After maximizing from the title bar, drag from its right half and check that the restored window stays under the pointer.
- Relaunch with the same isolated preferences suite after changing Details row size and after selecting each View layout. Check the restored layout and icon size. Switch back to Details and verify that the saved row and icon size return.
- Verify **Software Updates** in File Explorer Settings using a disposable app copy and isolated preferences. Use a fixture ZIP to check bundle replacement, invalid download rejection, and rollback. Relaunch and verify Favorites order, the saved layout and icon size, and the Details row size. Keep release discovery and bundle installation in `App/ReleaseUpdates.swift`.
- Right-click selected and unselected mock items in both layouts. Verify that the menu offers actions for the clicked item or preserves the selected group as appropriate, and that only those URLs are used. Check that transfer progress floats within the file listing with Cancel. Verify that fast Trash requests and pending requests below 500,000,000 known regular-file bytes finish without a progress card, and that a qualifying Trash request still pending after 500 ms shows a card. Trigger a file operation error and verify that the window sheet names the affected items and restores browser or rename focus on dismissal.
- Right-click a mock file in Details and Icon Grid. Check that **Open With** shows app icons and opens the file in the chosen app. Check that the last option, **Select Default App…**, opens a dialog with the compatible apps and a Cancel button. Use a disposable file type when confirming the change, then open a second file of that type normally. Verify that **Share** opens the macOS share picker and dismiss it without sharing.
- In Details and Icon Grid, drag a selected group onto a mock folder and verify that only those items move and the source view refreshes. Drag a mock file to a separate app that accepts file drops and verify that it receives a copy. Drag from blank space across part of several rows or tiles and verify that the rectangle selects intersecting items.
- In Details and Icon Grid, select multiple mock files. Plain-click a selected item and verify it becomes the only selection. Select multiple files again and plain-click blank space in the file pane to clear the selection. Verify that Command-click still toggles items and Shift-click still selects a range.
- Press Space on generated image and PDF fixtures in Details and Icon Grid, and preview a nested search result. In Quick Look, use Up and Down to move between Details rows and all four arrow keys to move between Icon Grid tiles. Check that the same panel stays open, the browser selection follows the preview, and arrows stop at the edges. Close Quick Look and verify that the last previewed file stays selected and an arrow key reaches the file list. Verify that Space still types in the path and search fields.
- Apply the interaction timing rules in the local `PLAN.md` when available. Use Cua Driver or XCUITest for functional checks and Instruments or app signposts for timing.
- Update this guide in the same change when an entry point, verification command, or file ownership rule changes.
