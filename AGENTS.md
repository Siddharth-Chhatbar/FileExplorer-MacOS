# File Explorer contributor guide

When available, the local `PLAN.md` defines milestone scope, architecture, keyboard behavior, and acceptance checks. Use it to find the files each milestone owns.

## Agent workflow

- Use GPT-6.3 Astra with medium reasoning effort for orchestration.
- Use Gemini 4 Neon with high reasoning effort for every implementation subagent, including follow-up fixes.
- Use GPT-6.3 Astra with medium reasoning effort for code review. Focus on correctness and how easily a human can follow the code. Explain the concrete impact of each finding and skip stylistic nits.
- By default, the user and the GPT-6.3 Astra orchestrator on medium reasoning effort review the UI together.
- When the user explicitly requests UI review by subagents, launch two independent reviewers in parallel. Use GPT-6.3 Astra with medium reasoning effort for one and Gemini 4 Neon with high reasoning effort for the other. Summarize their findings and any disagreements for the user.
- For correctness findings, show how a user action, filesystem event, or asynchronous operation can realistically trigger the problem. Skip hypothetical states with no credible path in the app. Keep safeguards for rare but reachable failures such as data loss.
- Prefer the smallest clear implementation. Avoid speculative guards, unused abstractions, and duplicate logic. Preserve readability, behavior, and test coverage when reducing line count.

## Code conventions

