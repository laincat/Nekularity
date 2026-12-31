# Tide · Neon minimal liquid glass V3

English | [简体中文](README.md)

[Official design reference, public copy](v3-demo/tide-v3-minimal-demo-v3.html) · [Offline demo of 14 layouts](tide-14/tide-14-offline.html) · [Controls and reproduction](tide-14/README.en.md) · [Data and state rules](tide-14/DATA-CONTRACT.en.md)

**Use V3 to study motion and the 14-layout demo to explore every layout.** On GitHub, open either HTML file, choose **Download raw file**, then open the saved file in a browser. Each runs offline on its own. The four dots in V3 select 01, 02, 03 and 09. In the full demo, select the number at the top or press `PageUp` / `PageDown`.

## All 14 layouts

Open an image to enlarge it. The browser prototype uses a fictitious catalog. The two native app columns show the 山海书房 test library in Simulator on 2026-12-29. Compare composition, controls and information hierarchy. Titles, counts, progress and available fields vary by dataset.

| Layout | Prototype | iPhone portrait | iPad landscape |
|---|:---:|:---:|:---:|
| **01**<br>Cinema poster | [<img src="preview/01.webp" height="192" alt="Prototype Cinema poster">](preview/01.webp) | [<img src="native/iphone-01.webp" height="192" alt="iPhone Cinema poster">](native/iphone-01.webp) | [<img src="native/ipad-01.webp" height="192" alt="iPad Cinema poster">](native/ipad-01.webp) |
| **02**<br>Stacked deck | [<img src="preview/02.webp" height="192" alt="Prototype Stacked deck">](preview/02.webp) | [<img src="native/iphone-02.webp" height="192" alt="iPhone Stacked deck">](native/iphone-02.webp) | [<img src="native/ipad-02.webp" height="192" alt="iPad Stacked deck">](native/ipad-02.webp) |
| **03**<br>Waterfall | [<img src="preview/03.webp" height="192" alt="Prototype Waterfall">](preview/03.webp) | [<img src="native/iphone-03.webp" height="192" alt="iPhone Waterfall">](native/iphone-03.webp) | [<img src="native/ipad-03.webp" height="192" alt="iPad Waterfall">](native/ipad-03.webp) |
| **04**<br>Comic panels | [<img src="preview/04.webp" height="192" alt="Prototype Comic panels">](preview/04.webp) | [<img src="native/iphone-04.webp" height="192" alt="iPhone Comic panels">](native/iphone-04.webp) | [<img src="native/ipad-04.webp" height="192" alt="iPad Comic panels">](native/ipad-04.webp) |
| **05**<br>Timeline | [<img src="preview/05.webp" height="192" alt="Prototype Timeline">](preview/05.webp) | [<img src="native/iphone-05.webp" height="192" alt="iPhone Timeline">](native/iphone-05.webp) | [<img src="native/ipad-05.webp" height="192" alt="iPad Timeline">](native/ipad-05.webp) |
| **06**<br>Magazine | [<img src="preview/06.webp" height="192" alt="Prototype Magazine">](preview/06.webp) | [<img src="native/iphone-06.webp" height="192" alt="iPhone Magazine">](native/iphone-06.webp) | [<img src="native/ipad-06.webp" height="192" alt="iPad Magazine">](native/ipad-06.webp) |
| **07**<br>Filmstrips | [<img src="preview/07.webp" height="192" alt="Prototype Filmstrips">](preview/07.webp) | [<img src="native/iphone-07.webp" height="192" alt="iPhone Filmstrips">](native/iphone-07.webp) | [<img src="native/ipad-07.webp" height="192" alt="iPad Filmstrips">](native/ipad-07.webp) |
| **08**<br>Calendar | [<img src="preview/08.webp" height="192" alt="Prototype Calendar">](preview/08.webp) | [<img src="native/iphone-08.webp" height="192" alt="iPhone Calendar">](native/iphone-08.webp) | [<img src="native/ipad-08.webp" height="192" alt="iPad Calendar">](native/ipad-08.webp) |
| **09**<br>Book spines | [<img src="preview/09.webp" height="192" alt="Prototype Book spines">](preview/09.webp) | [<img src="native/iphone-09.webp" height="192" alt="iPhone Book spines">](native/iphone-09.webp) | [<img src="native/ipad-09.webp" height="192" alt="iPad Book spines">](native/ipad-09.webp) |
| **10**<br>Cover ring | [<img src="preview/10.webp" height="192" alt="Prototype Cover ring">](preview/10.webp) | [<img src="native/iphone-10.webp" height="192" alt="iPhone Cover ring">](native/iphone-10.webp) | [<img src="native/ipad-10.webp" height="192" alt="iPad Cover ring">](native/ipad-10.webp) |
| **11**<br>Hardcover album | [<img src="preview/11.webp" height="192" alt="Prototype Hardcover album">](preview/11.webp) | [<img src="native/iphone-11.webp" height="192" alt="iPhone Hardcover album">](native/iphone-11.webp) | [<img src="native/ipad-11.webp" height="192" alt="iPad Hardcover album">](native/ipad-11.webp) |
| **12**<br>Photo wall | [<img src="preview/12.webp" height="192" alt="Prototype Photo wall">](preview/12.webp) | [<img src="native/iphone-12.webp" height="192" alt="iPhone Photo wall">](native/iphone-12.webp) | [<img src="native/ipad-12.webp" height="192" alt="iPad Photo wall">](native/ipad-12.webp) |
| **13**<br>Index | [<img src="preview/13.webp" height="192" alt="Prototype Index">](preview/13.webp) | [<img src="native/iphone-13.webp" height="192" alt="iPhone Index">](native/iphone-13.webp) | [<img src="native/ipad-13.webp" height="192" alt="iPad Index">](native/ipad-13.webp) |
| **14**<br>Series board | [<img src="preview/14.webp" height="192" alt="Prototype Series board">](preview/14.webp) | [<img src="native/iphone-14.webp" height="192" alt="iPhone Series board">](native/iphone-14.webp) | [<img src="native/ipad-14.webp" height="192" alt="iPad Series board">](native/ipad-14.webp) |

