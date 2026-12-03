# M9 Quick Look performance

Measured on the Apple M5 MacBook Pro with macOS 27.2.1 and Xcode 27.2. Each series used a generated fixture in a temporary folder and included its first preview after app launch. The app posted Space to the browser window and recorded an input signpost. The first video frame with the preview content in the Quick Look panel supplied the response time. Each run then closed Quick Look and checked the original selection and browser focus.

All 40 visible responses met the 400 ms ceiling.

| Fixture | Median (ms) | Slowest (ms) |
| --- | ---: | ---: |
| PNG | 213.3 | 399.0 |
| PDF | 229.3 | 365.4 |

| Run | PNG (ms) | PDF (ms) |
| --- | ---: | ---: |
| 1 | 399.0 | 365.4 |
| 2 | 203.4 | 236.0 |
| 3 | 220.1 | 239.8 |
| 4 | 206.4 | 225.4 |
| 5 | 214.2 | 244.5 |
| 6 | 243.7 | 247.6 |
| 7 | 212.4 | 230.4 |
| 8 | 211.8 | 214.8 |
| 9 | 212.4 | 245.2 |
| 10 | 195.4 | 228.1 |
| 11 | 228.0 | 225.4 |
| 12 | 197.3 | 242.4 |
| 13 | 227.5 | 214.7 |
| 14 | 208.2 | 232.0 |
| 15 | 215.0 | 243.6 |
| 16 | 226.7 | 215.7 |
| 17 | 201.2 | 211.5 |
| 18 | 217.4 | 223.7 |
| 19 | 201.7 | 212.8 |
| 20 | 224.9 | 221.8 |