- Keep application and test source free of explanatory comments. Express intent through identifiers, types, and function boundaries. Put architectural rationale and operating instructions in Markdown. Keep directives required by the toolchain.
- Keep SwiftUI views responsible for presentation and focus. Route toolbar, menu, and keyboard actions through the same commands. Keep browser state in its session and filesystem work at the filesystem boundary, off the main actor.
- Keep ordered rows, URL selection, and range lookup in `FileListing`. Each `BrowserSession` owns separate folder and search listings.
- Keep per-file icon loading and thumbnail caching in `App/FileEntryIcon.swift`. Only Icon Grid and the Details pane request thumbnails.
- Keep the Details pane subject derivation, off-main-actor `ItemProperties` loading, stale-result rejection, and Properties sheet in `App/DetailsPane.swift`.
- Keep open-folder watching and event coalescing in `App/FolderWatcher.swift`. `BrowserSession` owns the watcher for its current folder, defers external updates during inline rename or search, and reuses its selection-preserving refresh path.
- Use file URLs for row identity and operation targets. Preserve selection across sorting, and reject stale asynchronous results after navigation or a tab closes.
- Keep the tab list and active tab window-local in `App/BrowserTabs.swift`. Use the active `BrowserSession` for navigation and file commands. Keep layout and sort definitions in `App/BrowseOptions.swift`.
- Route browser alerts through `OperationSheet` in `App/OperationPresentation.swift`. Keep the command's window, tab and item scope in `ExplorerView` until the prompt completes.
- Keep the native AppKit Details table, column sizing, hover, type-select, and context menu in `App/DetailsTable.swift`. Keep grid clicks, grid context menus, drags, and marquee selection on the shared surface in `App/FilePaneDrag.swift`. Keep keyboard focus and accessible tile actions in `App/IconGrid.swift`.
- Compose the window in `ExplorerView`. Keep title bar, sidebar, address bar, and operation presentation interactions with their controls. Keep shared focus and command routing in the window.
- Keep the tabbed Settings window sections and controls in `App/SettingsView.swift`, backed by `FILE_EXPLORER_PREFERENCES_SUITE` when set.
- Keep the transfer card's bounds out of file selection gestures in `FilePaneDrag`. Verify that Cancel stops a pending folder copy without changing the selection or publishing a partial folder.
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
- Keep mounted volume discovery, workspace notifications, and safe ejection in `App/MountedVolumes.swift`. Set `FILE_EXPLORER_VOLUMES_ROOT` to the temporary parent of the test mount points to restrict discovery and ejection to disposable volumes. An empty value disables both for unrelated UI tests. Leave it unset for normal use.
- Use `FILE_EXPLORER_PREFERENCES_SUITE` with a unique suite name to isolate first-launch setup and recent history from your usual preferences. Omit `hasAcknowledgedAccessSetup` for a fresh launch or set it to `true` in that suite to start directly in the browser. The UI tests create and remove their own suites.
- Run the tests affected by a change and exercise its milestone's pass/fail scenarios in the running macOS app. Use disposable directories for filesystem operation checks.
- Verify tab creation and closure through Command+T, Command+W, and the corresponding File menu commands. Check the shortcuts with the path field focused.
- Check the sidebar in light and dark appearances. Navigate with the disposable Favorites entry, verify that the current folder highlight follows navigation, and resize the sidebar at the minimum window width.
- Use only disposable disk images with mock files to check external storage under Locations. Launch with one mounted, then attach another with two windows open. Check that both windows list each volume once by display name and retain their current folders and selections. Browse a mock volume in one tab, disconnect it, and verify that the tab reports it as unavailable while other tabs remain usable. Reconnect it and check for duplicates. Use the accessible Eject button without opening the volume. Verify that a failed eject explains the error and keeps the mounted entry visible. Never force eject.
- Toggle the sidebar with Command+B, View → Toggle Sidebar and the title-bar button. Check that the button stays beside the traffic lights, including with Reduce Motion enabled.
- Use **Add to Favorites** on a mock folder. Drag Favorites to reorder them and use the sidebar context menu to remove them. Relaunch with the same isolated preferences suite and check that the order and removals persist. Check **Use Finder-Style Favorites** during first launch and in File Explorer Settings. Verify the default shortcut labels without opening the real folders.
- Open two mock folders with the same name under different parents and verify the parent names appear in the tabs and Show All Tabs. Open enough tabs to overflow the title bar. Resize the browser and toggle the sidebar. Verify that the tabs are equal in width at each window size, the active tab and New Tab remain visible, and other tabs can be reached by scrolling or using Show All Tabs. Check that New Tab follows the last tab when there is room and that the active tab always shows its close button. Hover over an inactive tab and verify that its close button appears on the right without moving the label. Close that tab from its button or by middle-clicking it. Verify that closing an inactive tab keeps the active tab and its selection in place, and closing the active tab activates a neighbor. Double-click empty title-bar space to maximize on the current desktop and double-click again to restore. Verify that dragging still restores the window after Window → Fill.
- Drag active and inactive tabs to the start, middle, and end of the strip. Check that the same folder and selection stay active. Hold a dragged tab at either edge of an overflowing strip to reach hidden tabs. Verify the new order in Show All Tabs, check New Tab stays reachable, and repeat with Reduce Motion enabled.
- Verify Command+F from the details table and the path field. Search a fixture with nested files and sibling directories, replace a query during a large scan, and check that Escape restores folder rows, selection, and navigation history.
- Verify a visible breadcrumb and a hidden ancestor in a narrow window, then use Back to return. Hover over folder names and click their chevrons. Check the current folder mark, open a sibling folder and a mock file, and verify that Escape dismisses the list without navigating. Click the current breadcrumb or the empty address area, or press Command+L or Option+D while browsing to edit the full path. Check the compact Home and standard folder icons with a temporary home fixture. Hover over the icon to check the full path. Navigate to a collapsed parent using both the icon’s context menu and **Parent Folders** in its chevron menu. Submit a temporary path to verify Recent Locations, then submit an invalid path and press Escape to restore the committed breadcrumbs.
- Submit a search and a folder path, relaunch, and reuse them from Recent Searches and Recent Locations next to their fields. Use Clear History in File Explorer Settings and verify both menus stay empty after another relaunch.
- Use View in the file actions row to switch between Details and each icon size. Verify that selection follows the same files, grid pointer and keyboard selection work, and activation and rename use the selected files. Check the native file and folder icons in both layouts and Quick Look thumbnails for supported files in Icon Grid. Check that search results show Containing Folder in Details and closing Search restores the browsing layout.
- At minimum window width, check that the icon grid uses the available file-pane width with 2-point side insets and that Details still shows the primary columns. Widen the window and check that the grid uses 4-point insets. Maximize and restore while viewing generated thumbnails in Icon Grid.
- Hover over the sidebar edge and Details header dividers to check the resize cursor. Double-click each header divider to fit its longest value, including offscreen items. Shift-scroll across overflowing columns and tabs. Move selection with the arrow keys and check that the hover tint clears until the pointer moves.
- In Details, hover over unselected rows and check that only the row under the pointer gets a light tint. Clear selection in blank space and reselect a file. Verify that selected rows retain their native highlight and no stripes appear below the last file. Scroll under a stationary pointer.
- In Details, use Command+Plus and Command+Minus and the file-list context menu to resize rows and icons. Verify the minimum and maximum, then confirm selection and sort order are retained. After maximizing from the title bar, drag from its right half and check that the restored window stays under the pointer.
- Relaunch with the same isolated preferences suite after changing Details row size and after selecting each View layout. Check the restored layout and icon size. Switch back to Details and verify that the saved row and icon size return.
- Verify **Software Updates** in File Explorer Settings using a disposable app copy and isolated preferences. Use a fixture ZIP to check bundle replacement, invalid download rejection, and rollback. Relaunch and verify Favorites order, the saved layout and icon size, and the Details row size. Keep release discovery and bundle installation in `App/ReleaseUpdates.swift`.
- Right-click selected and unselected mock items in both layouts. Verify that the menu offers actions for the clicked item or preserves the selected group as appropriate, and that only those URLs are used. Check that transfer progress floats within the file listing with Cancel. Verify that fast Trash requests and pending requests below 500,000,000 known regular-file bytes finish without a progress card, and that a qualifying Trash request still pending after 500 ms shows a card. Trigger a file operation error and verify that the window sheet names the affected items and restores browser or rename focus on dismissal.
- Right-click a mock file in Details and Icon Grid. Check that **Open With** shows app icons and opens the file in the chosen app. Check that the last option, **Select Default App…**, opens a dialog with the compatible apps and a Cancel button. Use a disposable file type when confirming the change, then open a second file of that type normally. Verify that **Share** opens the macOS share picker and dismiss it without sharing.
- In Details and Icon Grid, drag a selected group onto a mock folder and verify that only those items move and the source view refreshes. Drag a mock file to a separate app that accepts file drops and verify that it receives a copy. Drag from blank space across part of several rows or tiles. Verify that the same translucent selection rectangle follows the pointer in both layouts and selects intersecting items. Drag back to shrink the selection, then press Escape to restore the original selection.
- In Details and Icon Grid, select multiple mock files. Plain-click a selected item and verify it becomes the only selection. Select multiple files again and plain-click blank space in the file pane to clear the selection. Verify that Command-click still toggles items and Shift-click still selects a range.
- In Details and Icon Grid, use Command+Shift+C with and without a selection. Verify the plain-text paths by pasting into a text field. Right-click an item within a selection and choose **Copy Path**, then right-click blank space and choose **Copy Current Folder Path**. Verify that the path copy confirmation shows the number for multiple paths, dismisses automatically, and leaves browser focus in place. Verify that Command+C still copies file URLs.
- In Details and Icon Grid, use **Open in Terminal** and **Open in Code Editor** on mock files, folders, and blank space. Use fixtures with spaces in their names. Verify the Terminal working directory and the item opened in the editor. Use an isolated preferences suite to choose an editor on first use, and verify the choice is available in Settings.
- In Settings, choose a terminal app in the isolated preferences suite and verify **Open in Terminal** hands it the mock folder. Relaunch to verify the choice persists, then use **Use Default** to switch back to macOS Terminal.
- Add, edit, rename, and remove mock files outside File Explorer in Details and Icon Grid across multiple tabs. Verify that tabs viewing the affected folder refresh automatically while tabs on other folders stay untouched, surviving selections, sort order, and navigation history remain intact, active inline renames are not interrupted, and Command+R and **Refresh** still work for manual refreshes.
- Create mock folders with Command+Shift+N, **New Folder** in the file actions row, the empty folder shortcut link, **File → New Folder**, and the blank-space context menu in Details and Icon Grid. Verify that the new folder appears selected and scrolled into view with its default name highlighted for inline rename. Type a name and press Return or click away to commit. Press Escape to keep the default name and check arrow-key focus. Repeat to verify numbered defaults. Try an existing item's name and verify that the error preserves both items and returns focus to rename.
- Press Space on generated image and PDF fixtures in Details and Icon Grid, and preview a nested search result. In Quick Look, use Up and Down to move between Details rows and all four arrow keys to move between Icon Grid tiles. Check that the same panel stays open, the browser selection follows the preview, and arrows stop at the edges. Close Quick Look and verify that the last previewed file stays selected and an arrow key reaches the file list. Verify that Space still types in the path and search fields.
- Toggle the Details pane from the file actions row, **View → Toggle Details Pane**, and Option+Command+I using an isolated preferences suite, and verify the open/closed state persists across relaunches. Inspect single files (including a generated image for dimensions and **Share**), folders (item count), multiple items (selection count and combined size), and blank space (current folder summary) across Details, Icon Grid, minimum width, and light and dark appearances. Open **Properties** from the context menu (files, folders, and blank space) and from the Details pane, verify full metadata, and confirm browser focus returns after dismissing it.
- Apply the interaction timing rules in the local `PLAN.md` when available. Use Cua Driver or XCUITest for functional checks and Instruments or app signposts for timing.
- Update this guide in the same change when an entry point, verification command, or file ownership rule changes.

## Agent skills

### Issue tracker

Issues are tracked on GitHub (`Siddharth-Chhatbar/FileExplorer-MacOS`) via the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

Uses the default five canonical triage roles (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context layout (`GLOSSARY.md` and `docs/adr/` at the repo root, created lazily). See `docs/agents/domain.md`.
