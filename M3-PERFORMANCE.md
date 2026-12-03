# M3 performance verification

Measured on December 3, 2026 on an Apple M5 MacBook Pro (Mac17,2) with an internal APFS SSD, macOS 27.2.1 (26B131), and Xcode 27.2 (27B52). All files were generated in temporary directories.

Each same-volume transfer moved 100 mock files between two folders. Cut timing ends at a window capture showing the dimmed state. Paste timing ends at a capture showing the moved rows. Timing begins at XCUITest event synthesis. The signposted capture includes automation and capture overhead, so it gives an upper bound. Every transfer verified all 100 destination files byte-for-byte and confirmed the source folder was empty.

The navigation comparison reused the M2 method and 10,000-entry fixture. It measured Option+Left through the first recorded frame showing both the correct path and sentinel rows. Each series includes the first measured interaction after launch. A test-only timer returned to the starting folder between navigation inputs.

## Results

| Scenario | Median (ms) | Slowest (ms) |
| --- | ---: | ---: |
| M3 Cut through dimmed rows | 180.4 | 275.6 |
| M3 Paste through moved rows | 206.9 | 306.8 |
| M2 Back into 10,000 rows | 202.7 | 223.0 |
| M3 Back into 10,000 rows | 213.8 | 234.0 |

All observed responses met the 400 ms ceiling. The median Paste capture met the 250 ms target. Some capture upper bounds exceeded that target. The navigation median increased by about 11 ms, within the 25% allowance from M2.

## Individual samples

| Run | Cut (ms) | Paste (ms) | M2 Back (ms) | M3 Back (ms) |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 172.4 | 208.7 | 219.0 | 233.0 |
| 2 | 211.9 | 193.7 | 191.7 | 219.7 |
| 3 | 188.1 | 306.5 | 203.7 | 212.7 |
| 4 | 162.4 | 224.3 | 217.0 | 234.0 |
| 5 | 190.3 | 224.9 | 186.3 | 225.0 |
| 6 | 163.9 | 208.7 | 196.3 | 190.3 |
| 7 | 169.8 | 199.9 | 200.0 | 226.7 |
| 8 | 165.6 | 212.6 | 188.7 | 205.0 |
| 9 | 203.6 | 223.9 | 202.0 | 196.3 |
| 10 | 187.0 | 199.5 | 206.3 | 210.3 |
| 11 | 188.9 | 203.6 | 223.0 | 204.7 |
| 12 | 181.7 | 205.1 | 189.0 | 215.3 |
| 13 | 181.3 | 203.9 | 220.3 | 200.0 |
| 14 | 275.6 | 199.6 | 203.3 | 215.0 |
| 15 | 175.0 | 209.6 | 197.0 | 194.7 |
| 16 | 156.1 | 202.6 | 212.0 | 216.7 |
| 17 | 164.0 | 210.5 | 192.7 | 218.3 |
| 18 | 179.4 | 306.8 | 207.3 | 194.3 |
| 19 | 161.3 | 199.5 | 208.7 | 223.7 |
| 20 | 191.7 | 197.7 | 190.7 | 192.7 |
