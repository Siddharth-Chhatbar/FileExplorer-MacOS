# M5 performance verification

Measured on the Apple M5 MacBook Pro (Mac17,2) with macOS 27.2.1 and Xcode 27.2. The benchmark used a disposable APFS image backed by the internal SSD. Each of 20 fresh folders contained 100 generated files. The first request followed launch.

A test build signposted Command+Delete and recorded its input time. The first matching video frame supplies the visible status time. Completion was observed separately in the app after the native Trash requests and directory refresh. The benchmark runner's path filter rejected its recorded Trash paths. A separate check verified the expected name and bytes for every generated file in the image's Trash and confirmed the source folders were empty.

All 20 responses met both the 400 ms ceiling and 250 ms target. A separate Finder test restored two mock files byte-for-byte with Put Back and confirmed they reappeared in a refreshed File Explorer.

| Measurement | Median (ms) | Slowest (ms) |
| --- | ---: | ---: |
| Command+Delete to visible status | 98.9 | 120.0 |
| Command+Delete to observed completion | 78.4 | 101.2 |

| Run | Visible status (ms) | Completion (ms) |
| --- | ---: | ---: |
| 1 | 97.7 | 101.2 |
| 2 | 92.2 | 79.3 |
| 3 | 91.0 | 79.2 |
| 4 | 108.6 | 88.6 |
| 5 | 88.9 | 89.7 |
| 6 | 117.3 | 79.0 |
| 7 | 110.9 | 76.8 |
| 8 | 94.9 | 78.6 |
| 9 | 106.7 | 77.0 |
| 10 | 109.8 | 75.4 |
| 11 | 100.0 | 76.2 |
| 12 | 108.5 | 80.6 |
| 13 | 91.5 | 66.2 |
| 14 | 115.8 | 82.3 |
| 15 | 110.8 | 76.0 |
| 16 | 93.7 | 76.5 |
| 17 | 120.0 | 78.3 |
| 18 | 87.4 | 79.2 |
| 19 | 82.4 | 78.1 |
| 20 | 80.3 | 78.1 |
