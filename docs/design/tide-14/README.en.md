# Tide · 14 home layouts

English | [简体中文](README.md) · [Simulator gallery](../README.en.md) · [Fields and state](DATA-CONTRACT.en.md)

Download [tide-14-offline.html](tide-14-offline.html) and open it in a modern browser. The single file embeds scripts, styles and images and blocks network access. Reload to restore the samples. To study the dock in isolation, open the [Neon V3 reference](../v3-demo/tide-v3-minimal-demo-v3.html).

## Try it

1. Open the layout menu with the number at the top or the gear in the lower-left navigation. Use the arrows, `Enter` and `Esc`, or switch directly with `PageUp` / `PageDown`. Each layout remembers scroll position, selection and volume, group or column for each filter combination.
2. Select a type at top left and a source or collection at top right. Recommendations (推荐) include 9 titles and all sources (全部来源) include 10. Search for 云海 at bottom right to see 3 matches, then filter to comics (漫画) for 2. Open search filters and clear the query to see 6 results. Select 显示更多 for the rest.
3. Search for 零点放映 and open the entries from 夜航影视 and 岛上图书. Advancing or starring changes only the selected sample and carries across layouts. Following is read-only. Search is shared across all layouts.
4. In layout 14, choose a source at top right, then swipe or use the arrows to reach the third lane (新更). 夜航影视 shows unknown, 岛上图书 confirms zero, and 晴空漫画 shows two, including the unfollowed 游春记. Changing views preserves arrivals.

## Visual and interaction rules

| Light navigation in V3 | Dark search in V3 |
|:---:|:---:|
| [<img src="../preview/nav.webp" width="184" alt="Expanded navigation over the waterfall">](../preview/nav.webp) | [<img src="../preview/search.webp" width="184" alt="Search results over the poster">](../preview/search.webp) |

- **Hierarchy**　01 uses a dark poster with a fade behind the title. Other layouts place `#0B1F30` ink on light surfaces. Prefer a Song-style serif for display titles and system sans-serif for tools and metadata. Crop images to fit while keeping titles and progress legible.
- **Material**　The V3 `.lg-surface` starts with 10.5 px backdrop blur and 228% saturation. Inner highlights, top reflections and shadows separate controls from content. Keep icon nodes in place throughout press and collapse.
- **Space**　The dock has 20 px side margins, 54 px collapsed circles, a 14 px target gap and a 12 px minimum during transitions. The picker is 44 px tall. Menu targets are at least 44 px high. Respect safe areas above and below. The wide prototype caps content at 650 px. The native iPad adds a sidebar.
- **Motion**　Navigation and search take turns expanding. Users can reverse direction mid-transition. Secondary icons fade as the capsule closes. Reduced motion drops stretching and decorative page turns while retaining position and selection feedback. All dimensions here use CSS pixels.

## Rebuild and verify

Run from the repository root. Building requires only the Python standard library. Verification also needs Playwright, Chromium and Pillow. Initial dependency installation requires network access. Tested with Python 3.15, Playwright 1.66.1 and Pillow 13.0.0.

```sh
python -B docs/design/tide-14/build_tide_14.py
python -m pip install playwright Pillow
python -m playwright install chromium
python -B docs/design/v3-demo/verify_demo_v3.py
python -B docs/design/tide-14/verify_tide_14.py
```

The [builder](build_tide_14.py) combines the V3 HTML with [styles](layouts.css), [in-memory samples](sample_data.js) and [layout interactions](layouts.js), recalculates the CSP script hash and writes only `tide-14-offline.html`. Edit the sources and rebuild the generated page.

The [V3 checks](../v3-demo/verify_demo_v3.py) sample collapse, press and switching frame by frame. The [14-layout checks](verify_tide_14.py) copy the HTML alone to a temporary directory and use offline Chromium at 320×480, 393×852 and 820×1180 to check every layout, image decoding and safe areas. They also cover touch, keyboard, accessibility tree, reduced motion, search, same-title isolation and board states. Output goes under `build/design/`. Gallery prototypes are downscaled WebP copies of the 393×852 captures at double pixel density. Browser tests do not cover native WebKit, real keyboards or physical-device performance.
