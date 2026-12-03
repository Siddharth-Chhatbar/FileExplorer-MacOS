# M2 performance verification

Measured on December 3, 2026 using an Apple M5 MacBook Pro (Mac17,2), its internal APFS SSD, macOS 27.2.1 (26B131), and Xcode 27.2 (27B52). The M1 comparison used the source at `752d697`.

All runs used generated files in temporary folders. The navigation comparison used Option+Left from B into A with 10,000 entries and the same fixture in both builds. A test-only timer returned to B between measured inputs. Each series starts with the first measured interaction of its kind after launch. The filesystem cache could be warm from setup and earlier samples.

For the navigation comparison, the timer started at XCUITest’s event synthesis and ended at the first recorded frame containing both A’s path and its sentinel rows. These are observations at the recording’s frame cadence. For the error strip and navigation during copy, XCUITest timing and signposted window captures give upper bounds that include capture overhead. Each image showed the expected strip or the expected path and rows.

The copy fixture contained a 100 MB generated file and 10,000 empty entries. The destination folder was still unpublished after every measured Back capture. Publication was polled separately after Paste, and the test verified the destination payload bytes and entry count on every run.

## Results

| Scenario | Median (ms) | Slowest (ms) |
| --- | ---: | ---: |
| M1 Back into 10,000 rows | 192.5 | 223.7 |
| M2 Back into 10,000 rows | 202.7 | 223.0 |
| M2 collision error strip | 140.0 | 248.4 |
| M2 Back during copy | 95.8 | 115.0 |
| M2 copy publication | 1128.8 | 1404.3 |

Every visible response met the 400 ms ceiling. Every collision error strip capture met the 250 ms target. The median for M2 Back into 10,000 rows was about 10 ms above M1, within the allowed 50 ms difference. Publication is a separate completion measure.

## Individual samples

| Run | M1 Back (ms) | M2 Back (ms) | Error strip (ms) | Back during copy (ms) | Publication (ms) |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 223.7 | 219.0 | 149.6 | 115.0 | 1109.4 |
| 2 | 195.7 | 191.7 | 248.4 | 97.1 | 1127.1 |
| 3 | 195.7 | 203.7 | 134.9 | 95.6 | 1125.1 |
| 4 | 193.0 | 217.0 | 142.7 | 93.4 | 1130.4 |
| 5 | 174.0 | 186.3 | 123.8 | 94.8 | 1085.1 |
| 6 | 183.3 | 196.3 | 123.0 | 88.3 | 1188.5 |
| 7 | 180.7 | 200.0 | 144.6 | 97.7 | 1109.7 |
| 8 | 184.7 | 188.7 | 140.0 | 97.2 | 1121.0 |
| 9 | 202.0 | 202.0 | 150.4 | 94.0 | 1127.2 |
| 10 | 213.3 | 206.3 | 140.9 | 91.6 | 1141.2 |
| 11 | 200.0 | 223.0 | 129.1 | 102.7 | 1180.9 |
| 12 | 173.7 | 189.0 | 140.0 | 92.3 | 1126.0 |
| 13 | 179.7 | 220.3 | 142.3 | 90.3 | 1146.9 |
| 14 | 197.0 | 203.3 | 153.8 | 101.9 | 1404.3 |
| 15 | 192.0 | 197.0 | 139.7 | 97.1 | 1142.9 |
| 16 | 197.3 | 212.0 | 146.1 | 90.1 | 1153.0 |
| 17 | 175.0 | 192.7 | 138.2 | 100.4 | 1124.7 |
| 18 | 180.0 | 207.3 | 136.0 | 90.7 | 1145.9 |
| 19 | 185.3 | 208.7 | 134.5 | 96.1 | 1192.2 |
| 20 | 198.0 | 190.7 | 133.6 | 102.7 | 1125.4 |
