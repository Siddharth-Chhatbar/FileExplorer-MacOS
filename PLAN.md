# Native macOS file explorer plan

Build a Swift and SwiftUI app with Windows File Explorer-style navigation and macOS controls. The first release browses folders with a sidebar, editable path bar, Back and Forward, and a sortable details table with multi-selection. Subsequent releases add copy, move, transfer progress and cancellation, first-launch access setup, rename, Trash, tabs, search and location history, editable breadcrumbs, browse layouts, and Quick Look in that order.

## Landing order

Each row is a milestone and a proposed PR. Start M1 from `main` once it has an initial commit. Start each later PR from the `main` that contains its predecessor. This serial order keeps each release usable and gives each PR a runnable comparison build. Review the interaction in the running app before merging each PR.

| PR | Depends on | Proposed files or areas |
| --- | --- | --- |
| M1 Read-only explorer | Initial commit | `FileExplorer.xcodeproj`, `App/ExplorerApp.swift`, `App/ExplorerView.swift`, `App/ExplorerCommands.swift`, `App/BrowserSession.swift`, `App/DirectoryReader.swift`, `App/DetailsTable.swift`, `Tests/BrowserSessionTests.swift`, `UITests/ExplorerUITests.swift` |
| M2 Copy | M1 | `App/FileOperations.swift`, `App/ExplorerCommands.swift`, `App/BrowserSession.swift`, `App/ExplorerView.swift`, `Tests/FileOperationsTests.swift`, `UITests/ExplorerUITests.swift` |
| M3 Move | M2 | `App/FileOperations.swift`, `App/ExplorerCommands.swift`, `App/BrowserSession.swift`, `App/ExplorerView.swift`, `App/DetailsTable.swift`, operation tests and UI tests |
| M3a Transfer progress and cancellation | M3 | `App/FileOperations.swift`, `App/BrowserSession.swift`, `App/ExplorerView.swift`, operation tests and UI tests |
| M3b First-launch filesystem access | M3a | `App/ExplorerApp.swift`, first-launch setup, Settings, UI tests |
| M4 Rename | M3b | `App/FileOperations.swift`, `App/ExplorerCommands.swift`, `App/BrowserSession.swift`, `App/DetailsTable.swift`, operation tests and UI tests |
| M4a Copy replacement | M4 | `App/FileOperations.swift`, `App/BrowserSession.swift`, `App/ExplorerView.swift`, operation tests and UI tests |
| M4b Filled-window drag | M4a | Window and toolbar presentation, UI tests |
| M5 Trash | M4b | `App/FileOperations.swift`, `App/ExplorerCommands.swift`, `App/BrowserSession.swift`, `App/ExplorerView.swift`, operation tests and UI tests |
| M6 Tabs | M5 | `App/ExplorerApp.swift`, `App/ExplorerView.swift`, `App/ExplorerCommands.swift`, `App/BrowserSession.swift`, session tests and UI tests |
| M7 Search | M6 | `App/SearchReader.swift`, `App/DirectoryReader.swift`, `App/BrowserSession.swift`, `App/FileOperations.swift`, `App/DetailsTable.swift`, `App/ExplorerView.swift`, `App/ExplorerCommands.swift`, `Tests/SearchReaderTests.swift`, session and UI tests |
| M7a Search and location history | M7 | `App/BrowserSession.swift`, `App/ExplorerView.swift`, local history storage, Settings, unit and UI tests |
| M7b Editable breadcrumbs | M7a | Browser chrome and address editing in `App/ExplorerView.swift`, path shortcuts in `App/ExplorerCommands.swift`, UI tests |
| M8 Browse layouts | M7b | `App/DetailsTable.swift`, icon grid, `App/BrowserSession.swift`, `App/ExplorerView.swift`, `App/ExplorerCommands.swift`, UI tests |
| M9 Quick Look | M8 | `App/ExplorerView.swift`, `App/ExplorerCommands.swift`, `App/QuickLookPreview.swift`, UI tests |
| M9a Responsive titlebar tabs | M9 | `App/ExplorerApp.swift`, `App/ExplorerView.swift`, UI tests |
| M9b File actions and browser polish | M9a | `App/BrowserSession.swift`, `App/ExplorerCommands.swift`, `App/ExplorerView.swift`, `App/DetailsTable.swift`, `App/IconGrid.swift`, operation, session, and UI tests |

