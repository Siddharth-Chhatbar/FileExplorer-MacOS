# M6 performance verification

Measured on the Apple M5 MacBook Pro (Mac17,2) with macOS 27.2.1, Xcode 27.2, and the internal APFS SSD. Two temporary folders held 10,000 and five generated rows.

Each run switched to the loaded large tab, opened a new tab at that folder, closed the new tab, and switched to the loaded small tab. The test verified the target session, row count, and the distinct selection in the loaded and newly opened tabs. Input signposts and the first matching XCUITest video frame supplied the response bounds. The timing series includes the first measured interaction after launch.

All 80 responses met the 400 ms ceiling. The observed loaded-tab switches exceeded the 100 ms target.

| Interaction | Median (ms) | Slowest (ms) |
| --- | ---: | ---: |
| Open into 10,000 entries | 313.3 | 341.3 |
| Switch to loaded 10,000 entries | 170.6 | 186.3 |
| Switch to loaded five entries | 232.0 | 248.7 |
| Close to the loaded large tab | 156.7 | 190.4 |

| Run | Open (ms) | Switch to large (ms) | Switch to small (ms) | Close (ms) |
| --- | ---: | ---: | ---: | ---: |
| 1 | 318.0 | 180.8 | 228.7 | 173.7 |
| 2 | 312.3 | 173.2 | 248.7 | 158.6 |
| 3 | 315.0 | 173.0 | 228.8 | 150.0 |
| 4 | 341.3 | 168.3 | 231.8 | 174.7 |
| 5 | 317.4 | 165.4 | 232.4 | 156.4 |
| 6 | 310.4 | 172.0 | 240.4 | 190.4 |
| 7 | 310.0 | 173.8 | 224.6 | 145.7 |
| 8 | 336.8 | 164.7 | 236.6 | 149.7 |
| 9 | 311.1 | 174.2 | 245.5 | 157.1 |
| 10 | 318.4 | 164.8 | 232.0 | 178.4 |
| 11 | 312.2 | 168.8 | 232.0 | 154.0 |
| 12 | 315.3 | 173.8 | 226.4 | 169.5 |
| 13 | 328.7 | 182.1 | 245.6 | 190.2 |
| 14 | 323.9 | 165.4 | 227.7 | 165.3 |
| 15 | 314.3 | 186.3 | 231.1 | 149.6 |
| 16 | 304.2 | 167.7 | 248.6 | 149.7 |
| 17 | 307.0 | 165.6 | 233.6 | 150.3 |
| 18 | 306.2 | 186.3 | 240.3 | 171.5 |
| 19 | 307.3 | 169.2 | 229.7 | 151.4 |
| 20 | 309.1 | 166.3 | 223.7 | 153.8 |
