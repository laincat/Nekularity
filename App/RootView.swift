import Foundation
import NekularityKit
import SwiftUI

private struct TideWindowMetrics: Equatable {
    let size: CGSize
    let safeTop: CGFloat
}

/// Keep one TabView alive across rotation and split-window resizing.
struct RootView: View {
    /// Magpie accounts are a plain class, not an Observable one, so they are
    /// passed down rather than put in the SwiftUI environment.
    let magpie: MagpieAccounts
    @Environment(ThemeStore.self) private var themes
    @State private var section = Section.discover

    @State private var window = CGSize.zero
    @State private var sceneSafeTop = 0.0
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @AppStorage("tide.railWidth") private var savedWidth = 195.0
    @GestureState private var offset: CGFloat = 0
    @State private var chrome = TideChrome()

    enum Section: String, CaseIterable {
        case discover = "精选", search = "搜索", library = "书架", mine = "足迹", settings = "设置"
        var icon: String {
            switch self {
            case .discover: "house"
            case .search: "magnifyingglass"
            case .library: "books.vertical"
            case .mine: "clock.arrow.circlepath"
            case .settings: "slider.horizontal.3"
            }
        }
    }

    private var accent: Color {
        if themes.active.id == "system" { return scheme == .dark ? Color(red: 0.38, green: 0.88, blue: 0.82) : Color(red: 0.02, green: 0.39, blue: 0.38) }
        return Color(hex: themes.active.accent) ?? .accentColor
    }

    private var layout: TideLayout {
        TideLayout(width: window.width, height: window.height, accessible: typeSize.isAccessibilitySize)
    }
    private var wide: Bool { layout.hasRail }
    private var windowChromeClearance: CGFloat {
        CGFloat(TideLayout.windowChromeClearance(
            topSafeArea: sceneSafeTop,
            hasWindowControls: TideWindowProbe.hasSystemWindowControls))
    }
    private var nativeTabVisibility: Visibility {
        wide || chrome.immersive ? .hidden : .automatic
    }
    private var span: CGFloat {
        section == .library ? layout.shelfRail(savedWidth + offset) : layout.homeRail
    }