## Architecture and interaction decisions

Follow the repository conventions in [AGENTS.md](AGENTS.md).

- Use an Xcode macOS app target with SwiftUI for the window, sidebar, toolbar, menus, and details table. Start with a proposed macOS 15 deployment target and rerun M1 on the oldest supported version. Use the local development build's normal user permissions. If App Store distribution becomes a requirement, design access around user-selected roots and security-scoped bookmarks. [Apple's App Sandbox file-access guide](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox)
- Represent each row as a `FileEntry` with a file URL as its identity and cached name, kind, size, and modification date. Keep sorted rows and selection keyed by URL so sorting never reassigns selection by row index. Treat a rename or move within the visible folder as an explicit identity change.
- Give each window one `BrowserSession` in M1. It owns the committed directory URL, history and cursor, rows, selection, and sort. Keep path drafts and control focus in the view. M6 gives each tab its own session. Read directory metadata off the main actor. Publish a snapshot only for the latest navigation request. A failed load leaves the committed path, rows, and history intact.
- Route toolbar buttons, menus, and shortcuts to the same commands. Give the focused text editor first claim on editing chords and cursor keys. Use window-local keyboard handling.
- Keep hidden entries out of the initial listing. Sort folders first, then by the selected column with a stable name and URL tie-breaker. Show blank size for folders and sort file size numerically. Treat packages as files when browsing. Open a single file in its default app through an explicit activation.
- In the sidebar, provide Home and common locations such as Desktop, Documents, and Downloads. Paths accept absolute POSIX paths and `~`. Return loads a valid directory, Escape restores the committed path, and an invalid or inaccessible path produces an inline error. A successful visit starts with the first row selected if the folder has any rows. Back and Forward restore the visited directory. A successful new visit after Back clears the forward history.

| Action | Shortcut |
| --- | --- |
| Edit the path and select its text | Command+L everywhere, Option+D while browsing |
| Back and Forward | Option+Left and Option+Right while browsing, or the mouse Back and Forward side buttons. Backspace also goes Back while the table has focus. |
| Parent directory | Option+Up while browsing |
| Activate one row | Return or double-click |
| Preview the selected file | Space while browsing, once Quick Look ships |
| Extend or toggle selection | Shift+Arrow or Shift-click for a range, Command-click to toggle, Command+A to select all |
| Copy, cut, and paste | Command+C, Command+X, and Command+V as these commands ship |
| Rename and Trash | F2 to rename, Command+Delete to move to Trash |
| Tabs and search | Command+T to open a tab, Command+W to close it, Command+F to focus search |

