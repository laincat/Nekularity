# Tide design rationale and review guide

English | [简体中文](DESIGN.md) · [Development guide](DEVELOPMENT.en.md)

## Comparing earlier designs

Review [modules and interfaces](ARCHITECTURE.en.md) before reviewing layout and material separately. The table maps the earlier `DESIGN` intent for hierarchy, navigation and library. The next section preserves the material constraints, accessibility goals and references from `LIQUID-GLASS`. Use old images for comparison and verify behavior on the production target at one build.

| Design intent | Review in | Behavior to preserve |
|---|---|---|
| Featured, Search, Library, Activity and Settings | [RootView](../App/RootView.swift) and [TideLayout](../Sources/NekularityKit/TideLayout.swift) | Adapt tabs and rail to available geometry and type. The rail requires width of at least 620 pt and height of at least 500 pt, rising to 640 pt for accessibility sizes. Preserve system navigation, safe areas and window controls in short landscape windows |
| Large artwork, serif title, resume, picks and shelf | [DiscoverView](../App/DiscoverView.swift), [applied home](../App/TidePageAppliedHome.swift) | Keep original block order separate from applied text. Offer a source entry when empty. Keep titles legible on busy images, preserve search terms and results on return and give reading and playback room |
| Collapsible shelf, statistics and batch undo | [TideCollection](../App/TideCollection.swift), [LibraryView](../App/LibraryView.swift) | Support dragging and tapping. Pair coral for reading and teal for watching with labels and percentages. Switch between rings and bars. Removing favorites preserves history. Undo must retain new items |
| Poster deck, stack, press, arrow and panel feedback | [TidePageRenderer](../App/TidePageRenderer.swift), [TidePageEffects](../App/TidePageEffects.swift) | Release below threshold cancels. Keep switching, return and state feedback usable under Reduce Motion. Follow [separate data and permission rules](INTERFACE-PAGES.en.md) for preview and applied pages |

## Liquid Glass and readability

iOS comes first with a shared experience direction for desktop. The earlier “iOS 27 quality” describes visual intent. Deployment still starts at 26. Compare materials on existing surfaces with layout, spacing, corners, fonts, icon identity and copy fixed. Review replacement transport controls, new components or broader layout changes separately.

- Compare native `glassEffect` in `Pill` in [DesignSystem](../App/DesignSystem.swift) and the [player controls](../App/VideoPlayerView.swift). Avoid stacking glass on system navigation. Keep poster badges, verification prompts and loading overlays legible. Avoid extra refraction or dispersion on small or moving surfaces. Preserve comic and video pixels.
- `GlassCard` uses a stable content surface. Keep contrast, focus and semantic colors for forms, errors, long copy and code. Separate themes, layouts and business data. Preserve compatibility with [Theme](../Sources/NekularityKit/Theme/Theme.swift) colors, radius and appearance. Separate light and dark tint, clarity, sampling and optical parameters remain review proposals outside the current schema.
- Check light and dark, busy artwork, Reduce Transparency, Increase Contrast and Reduce Motion. Measure the final composite against targets of at least 4.5∶1 for normal text and 3∶1 for large text and essential controls. Increase surface opacity where needed. Avoid per-frame main-thread video sampling. Tie icon motion to playback, favorites or real loading and preserve accessible names. Measure scrolling, video frame rate and energy separately.

References include [Kubai087’s material ideas](https://x.com/Kubai087), [Apple’s custom view guide](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views) and desktop [MyGo Glass](https://github.com/egoist/mygo/tree/v0.7.3/plugins/glass). Desktop window backgrounds, scene material and web views have separate composition paths. Evaluate CSS first on the web. Avoid treating SVG lenses, RGB dispersion or CSS blur values as equivalent SwiftUI parameters without rendered evidence.

## Review the same scenario

Run `tide-visual` from the [test guide](TESTING.en.md). Compare home, shelf, statistics and expansion with identical data, window, type size and orientation. `TEST_RUNNER_NK_VISUAL_SINGLE_BOOK=1` selects the single-book fixture. Set `TEST_RUNNER_NK_VISUAL_ORIENTATION` to `portrait`, `landscape` or `current`. Record selection, search results, reading position and playback clock across rotation.

See [ScreenCatalog](../scripts/ScreenCatalog.swift) for the full scene inventory. Follow the [app-build capture steps](../.github/workflows/app-build.yml) in an isolated workspace. Use `legacy-capture-project.py` to generate a temporary `Capture/` entry and spec, verify Sources with `check-capture-project.py`, then build and run `legacy-baseline`. After exporting attachments remove only this run’s `Capture/` and `capture.yml` and rerun `xcodegen generate`. Exclude capture entry points from distribution.
