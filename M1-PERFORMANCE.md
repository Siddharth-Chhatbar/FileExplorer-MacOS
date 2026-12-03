# M1 performance verification

Measured the original M1 build at `752d697` on the Apple M5 MacBook Pro (Mac17,2) with macOS 27.2.1, Xcode 27.2, and the internal APFS SSD. The fixture contained a 10,000-entry directory, a small directory, and a nested subfolder, all generated under a temporary root.

XCUITest supplied window coordinates and the Escape keystrokes. A test build posted the other mouse and key events to its own window, recorded input timestamps and app signposts, and checked the expected directory, selection, error, and sort state. The first confirming XCUITest video frame supplies the visible response bound. Each series includes its first measured interaction after launch.

All 220 responses met the 400 ms ceiling. Path focus and name sorting exceeded the 100 ms local interaction target.

| Interaction | Median (ms) | Slowest (ms) |
| --- | ---: | ---: |
| Sidebar | 208.8 | 263.1 |
| Back | 212.1 | 232.7 |
| Forward | 220.5 | 258.4 |
| Parent | 201.5 | 215.4 |
| Path submission | 273.5 | 307.3 |
| Path focus | 164.6 | 203.1 |
| Path typing | 71.4 | 88.2 |
| Path error | 73.9 | 95.9 |
| Escape | 59.6 | 79.9 |
| Selection | 74.4 | 96.4 |
| Name sorting | 338.7 | 358.8 |

## Navigation samples (ms)

| Run | Sidebar | Back | Forward | Parent | Path submission |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1 | 263.1 | 227.8 | 218.1 | 193.7 | 269.0 |
| 2 | 199.4 | 201.6 | 220.6 | 195.6 | 307.3 |
| 3 | 208.7 | 232.7 | 258.4 | 201.3 | 273.6 |
| 4 | 202.8 | 208.7 | 225.3 | 201.3 | 272.1 |
| 5 | 220.6 | 205.1 | 217.4 | 196.9 | 273.0 |
| 6 | 218.2 | 209.7 | 235.9 | 199.4 | 279.7 |
| 7 | 207.6 | 212.1 | 239.4 | 210.6 | 261.8 |
| 8 | 229.2 | 215.3 | 241.6 | 215.4 | 286.6 |
| 9 | 200.1 | 208.8 | 219.7 | 210.6 | 280.7 |
| 10 | 208.8 | 212.2 | 221.7 | 203.8 | 276.3 |
| 11 | 201.2 | 207.0 | 222.5 | 199.1 | 271.5 |
| 12 | 201.3 | 225.4 | 218.3 | 201.6 | 279.6 |
| 13 | 220.6 | 209.2 | 218.8 | 207.0 | 283.7 |
| 14 | 216.9 | 222.5 | 227.1 | 211.3 | 283.2 |
| 15 | 203.7 | 207.7 | 217.4 | 199.2 | 273.3 |
| 16 | 231.0 | 214.1 | 220.4 | 201.4 | 271.5 |
| 17 | 209.2 | 212.0 | 216.4 | 194.9 | 271.9 |
| 18 | 204.3 | 212.4 | 216.4 | 215.4 | 278.1 |
| 19 | 208.8 | 209.6 | 232.5 | 208.8 | 260.8 |
| 20 | 208.8 | 217.2 | 208.9 | 208.8 | 270.9 |

## Editing and selection samples (ms)

| Run | Path focus | Path typing | Path error | Escape | Selection | Name sorting |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 188.8 | 54.3 | 80.1 | 54.9 | 96.4 | 358.8 |
| 2 | 164.8 | 76.2 | 50.4 | 59.1 | 71.8 | 344.4 |
| 3 | 130.4 | 76.7 | 74.9 | 53.7 | 66.9 | 335.9 |
| 4 | 203.1 | 73.8 | 69.0 | 58.0 | 74.5 | 342.0 |
| 5 | 140.6 | 57.2 | 65.2 | 71.6 | 69.8 | 333.6 |
| 6 | 163.7 | 82.8 | 74.3 | 53.1 | 80.5 | 333.6 |
| 7 | 183.7 | 88.2 | 81.7 | 74.8 | 80.8 | 342.1 |
| 8 | 163.7 | 58.2 | 62.5 | 55.0 | 70.6 | 338.7 |
| 9 | 136.7 | 52.7 | 55.9 | 79.9 | 75.2 | 350.8 |
| 10 | 164.4 | 81.8 | 85.2 | 55.0 | 69.1 | 339.5 |
| 11 | 187.0 | 66.8 | 71.9 | 63.3 | 75.3 | 329.3 |
| 12 | 167.5 | 77.8 | 79.4 | 57.3 | 75.3 | 331.4 |
| 13 | 201.1 | 51.8 | 95.4 | 67.4 | 92.1 | 338.7 |
| 14 | 193.9 | 80.1 | 87.9 | 59.5 | 70.8 | 338.0 |
| 15 | 191.1 | 59.9 | 95.9 | 63.3 | 75.6 | 353.7 |
| 16 | 134.8 | 75.7 | 73.2 | 71.6 | 83.7 | 333.6 |
| 17 | 163.0 | 70.8 | 73.6 | 59.9 | 69.6 | 328.5 |
| 18 | 138.8 | 72.1 | 78.5 | 54.0 | 74.2 | 339.5 |
| 19 | 155.8 | 47.3 | 73.0 | 67.4 | 69.5 | 336.3 |
| 20 | 185.7 | 65.7 | 66.0 | 59.8 | 74.3 | 342.0 |
