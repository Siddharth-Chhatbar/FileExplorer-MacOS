# M3a performance verification

Measured on December 3, 2026 on the same Apple M5 MacBook Pro and internal APFS SSD as M3, using macOS 27.2.1 and Xcode 27.2. All fixtures were generated in temporary folders.

Twenty live runs staged the same 600 MB mock file. A temporary test build slowed copy callbacks to make the active state reproducible. Progress timing starts at the 500 ms eligibility point, and Back timing starts at key synthesis. Both end at signposted window captures that show the expected state. These captures give conservative bounds that include capture overhead.

Cancel timing uses the recorded mouse release and the first video frame showing acknowledgment or the strip clearing. A separate poll recorded when staging disappeared. Each run confirmed that the destination was empty after cancellation. The test checked the original payload byte-for-byte after the runs.

Separate live mock runs exercised an 80 MB copy delayed past 2 seconds and a move canceled between atomic item moves. The latter kept completed destination items and pending originals. The progress and error strip bounds matched the detail pane above the path without extending into the sidebar.

The navigation comparison reused the M3 10,000-entry fixture and first-confirmed-frame method. Each series includes the first measured interaction after launch. All observed responses met the 400 ms ceiling, and the navigation median stayed within the allowed change from M3.

## Results

| Scenario | Median (ms) | Slowest (ms) |
| --- | ---: | ---: |
| Progress after eligibility | 271.1 | 283.8 |
| Back during copy | 151.6 | 158.7 |
| Cancel acknowledgment | 90.2 | 123.7 |
| Staging cleanup after Cancel | 94.7 | 134.0 |
| M3 Back into 10,000 entries | 213.8 | 234.0 |
| M3a Back into 10,000 entries | 194.8 | 228.0 |

## Individual samples

| Run | Progress (ms) | Active Back (ms) | Cancel (ms) | Cleanup (ms) | M3 Back (ms) | M3a Back (ms) |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 279.3 | 152.5 | 123.7 | 134.0 | 233.0 | 228.0 |
| 2 | 258.6 | 151.4 | 105.3 | 123.1 | 219.7 | 190.0 |
| 3 | 275.3 | 156.9 | 82.3 | 104.8 | 212.7 | 184.0 |
| 4 | 238.7 | 151.4 | 97.7 | 99.9 | 234.0 | 180.7 |
| 5 | 260.8 | 151.7 | 49.3 | 52.1 | 225.0 | 188.0 |
| 6 | 276.3 | 156.9 | 82.3 | 92.1 | 190.3 | 199.3 |
| 7 | 271.5 | 151.6 | 30.3 | 32.4 | 226.7 | 177.7 |
| 8 | 283.8 | 152.9 | 81.0 | 89.3 | 205.0 | 200.7 |
| 9 | 264.8 | 158.7 | 98.0 | 96.7 | 196.3 | 199.3 |
| 10 | 152.6 | 142.5 | 98.0 | 121.7 | 210.3 | 183.3 |
| 11 | 277.6 | 145.8 | 89.0 | 108.9 | 204.7 | 206.7 |
| 12 | 268.3 | 150.0 | 106.3 | 88.7 | 215.3 | 203.3 |
| 13 | 257.7 | 153.6 | 97.0 | 104.0 | 200.0 | 183.7 |
| 14 | 270.7 | 147.4 | 90.7 | 80.9 | 215.0 | 190.3 |
| 15 | 275.5 | 147.5 | 115.0 | 118.5 | 194.7 | 210.0 |
| 16 | 276.0 | 157.7 | 39.7 | 38.5 | 216.7 | 201.3 |
| 17 | 278.6 | 150.8 | 57.0 | 97.4 | 218.3 | 214.3 |
| 18 | 267.1 | 155.0 | 89.7 | 92.6 | 194.3 | 222.7 |
| 19 | 265.9 | 157.6 | 59.3 | 59.0 | 223.7 | 188.7 |
| 20 | 276.1 | 151.3 | 99.3 | 89.1 | 192.7 | 189.7 |