## Native capture builds

The captures used Xcode 27.3 (27C47) and the iOS 27.3 Simulator runtime (24C64). Short commit IDs identify the development builds used for capture. Images were downscaled proportionally and encoded as WebP without metadata. These builds span several revisions and do not establish the behavior of a current release.

| Device | Layouts | Capture build and detail |
|---|---|---|
| iPhone 17e | All except 08 | `199b64bb`, portrait at default text size |
| iPad Air 11-inch (M4) | All except 01, 02, 06 and 08 | `fa95e5a1`, landscape sidebar and content |
| iPad Air 11-inch (M4) | 01, 02, 06 | `9f1237d4`, wraparound, neighbors on both sides and white numbering on dark art |
| Both | 08 | `1be13adf`, equal columns and readable progress with unknown dates preserved |

## New arrivals on the board

Arrivals cover the entire shelf, including titles the reader does not follow. This separate controlled comic test ran on an iPhone 17 Pro simulator (iOS 27.3) with a client based on `68f47433` plus Tide, shelf integration and board position fixes, and Core `adb4a579`. The last screen shows one affected work and one new chapter. Those counts are independent.

| No reliable catalog yet | Baseline established, zero arrivals | One new chapter in an unfollowed shelf title |
|:---:|:---:|:---:|
| [<img src="native/arrival-unknown.webp" height="285" alt="Unknown">](native/arrival-unknown.webp) | [<img src="native/arrival-baseline.webp" height="285" alt="Confirmed zero">](native/arrival-baseline.webp) | [<img src="native/arrival-positive.webp" height="285" alt="One updated work">](native/arrival-positive.webp) |

## Reference and artwork

Neon V3 is the sole visual and motion reference. The extended demo shares its glass, press feedback and dock animation. Switching interfaces changes presentation only. Following and finished views show existing records. Dates, schedules, previews and page turns use in-memory examples. Simulator captures cannot establish physical-device behavior, VoiceOver speech, service availability or performance.

The public copy keeps V3 layout and interactions. Eight bitmaps with unconfirmed redistribution rights were replaced with [repository test illustrations](../../UITests/Fixtures/media/), `visual-coast.jpg` and `visual-cover-1/2/3/5/6/7/8.jpg`, cropped to the original frames and embedded. Two covers and the controls retain the original inline SVG. Fonts come from the system. The design files use the [repository license](../../LICENSE). No third-party fonts, icon packs or user data are bundled.