    private var rail: some View {
        let expanded = span > 82
        return VStack(spacing: 12) {
            HStack {
                Image(systemName: "water.waves").font(.title2.bold())
                if expanded { Text("Nekularity").bold().lineLimit(1).minimumScaleFactor(0.65) }
            }.foregroundStyle(.tint).padding(.vertical, window.height < 580 ? 4 : 22).accessibilityHidden(true)
            ForEach(Section.allCases, id: \.self) { item in
                if item == .settings { Spacer(minLength: 0) }
                Button { section = item } label: {
                    let layout = expanded ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 5))
                    layout {
                        Image(systemName: item.icon).font(.title3)
                        Text(item.rawValue).font(expanded ? .body : .caption).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .frame(maxWidth: .infinity, minHeight: 58, alignment: expanded ? .leading : .center)
                    .padding(.horizontal, expanded ? 14 : 0)
                    .foregroundStyle(section == item ? accent : Color.secondary)
                    .background(accent.opacity(section == item ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 13))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(item.rawValue)
                .accessibilityIdentifier("tide.tab." + item.rawValue)
                .accessibilityAddTraits(section == item ? .isSelected : [])
            }
        }
        .padding(10).frame(width: span).frame(maxHeight: .infinity)
        .background(themes.active.pageSurface).overlay(alignment: .trailing) { Divider() }
        .overlay(alignment: .bottomTrailing) {
            if section == .library {
                Button { savedWidth = expanded ? 82 : 195 } label: {
                    Image(systemName: "circle.grid.2x2.fill").font(.caption)
                        .frame(width: 26, height: 56).background(.regularMaterial, in: Capsule())
                        .frame(width: 44, height: 60).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityIdentifier("tide.split")
                .accessibilityLabel(expanded ? "收起目录" : "展开目录")
                .highPriorityGesture(DragGesture(minimumDistance: 5, coordinateSpace: .global)
                    .updating($offset) { value, state, _ in state = value.translation.width }
                    .onEnded { savedWidth = layout.shelfRail(savedWidth + $0.translation.width) })
                .padding(.bottom, 85)
            }
        }
        .animation(reduceMotion || offset != 0 ? nil : .easeOut(duration: 0.19), value: savedWidth)
    }

    var body: some View {
        HStack(spacing: 0) {
            if wide && !chrome.immersive { rail }
            tabs
        }
        .onGeometryChange(for: TideWindowMetrics.self) { proxy in
            TideWindowMetrics(size: CGSize(width: proxy.size.width,
                                           height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom),
                              safeTop: proxy.safeAreaInsets.top)
        } action: { metrics in
            window = metrics.size
            sceneSafeTop = Double(metrics.safeTop)
        }
        .padding(.top, windowChromeClearance)
        .background {
            if windowChromeClearance > 0 {
                themes.active.pageSurface.ignoresSafeArea(edges: .top)
            }
        }
        .overlay(alignment: .topLeading) {
            if ProcessInfo.processInfo.environment["NK_TIDE_WINDOW_DIAGNOSTIC"] == "1" {
                let controls = TideWindowProbe.hasSystemWindowControls
                Text("controls=\(controls ? "true" : "false") safeTop=\(String(format: "%.1f", sceneSafeTop)) clearance=\(String(format: "%.1f", windowChromeClearance)) window=\(Int(window.width.rounded()))x\(Int(window.height.rounded())) \(TideWindowProbe.diagnostic)")
                    .font(.caption2).foregroundStyle(.clear).frame(width: 1, height: 1)
                    .accessibilityIdentifier("tide.window.diagnostic")
            }
        }
        .environment(\.tideLayout, layout)
        .environment(chrome)
        .listSectionSpacing(.compact)
        .environment(\.defaultMinListRowHeight, 48)
        .tint(accent)
    }

    private var tabs: some View {
        TabView(selection: $section) {
            ForEach(Section.allCases, id: \.self) { item in
                Tab(item.rawValue, systemImage: item.icon, value: item) {
                    Group {
                        switch item {
                        case .discover: DiscoverView(magpie: magpie, openLibrary: { section = .library })
                        case .search: NavigationStack { SearchView() }
                        case .library: LibraryView(magpie: magpie)
                        case .mine: MineView()
                        case .settings: SettingsView(magpie: magpie)
                        }
                    }
                    // iPad ignores the TabView-level toolbar visibility for its
                    // top tab strip. Keep the policy on each tab's root as well;
                    // both levels share the same rail/immersive state.
                    .toolbar(nativeTabVisibility, for: .tabBar)
                }
            }
        }
        // Native tab chrome and page backgrounds draw beyond the safe-area frame.
        .tabViewStyle(.tabBarOnly)
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        // Keep one visibility state at the shell; child toolbars resolve the same
        // value because iPad does not honour only this outer placement.
        .toolbar(nativeTabVisibility, for: .tabBar)
    }
}

/// A cover or page image loaded through the source's own request rules.
struct SourceImage: View {
    let key: ImageLoader.Key
    var maxPixel = 600
    var contentMode: ContentMode = .fill
    var failureSymbol = "photo"
    var imageLabel: String? = nil
    var allowNetwork = true
    @Environment(\.imageLoader) private var loader
    @Environment(\.displayScale) private var scale
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                if let imageLabel {
                    Image(image, scale: 1, label: Text(imageLabel)).resizable().aspectRatio(contentMode: contentMode)
                } else {
                    Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: contentMode)
                }
            } else if failed {
                Image(systemName: failureSymbol).foregroundStyle(.secondary).imageScale(.large)
            } else {
                ProgressView()
            }
        }
        .task(id: key) {
            image = nil
            failed = false
            do {
                let loaded = try await loader?.image(key, maxPixel: maxPixel, allowNetwork: allowNetwork).image
                guard !Task.isCancelled else { return }
                image = loaded
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
        }
    }
}

extension ThemeAppearance {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