The navigation aliases follow Windows File Explorer. The selection and clipboard modifiers follow macOS. Menu items expose the shortcuts, including Rename for keyboards that reserve F2 for media controls. [Microsoft's File Explorer shortcuts](https://support.microsoft.com/en-us/accessibility/windows/keyboard-shortcuts-in-windows)

## Native table decision

A disposable SwiftUI app ran on macOS 27.2.1 with five sample rows. It sent key events to its own window. Shift+Down twice extended selection from row 2 through row 4. Shift+Up shrank it to rows 2 and 3. Reversing the sort binding preserved those row IDs. Return reached the table handler during table focus and committed the field value during path editing. In the first run, Down after path submission cleared the old selection. In the second run, replacing the rows and selecting the first new row on submit let Down move from the first new row to the second.

Start with SwiftUI `Table`, `Set<URL>` selection, and a sort binding. Verify pointer selection, header sorting, real Option-key shortcuts, keyboard focus, and VoiceOver on the oldest supported macOS in M1. If the SwiftUI table fails the interaction checks and scoped focus or command handling cannot fix it, compare an `NSTableView` in `NSViewRepresentable` with the same scenarios. Keep the window and command model in SwiftUI. [Apple's SwiftUI Table documentation](https://developer.apple.com/documentation/swiftui/table)

## Verification setup

Use temporary test directories with known contents. Keep a small fixture with a root and sibling folders A, B, and C. Include a nested folder in A, five visible numbered files with different sizes and dates in C, a filename with spaces, a hidden file, and a symlink. Use a test launch configuration to add A to the sidebar. Add a second fixture with 10,000 entries on a local SSD. Record the OS, hardware, filesystem, and Xcode version. Use the real app via Run in Xcode and use XCUITest or manual keyboard and pointer input for live checks. Confirm file effects directly inside the disposable fixture. A milestone fails if any stated pass condition fails.

Every tested interaction must produce its expected visible response in less than 400 ms. A sample at 400 ms fails. Aim for less than 100 ms for local UI changes such as focus, selection, path editing, and tab switching. Measure from the keypress or click to the visible change in the running app. Use Instruments or signposts for timing and Cua Driver or XCUITest for functional checks. Record every sample and report the median and slowest sample across 20 runs on the same Mac and fixture. Include the first run after launch. Keep timings for loaded and unloaded states distinct.

For local browsing and sorting, time the correct rows and path on screen. For longer filesystem operations, time the visible response specified in the milestone, such as an error or operation status. Record completion separately and verify correctness when the work finishes. For search, include any debounce in the time to first result when an early match is known. Also check keyboard and sidebar responses while a scan or filesystem operation is active.

M1 establishes the first runnable baseline. For M2 onward, record the predecessor's navigation median before branching and fail if it regresses by more than 25% or 50 ms, whichever allows the larger change. The 400 ms ceiling still applies to every sample.

[Back navigation comparisons](NAVIGATION-PERFORMANCE.md) records the predecessor checks from M3a onward.

## M1. Read-only explorer

- [x] Build the native window, directory reader, history, path editor, and details view. Expose Name, Date Modified, Type, and Size as sortable columns.
- [x] Unit check. Visit A, B, and C. Back to B, then visit A. Assert that Forward is unavailable. Assert that a rejected load keeps the prior snapshot and that a delayed response from A cannot replace a newer response from B. Cover numeric size sorting, deterministic ties, and URL-based selection.
- [x] Live check. Click A in the sidebar fixture, open its nested folder with Return, and use Option+Left and Option+Right. Pass if the path and rows agree on each step and the buttons disable at history ends. Go Back, enter C with Command+L and Return, and verify that Forward disables. Submit a missing folder and verify the inline error, prior rows, and history. Press Escape and verify that the path reverts and focus returns to the table. Pass if the next Down key moves selection in C. Use Option+Up to visit the parent, then Backspace in the table to return to C.
- [x] Live check. Open C with five visible rows in name order. Select row 2, press Shift+Down twice and Shift+Up once, and verify rows 2 and 3 remain selected. Command-click row 5, then click the Name header twice. Pass if the header reverses order and selection still contains the same files. In the path field, verify Command+A selects text, Arrow keys move the caret, and Return submits the path.
- [ ] VoiceOver check. Confirm it announces the sidebar, path, column headers, and selected rows.
- [ ] macOS 15 check. Run the native window and input checks on the oldest supported runtime.
- [x] Performance check. Measure sidebar navigation, Back, Forward, Parent, and path submission through display of the correct rows in the 10,000-entry local fixture. Also time validation errors, sorting, selection, focus changes, path typing, and Escape. Fail if any interaction reaches 400 ms. Aim for less than 100 ms for local UI changes and sorting.

M1 verification used macOS 27.2.1 (26B131), Xcode 27.2 (27B52), and an Apple M5 MacBook Pro (Mac17,2) with an internal APFS SSD. The automated path-editor check uses Command+L because this Mac assigns Option+D to Discord. [M1 performance verification](M1-PERFORMANCE.md) records all 220 visible responses on the original M1 code. The macOS 15 runtime was unavailable. XCUITest did not activate the system VoiceOver shortcut on this host, so spoken announcements remain unverified.

## M2. Copy

M2 used an error strip. [M9b](#m9b-file-actions-and-browser-polish) defines the current file-operation error presentation.

- [x] Add file URL copy and paste. Accept Finder file URLs and copy selected files or folders into the active folder through one serial operation queue. Successful Copy updates the clipboard silently, and successful Paste appears in the file list on refresh. Give each failed item a named explanation in a dismissible strip at the top of the detail pane, above the path bar. Keep the file list usable while copying and while the strip is visible. When pasting into an item's current folder, publish a duplicate named `report - copy.txt`, `report - copy 2.txt`, and so on. Skip name collisions in another folder unless the user approves a regular-file replacement in [M4a](#m4a-copy-replacement). Keep original items and retain existing destinations when skipping. Stage each copy in the destination directory and publish it under the final name only on success. Clean up only temporary items created by the operation. Keep filesystem work off the main actor and refresh the destination on completion.
- [x] Unit check. Copy a file and a nested folder into a temporary destination. Check contents and source preservation. Cover repeated same-folder copies, a destination symlink to the same folder, dotted folder and hidden file names, cross-folder collisions, a destination inside a selected source folder, and a missing source in a batch.
- [x] Live check. Select two files in A, copy, and paste into B, where one of the names already exists with different bytes. Pass if Copy silently writes both file URLs to the pasteboard, the other file appears with matching contents, both originals remain, and the existing destination keeps its bytes. Verify that the error strip spans the detail pane above the path and file list, leaves the sidebar clear, and names only the skipped file with its reason. Verify keyboard navigation with the strip visible and after dismissal. Paste `report.txt` twice into its own folder. Pass if both duplicates appear with matching contents and the file list keeps its position without operation feedback. Copy a folder from Finder and paste it into B. Pass if its nested file appears without operation feedback.
- [x] Performance check. Time Paste through the visible error for a cross-folder name collision. Time keyboard navigation through the correct path and rows while a local 100 MB copy is active. Record when the published copy appears in the destination and verify its contents. Fail if the error or navigation response reaches 400 ms. Aim for less than 250 ms for the error strip.

[M2 performance verification](M2-PERFORMANCE.md) records all 20 samples per scenario. Error feedback and navigation met their response limits. The 10,000-entry Back comparison passed against M1 at `752d697`. The 100 MB fixture copied byte-for-byte in every run.

## M3. Move

- [x] Add Cut and Paste for same-volume transfers, using the copy queue and per-item reporting. Dim pending cut rows and tie the pending cut to the current pasteboard generation. Clear successful items from the pending list and keep failed items available for retry while the pasteboard stays current. Detect cross-volume moves and explain the restriction before writing. Cross-volume support can follow after its own copy-and-remove failure tests.
- [x] Unit check. Assert that a successful move replaces the source with the destination and that a collision or rejected cross-volume transfer leaves the source and destination intact. Cover a destination inside a selected folder and pasteboard replacement before Paste.
- [x] Live check. Cut two files in A and paste into B with one matching name already present. Pass if the successful item appears only in B, the blocked item remains in A, the pre-existing file is intact, and the app names the blocked item. Remove the collision using a separate fixture setup action and retry. Pass if only the remaining item moves.
- [x] Performance check. Time Cut through the dimmed rows and Paste through visible destination rows when moving 100 small files on the same local volume. Fail if either response reaches 400 ms. Aim for less than 250 ms for the Paste response.

[M3 performance verification](M3-PERFORMANCE.md) records all 20 samples for the 100-file move and the navigation comparison against M2. The move checks met the 400 ms ceiling, and the navigation median stayed within the allowed change.

## M3a. Transfer progress and cancellation

M3a used strips for progress and operation errors. [M9b](#m9b-file-actions-and-browser-polish) defines their current placement.

- [x] Show progress for the active Copy or Move in a strip spanning the detail pane above the path bar. Show it after 500 ms if the total size of the transfer exceeds 500 MB. Show it for any transfer still running after 2 seconds, including transfers with an unknown size. Use bytes transferred and total bytes when measurable. Use completed items for same-volume moves, and indeterminate progress when no useful total is available. Keep browsing and keyboard navigation usable. Clear progress on success and retain named errors in the error strip. Keep both strips inside the detail pane.
- [x] Put Cancel in the progress strip and apply it to the displayed transfer. Stop before the next item and let an in-progress copy stop during staging. Remove only staging created for the canceled item and preserve its source and any existing destination. If an item has crossed its atomic publish or move point, keep that completed item in place. An atomic same-volume move may finish before cancellation takes effect. Leave unstarted items at their sources. Keep unstarted cut items available for retry while their pasteboard generation is current. Refresh affected folders when cancellation settles.
- [x] Unit check. Cover the size and time thresholds, determinate and unknown totals, and cancellation during staging, between items, and at the atomic commit boundary. Assert that completed items stay complete, originals for unfinished items remain, and cancellation leaves other queued transfers alone.
- [x] Live check. Use generated files in temporary folders. Copy a file larger than 500 MB and cancel while the bar advances. Verify that the original remains intact and neither a partial file nor a staging item remains at the destination. Cancel a multi-item same-volume move after one item completes and verify the locations and pending cut state. Verify that a fast same-volume move finishes silently and that a slow transfer below the size threshold shows the strip. Verify the progress and error strips span the detail pane above the path and rows and leave the sidebar clear.
- [x] Performance check. Time progress visibility from the point the transfer meets its display rule. Time Cancel through visible acknowledgment and record cleanup completion separately. Time keyboard navigation while the transfer is active. Apply the 400 ms response ceiling and record the 20 samples using the verification setup above.

[M3a performance verification](M3A-PERFORMANCE.md) records all 20 samples, the cleanup bounds, and the navigation comparison against M3. The live checks also confirmed that transfer progress and operation errors stay inside the detail pane.

## M3b. First-launch filesystem access

- [x] On first launch, explain that Full Disk Access lets File Explorer browse locations protected by macOS privacy settings. Offer **Open System Settings** and **Continue Without Full Disk Access**. The user grants access in **System Settings → Privacy & Security → Full Disk Access**. The app's setup choice and macOS's permission grant are separate. Normal filesystem permissions still apply. [Apple's Full Disk Access guidance](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox#Request-full-disk-access-to-use-all-files-on-a-Mac)
- [x] Remember that setup was shown and keep the access instructions available in File Explorer Settings. Continue browsing accessible folders if the user skips setup or later revokes access. For a denied location, keep the current folder usable and explain the denial.
- [x] Live check. Use a fresh test preferences domain and generated temporary folders. Verify that setup appears once, the Settings action opens the expected pane, and skipping setup still allows browsing the fixture. Use a simulated access-denied result to verify recovery.

## M4. Rename

- [x] Enable F2 and the Rename menu item for exactly one row. Edit the name in the details view. Select the basename of a regular file by default and preserve the full name on Escape. Validate an empty name, path separator, reserved dot names, and an existing sibling. Use the volume's name semantics for case-only changes. Update selection to the renamed URL after success and keep focus in the table.
- [x] Warn before a regular file rename adds, changes, or removes its extension. Keep the original file until the user clicks OK. Cancel returns to the filename editor for correction.
- [x] Unit check. Cover a valid rename, cancel, an existing sibling, invalid name, extension confirmation and cancellation, and case-only rename on case-insensitive APFS. Check that an error leaves both files intact.
- [x] Live check. Use F2 on `report.txt`, enter `draft`, and press Return. Pass if `draft.txt` is selected in its sorted position and `report.txt` is gone. Repeat with Escape, then try the name of an existing sibling. Pass if Escape leaves the original and a collision produces an error without changing either file. Try a different extension and verify the original stays intact until OK and that Cancel keeps the editor available.
- [x] Performance check. In the 10,000-entry fixture, time F2 through editor focus, Escape through editor dismissal, and Return through the updated row, visible error, or operation status. Fail if any response reaches 400 ms. Aim for less than 100 ms for opening and dismissing the editor.

[M4 performance verification](M4-PERFORMANCE.md) records the 20 runs per rename interaction. All responses met the 400 ms ceiling. F2 and Escape exceeded the 100 ms median target.

## M4a. Copy replacement

- [x] When a cross-folder copy finds a regular file at the destination with the same name as the source regular file, ask whether to Replace or Skip. Leave Skip silent and continue copying other items. Keep the existing destination in place until the replacement copy is ready. Preserve the existing file if staging fails or the transfer is canceled before publication. Keep the source and continue to duplicate same-folder copies with ` - copy` naming.
- [x] Unit check. Cover confirmed and skipped collisions, failure and cancellation before publication, and destination changes while confirmation is pending.
- [x] Live check. Copy a fixture file to a folder that already contains a different fixture file with the same name. Verify Skip preserves the destination and Replace updates its contents while the source stays intact. Repeat a same-folder paste and verify it creates the suffixed duplicate.

Each approval is for the captured source, destination folder, and existing file version. Present queued confirmations between transfers so the progress and Cancel controls remain available while copying. The serial queue stages the approved copy and atomically swaps it with the existing entry. If a concurrent change moved a different entry into staging, restore it when the published copy is still in place. Report the staging path when recovery needs the displaced entry.

## M4b. Filled-window drag

- [x] Reproduce dragging the upper bar downward from a maximized or filled File Explorer window. Compare native full screen and windowed Fill. Verify the window frame restores and follows the drag consistently while the sidebar and file listing stay usable.

The macOS 27.2.1 desktop test used a disposable folder. After Window → Fill settled, mouse input in the top bar restored the 1800 × 1130 window to about 960 × 580 points, and the sidebar and folder rows stayed usable. Starting a drag before Fill settled once moved the window down while it retained the filled size. After Fill settled, a minimal SwiftUI control window also restored from 1800 × 1130 to 961 × 581 points through the same native drag. AppKit emitted the move and resize notifications during the transition. With native full screen active, the same drag kept the window in full screen. Exiting full screen restored the original frame. File Explorer uses the native window controls for both modes.

## M5. Trash

M5 always presented operation status. [M9b](#m9b-file-actions-and-browser-polish) defines the current size and delay rule.

- [x] Route Command+Delete and the Move to Trash menu item through `FileManager.trashItem`. Report failures per item and keep failed items visible. Clear only selections for items that left the directory. Verify a symlink moves as an entry, with its target left in place.
- [x] Unit check. Cover mixed success, missing input, and unavailable Trash using an injected failure at the filesystem boundary. Assert that a failed item stays in the snapshot and is still actionable after refresh.
- [x] Live check. Create two uniquely named disposable files, multi-select them, and invoke Command+Delete. Pass if both disappear from the current folder and appear in the system Trash with their contents. Use Finder's Put Back and refresh the app to verify recovery. With the path field focused, press plain Delete and verify it edits text without changing the fixture.
- [x] Performance check. Time a 100-file Trash request through its first operation status. Fail if the response reaches 400 ms. Aim for less than 250 ms.

[M5 performance verification](M5-PERFORMANCE.md) records the 20 runs and the Finder Put Back result. The slowest visible status was 120.0 ms.

## M6. Tabs

- [x] Add a tab bar. Command+T opens a new tab at the active folder with independent history, sort, and selection. Command+W closes the active tab and closes the window when the last tab closes. Scope navigation and command routing to the active tab. Keep queued filesystem operations tied to the destination captured when invoked and refresh any affected open tabs.
- [x] Unit check. Verify two sessions keep independent history and selection, and a background directory load cannot update a different tab. Close a tab during a load and verify its result is discarded.
- [x] Live check. In tab 1, visit A then B and select a row. Open tab 2 and visit C. Change its sort. Switch to tab 1 and verify its selection in B. Go Back. Pass if tab 1 returns to A, tab 2 stays on C with its chosen sort, and Command+W closes only the active tab.
- [x] Performance check. Time opening, switching, and closing tabs through display of the correct active tab and its content. Fail if any response reaches 400 ms. Aim for less than 100 ms when switching between loaded tabs.

[M6 performance verification](M6-PERFORMANCE.md) records 20 runs for each tab interaction. Every response met the 400 ms ceiling. Both loaded-tab switches exceeded the 100 ms target.

## M7. Search

- [x] Add per-tab filename search scoped to the current folder and its descendants. Use case-insensitive matching and incremental results from a cancellable background scan. Skip hidden entries, package contents, and symlinked directories. Show each result's containing folder, report inaccessible subtrees, and reuse the details view. Target the original result URLs for item commands. Paste into the current directory shown in the path bar. Clear search with Escape and return to the normal listing. A new query, navigation, or tab close invalidates the previous scan.
- [x] Unit check. Verify scope, hidden entries, package and symlink skipping, and case-insensitive matches. Assert that a superseded scan cannot publish late results.
- [x] Live check. Put `Report.txt` and a nested `report-draft.txt` under A, plus `report.txt` under B. Browse A, press Command+F, and type `report`. Pass if only the two A matches appear with their respective containing folders. While a large scan is running, replace the query with one that has a single known match and verify that only the new result remains. Press Escape and verify the ordinary A listing and history are restored. Check that a second tab retains its own search.
- [x] Performance check. In the 10,000-entry fixture, time the first result from the final query keystroke with a match among the first 100 entries enumerated. With a late match or no match, time the first visible response for the new query, such as searching status. Also time search focus, replacement queries, and Escape. Fail if any measured response reaches 400 ms.

[M7 performance verification](M7-PERFORMANCE.md) records all 100 visible responses.

## M7a. Search and location history

- [x] Store recent submitted file-search queries and folder paths opened by submitting a location in the path bar. Keep both histories on this Mac across launches. Show recent queries in Search and recent locations in the path bar. Choosing an entry repeats the search or opens the folder.
- [x] Add **Clear History** in File Explorer Settings to remove both lists. Keep it separate from Back and Forward navigation.
- [x] Live check. Submit a mock file search and open a mock folder through the path bar. Relaunch and verify that both entries can be reused. Clear history, relaunch, and verify both lists stay empty.

## M7b. Editable breadcrumbs and browser chrome

- [x] Arrange the browser controls in three compact rows in the main pane. Put tabs first, navigation and the address bar alongside Search second, and file actions third. Keep the macOS traffic lights, sidebar, materials, and native controls. Hide the app name in the browser title bar.

- [x] Show the committed folder path as clickable segments in the top path bar. Clicking an ancestor opens that folder in the active tab through the existing navigation history. Keep the current folder visible when the window is narrow and provide a menu for any hidden ancestors.
- [x] Clicking the empty area of the path bar, pressing Command+L, or pressing Option+D while browsing opens the full path for text editing. Keep support for absolute paths and `~`. Return submits through the existing path validation and recent locations behavior. Escape dismisses the editor and restores the committed breadcrumbs. An invalid submission keeps the editor and the current folder available.
- [x] Live check. Open a deeply nested temporary folder, click a breadcrumb two levels up, and use Back to return. Repeat through the hidden-ancestors menu in a narrow window. Click the empty area, type and submit a valid mock path, and verify it appears in Recent Locations. Submit an invalid path and press Escape. Verify the committed breadcrumbs and original rows remain usable. Check keyboard access to the path editor and ancestor buttons.
- [x] Live check. Confirm the title bar has standard Mac window controls and the app name is hidden. Verify that tabs, navigation, Search, and file actions remain usable at the minimum window width.

The desktop check verified the new chrome at the minimum width. A separate test posted Option+D directly to the running app because the host assigns that shortcut to another app. Window → Fill and a title-bar drag also restored the prior frame with the browser title hidden.

## M8. Browse layouts

- [x] Add a layout control with Details and Icon Grid. Keep Details as the default. In Icon Grid, show folders and files with their names and no detail columns. Offer Small, Medium, and Large icon sizes. Keep the current folder, sort order, and URL-based selection when switching layouts or sizes. Keep navigation, activation, and file operations available in both layouts.
- [x] Live check. Select multiple mock items in Details, switch to Large Icons, and verify the same items remain selected. Switch sizes, open a mock folder, and return to Details. Verify that the current folder and sort order carry across the change. Exercise pointer and keyboard selection in the grid.
- [x] Performance check. In the 10,000-entry mock fixture, time switching layouts and choosing icon sizes through the expected visible items. Apply the 400 ms response ceiling and record the 20 samples described in the verification setup.

[M8 performance verification](M8-PERFORMANCE.md) records all 80 layout responses.

## M9. Quick Look

- [x] Open the selected file in macOS Quick Look when Space is pressed in a browsing view. Use the original file URL for search results. Keep Space available for text entry while editing the path or searching. Closing the preview returns keyboard focus to browsing and keeps the selection.
- [x] Live check. Preview a generated image and a generated PDF with Space in Details and Icon Grid. Close the preview and verify that the selected file stays selected and the next navigation key reaches the file list. Verify that Space still inserts a space in the path and search fields.
- [x] Performance check. Time Space through the preview opening for the same generated image and PDF fixtures. Apply the 400 ms response ceiling and record the 20 samples described in the verification setup.


[M9 performance verification](M9-PERFORMANCE.md) records all 40 preview responses.

## M9a. Responsive titlebar tabs

- [x] Move the tab switcher into a full-width titlebar row beside the native window controls. Keep the sidebar below the row, keep tab actions visible, and let crowded tabs scroll as the window changes size.
- [x] Live check. Verify that tabs align with the native window controls and stretch to the trailing edge. Resize from a wide window to the 720-point minimum with ten tabs. Check that the active tab stays visible, close it with the sidebar hidden, and open another tab after showing the sidebar. Use Window → Fill and verify that dragging from the tab row restores the previous size.

## M9b. File actions and browser polish

- Use the same item context actions in Details and Icon Grid. Right-click an unselected item to target it or right-click a selected item to target the whole selection. Open and Rename require one item, Quick Look requires one previewable item, and Cut, Copy, and Move to Trash accept groups. Revalidate the target URLs in their originating tab and listing when invoking a menu action.
- Show transfer progress and Cancel in a compact card at the bottom trailing edge of the file listing. Keep the browser controls, column headers, and rows in place. Show a Trash card only when the cached sizes of the selected regular files total at least 500,000,000 bytes and Trash is still pending after 500 ms. Keep the inline rename editor and display file-operation failures in a window-modal sheet. Dismissing a rename error returns to the draft for correction.
- Close a tab by middle-clicking it or using its right-side close button on hover. Keep Command+W and File → Close Tab. Closing an inactive tab preserves the active tab. Double-click empty title-bar space to maximize on the current desktop or restore the previous size. Keep drag behavior, the native traffic lights, and the New Tab button. Give every tab the same width at a given window size, growing from 100 to 164 points. Show All Tabs supplements horizontal scrolling and distinguishes duplicate entries by parent folder or tab number.
- Use a compact, resizable sidebar with Favorites and Locations, the native macOS sidebar material, and a neutral current-folder highlight. Use macOS control colors to distinguish selected and hovered tabs while keeping the single title-bar row.
- Use native per-item macOS icons in Details and Icon Grid and Quick Look thumbnails for supported regular files in Icon Grid. Keep keyboard focus and pointer hover distinct in Icon Grid. Keep filenames and containing folders readable in narrow Details layouts and show matching focus outlines on the path and search fields.
- Use 2-point Icon Grid side insets in narrow panes and 4-point insets in wider panes. Distribute tiles across the available width. Keep icon sizes and selection consistent as the window resizes.
- Support four Details sizes per window, starting at the existing size with one smaller and two larger settings. Use Command+Plus, Command+Minus, the View menu, or a Details context menu. Keep selection and sort order while resizing the rows.
- Animate title-bar maximize and restore on the current desktop and honor Reduce Motion. Keep the browser layout stable during the animation and lay it out at the final size. When dragging a maximized window, restore its previous size under the pointer. Keep tab widths responsive without re-centering the tab strip on every resize update.
- Live check. Follow the context menu, file-operation sheet, progress card, tab, and layout checks in [AGENTS.md](AGENTS.md). Apply the response ceiling from the point a deliberately delayed progress card becomes eligible. Keep the original milestone timings as historical reference.

The macOS desktop checks used temporary fixtures. They verified menu targets in Details and Icon Grid, contextual rename and paste errors, unchanged file-list geometry during progress, and right-side tab close through resizing and sidebar changes. The middle-click check posted native auxiliary-button events inside the disposable app window. The generated image and PDF appeared as inline thumbnails. The [Back navigation comparison](NAVIGATION-PERFORMANCE.md) passed all 20 samples on the 10,000-entry fixture.

The Icon View follow-up used 207 generated visible files, including an image and a PDF. On macOS 27.2.1 on the M5 Mac, ten maximizes from about 720 to 1,800 points and ten restores passed. AppKit animation signposts recorded a median of 359 ms with a slowest run of 364 ms for maximize, and a median of 366 ms with a slowest run of 377 ms for restore. The largest observed gap between window geometry updates was 31 ms. The pointer-anchored restore test also passed with the image selected.
