# M8 layout performance

Measured on the Apple M5 MacBook Pro with macOS 27.2.1, Xcode 27.2, and the internal APFS SSD. The app opened a temporary folder of 10,000 mock files. Signposted test key events invoked the same layout action as the View menu. Each sample ends at the first matching frame in the XCUITest recording. The harness checked the displayed layout, original folder, and original URL selection after each transition.

All 80 visible responses met the 400 ms ceiling.

| View | Median (ms) | Slowest (ms) |
| --- | ---: | ---: |
| Large Icons | 125.7 | 149.0 |
| Small Icons | 88.0 | 118.0 |
| Medium Icons | 81.6 | 103.7 |
| Details | 114.6 | 140.5 |

| Run | Large Icons | Small Icons | Medium Icons | Details |
| --- | ---: | ---: | ---: | ---: |
| 1 | 117.6 | 84.4 | 78.6 | 97.2 |
| 2 | 128.5 | 86.0 | 86.3 | 106.2 |
| 3 | 123.0 | 84.1 | 89.6 | 137.3 |
| 4 | 115.6 | 89.6 | 77.5 | 114.1 |
| 5 | 114.7 | 86.5 | 82.2 | 129.3 |
| 6 | 114.6 | 85.5 | 80.7 | 119.9 |
| 7 | 133.7 | 86.0 | 81.9 | 121.5 |
| 8 | 114.8 | 118.0 | 72.6 | 114.9 |
| 9 | 129.2 | 114.6 | 81.4 | 104.8 |
| 10 | 122.5 | 93.5 | 87.2 | 107.1 |
| 11 | 131.4 | 84.2 | 84.3 | 114.7 |
| 12 | 136.5 | 88.5 | 82.3 | 125.9 |
| 13 | 108.5 | 87.6 | 83.1 | 111.7 |
| 14 | 140.3 | 83.8 | 79.2 | 140.5 |
| 15 | 142.1 | 88.5 | 81.3 | 114.6 |
| 16 | 117.1 | 89.6 | 81.2 | 108.6 |
| 17 | 149.0 | 86.4 | 81.3 | 107.2 |
| 18 | 117.8 | 88.4 | 89.6 | 109.7 |
| 19 | 139.2 | 89.6 | 103.7 | 114.7 |
| 20 | 141.2 | 90.2 | 77.7 | 131.3 |
