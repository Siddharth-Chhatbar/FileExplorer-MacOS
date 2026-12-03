# M4 performance verification

Measured on the Apple M5 MacBook Pro (Mac17,2) with an internal APFS SSD, macOS 27.2.1, and Xcode 27.2. The fixture contained 10,000 generated files in a temporary folder. The first measured keyboard sequence followed the first folder load after launch.

A temporary copy of the app recorded the time of each posted key event and an app signpost. The first matching frame in the XCUITest recording supplies the visible response time. The test also checked editor focus after F2, dismissal after Escape, and the renamed row and preserved file contents after Return. The magnified window was reset to 960 × 580 points before the run.

All 60 responses met the 400 ms ceiling. The median for opening and dismissing the editor exceeded the 100 ms target.

| Interaction | Median (ms) | Slowest (ms) |
| --- | ---: | ---: |
| F2 to visible editor | 150.5 | 196.1 |
| Escape to dismissed editor | 104.6 | 153.8 |
| Return to visible renamed selection | 284.8 | 308.4 |

| Run | F2 (ms) | Escape (ms) | Return (ms) |
| --- | ---: | ---: | ---: |
| 1 | 153.5 | 153.8 | 308.4 |
| 2 | 190.6 | 109.6 | 276.0 |
| 3 | 150.5 | 107.5 | 286.1 |
| 4 | 170.3 | 107.2 | 283.5 |
| 5 | 167.1 | 108.4 | 289.1 |
| 6 | 159.9 | 100.5 | 287.0 |
| 7 | 153.5 | 125.5 | 286.1 |
| 8 | 142.9 | 91.9 | 283.3 |
| 9 | 150.5 | 92.1 | 288.6 |
| 10 | 149.8 | 99.1 | 278.8 |
| 11 | 148.1 | 103.5 | 272.2 |
| 12 | 196.1 | 121.2 | 288.0 |
| 13 | 162.8 | 112.3 | 288.7 |
| 14 | 106.1 | 104.6 | 279.7 |
| 15 | 146.1 | 110.7 | 282.6 |
| 16 | 142.9 | 104.4 | 286.3 |
| 17 | 158.0 | 104.5 | 287.9 |
| 18 | 148.3 | 96.6 | 270.7 |
| 19 | 136.7 | 104.4 | 277.6 |
| 20 | 137.9 | 96.2 | 271.5 |
