# Keep the SwiftUI Details table

The native `NSTableView` prototype failed the scrolling check and increased the amount of code needed to maintain Details. We discarded the prototype before timing it. We have no evidence of a speed difference.

## Release verification

We ran `testDetailsKeepsColumnWidthAndScrollPositionAfterVisitingIconGrid` on main at `27f009a` and on a disposable native prototype with the command validation changes. Both runs used Xcode 27.3 on a Mac17,2 with an Apple M5, 24 GiB of memory and macOS 27.2.1 build 26B131. Each run used a fresh fixture and isolated preferences.

The test widens the Name column in a 960-point window and scrolls to the last file. It switches to Small Icons and back, then checks the column width and row position.

- SwiftUI passed the full test.
- The prototype built and resized the column. After scrolling, XCUITest could not hit the row for `199-Example document.txt`. The test stopped before switching layouts. This leaves scroll restoration unverified.

## Implementation cost

The prototype removed the hidden table, resolved menu targets directly through AppKit and passed the table to the drag surface. It also had to manage reusable cells, accessibility, column widths, focus and selection.

We counted Swift source lines with `wc -l` in the three affected views. The comparison below uses the same command validation changes on both sides to isolate the table replacement.

| File | SwiftUI | Native prototype |
| --- | ---: | ---: |
| DetailsTable.swift | 322 | 1,054 |
| FilePaneDrag.swift | 595 | 411 |
| ExplorerView.swift | 1,014 | 1,009 |
| Total | 1,931 | 2,474 |

The replacement added 543 lines across these files. A future attempt should first demonstrate that the final row remains accessible and that the table can reuse more of the existing presentation code.
