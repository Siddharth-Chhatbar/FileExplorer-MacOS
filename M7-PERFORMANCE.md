# M7 search performance

Measured on the Apple M5 MacBook Pro with macOS 27.2.1, Xcode 27.2, and the internal APFS SSD. A temporary folder contained 10,000 generated files. The first matching filename was entry 35 in enumeration order.

Input signposts and XCUITest video frames supplied the response bounds. The first-result measurements end at the first visible filename, while the scan can continue filling the remaining rows. The no-match measurement ends at the visible response to the new query. The harness also verified that replacing an active query published the expected results and Escape restored the original listing and selection.

All 100 responses met the 400 ms ceiling.

| Interaction | Median (ms) | Slowest (ms) |
| --- | ---: | ---: |
| Search focus | 211.1 | 259.2 |
| First result | 89.8 | 111.0 |
| No-match response | 98.1 | 114.7 |
| Replacement first result | 79.8 | 96.4 |
| Escape | 238.2 | 277.4 |

| Run | Search focus | First result | No-match response | Replacement first result | Escape |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1 | 213.7 | 105.2 | 90.7 | 78.7 | 249.7 |
| 2 | 212.5 | 89.9 | 90.5 | 71.3 | 244.0 |
| 3 | 209.6 | 85.5 | 96.5 | 81.0 | 229.2 |
| 4 | 190.7 | 93.9 | 78.2 | 70.6 | 241.7 |
| 5 | 207.4 | 87.3 | 100.1 | 66.6 | 235.7 |
| 6 | 203.2 | 86.5 | 97.3 | 78.5 | 277.4 |
| 7 | 187.8 | 85.3 | 102.0 | 86.5 | 227.8 |
| 8 | 199.1 | 98.8 | 112.4 | 87.8 | 226.1 |
| 9 | 214.2 | 88.7 | 102.0 | 90.1 | 236.8 |
| 10 | 190.3 | 81.3 | 79.0 | 86.5 | 235.3 |
| 11 | 194.0 | 77.3 | 102.1 | 91.6 | 225.6 |
| 12 | 259.2 | 97.7 | 77.1 | 94.4 | 219.1 |
| 13 | 185.6 | 93.9 | 114.7 | 75.0 | 236.0 |
| 14 | 233.2 | 93.9 | 88.1 | 74.6 | 254.2 |
| 15 | 218.9 | 89.7 | 103.1 | 87.3 | 252.4 |
| 16 | 218.0 | 105.7 | 111.2 | 96.4 | 227.3 |
| 17 | 219.0 | 94.3 | 99.0 | 73.3 | 250.8 |
| 18 | 227.2 | 86.4 | 87.4 | 73.9 | 260.8 |
| 19 | 208.1 | 88.1 | 83.4 | 90.8 | 239.5 |
| 20 | 215.4 | 111.0 | 106.8 | 77.4 | 243.9 |
