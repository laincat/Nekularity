import Foundation
import NekularityKit
import SwiftUI

/// Keep one TabView alive across rotation and split-window resizing.
struct RootView: View {
    /// Magpie accounts are a plain class, not an Observable one, so they are
    /// passed down rather than put in the SwiftUI environment.
    let magpie: MagpieAccounts
    @Environment(ThemeStore.self) private var themes
    @State private var section = Section.discover

    @State private var window = CGSize.zero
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
        let screen = TideWindowProbe.screenSize
        let nativeWindow = TideWindowProbe.windowSize
        return CGFloat(TideLayout.windowChromeClearance(
            topSafeArea: Double(TideWindowProbe.topSafeArea),
            hasWindowControls: TideWindowProbe.hasSystemWindowControls,
            isTablet: UIDevice.current.userInterfaceIdiom == .pad,
            windowWidth: Double(nativeWindow.width), windowHeight: Double(nativeWindow.height),
            screenWidth: Double(screen.width), screenHeight: Double(screen.height)))
    }
    private var nativeTabVisibility: Visibility {
        wide || chrome.immersive ? .hidden : .automatic
    }
    private var span: CGFloat {
        section == .library ? layout.shelfRail(savedWidth + offset) : layout.homeRail
    }

    private var rail: some View {
        let visible = wide && !chrome.immersive
        let expanded = span > 82
        return VStack(spacing: 12) {
            if visible {
            ViewThatFits(in: .horizontal) {
                if expanded {
                    HStack {
                        Image(systemName: "water.waves").font(.title2.bold())
                        Text("Nekularity").bold()
                    }.fixedSize()
                }
                Image(systemName: "water.waves").font(.title2.bold())
            }
            .foregroundStyle(.tint)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Nekularity")
            .accessibilityIdentifier("tide.rail.brand")
            .padding(.vertical, window.height < 580 ? 4 : 22)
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
            } else {
                Color.clear.accessibilityHidden(true)
            }
        }
        .padding(10).frame(width: span).frame(maxHeight: .infinity)
        .background(themes.active.pageSurface).overlay(alignment: .trailing) { Divider() }
        .overlay(alignment: .bottomTrailing) {
            if visible && section == .library {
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
        // Always mount the same rail view in the first slot. Swapping the slot
        // drops detail's UIKit bar items when a Duo expands; its internal
        // controls are conditionally omitted so compact AX has no rail buttons.
        let showsRail = wide && !chrome.immersive
        HStack(spacing: 0) {
            rail
                .frame(width: showsRail ? span : 0)
                .clipped()
                .allowsHitTesting(showsRail)
                .accessibilityElement(children: showsRail ? .contain : .ignore)
                .accessibilityHidden(!showsRail)
            tabs
        }
        .padding(.top, windowChromeClearance)
        .onGeometryChange(for: CGSize.self) { proxy in
            CGSize(width: proxy.size.width,
                   height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom)
        } action: { window = $0 }
        .background {
            if windowChromeClearance > 0 {
                themes.active.pageSurface.ignoresSafeArea(edges: .top)
            }
        }
        .overlay {
            // Only paint the existing status region. The clock and app name
            // can straddle the sidebar and artwork, even in portrait.
            if section == .discover && !chrome.immersive {
                GeometryReader { proxy in
                    let top = proxy.safeAreaInsets.top
                    if !wide && UIDevice.current.userInterfaceIdiom == .phone {
                        // Keep the artwork behind the clock. Match the system's
                        // foreground polarity without changing the scene theme.
                        let base = scheme == .dark ? Color.black : Color.white
                        LinearGradient(colors: [base.opacity(0.78), base.opacity(0.68), base.opacity(0.58)],
                                       startPoint: .top, endPoint: .bottom)
                            .frame(height: top).offset(y: -top)
                    } else {
                        Color(uiColor: .systemBackground)
                            .frame(height: top).offset(y: -top)
                    }
                }
                .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topLeading) {
            if ProcessInfo.processInfo.environment["NK_TIDE_WINDOW_DIAGNOSTIC"] == "1" {
                #if DEBUG && targetEnvironment(simulator)
                let diagnostic = TideWindowProbe.diagnostic + accessibilityDiagnostic
                #else
                let diagnostic = TideWindowProbe.diagnostic
                #endif
                Text("compensated=\(windowChromeClearance > 0 ? "true" : "false") safeTop=\(String(format: "%.1f", TideWindowProbe.topSafeArea)) clearance=\(String(format: "%.1f", windowChromeClearance)) layoutWindow=\(Int(window.width.rounded()))x\(Int(window.height.rounded())) \(diagnostic)")
                    .font(.caption2).foregroundStyle(.clear).frame(width: 1, height: 1)
                    .accessibilityIdentifier("tide.window.diagnostic")
            }
        }
        .environment(\.tideLayout, layout)
        .environment(\.tideTabVisibility, nativeTabVisibility)
        .environment(chrome)
        .listSectionSpacing(.compact)
        .environment(\.defaultMinListRowHeight, 48)
        .tint(accent)
    }

    #if DEBUG && targetEnvironment(simulator)
    // Read the same environment that drives layout and animation. UIKit's
    // independent readings also come from the app process, never the runner.
    private var accessibilityDiagnostic: String {
        let size: String = switch typeSize {
        case .xSmall: "xSmall"
        case .small: "small"
        case .medium: "medium"
        case .large: "large"
        case .xLarge: "xLarge"
        case .xxLarge: "xxLarge"
        case .xxxLarge: "xxxLarge"
        case .accessibility1: "accessibility1"
        case .accessibility2: "accessibility2"
        case .accessibility3: "accessibility3"
        case .accessibility4: "accessibility4"
        case .accessibility5: "accessibility5"
        @unknown default: "unknown"
        }
        let category: String = switch UIApplication.shared.preferredContentSizeCategory {
        case .large: "large"
        case .accessibilityExtraLarge: "accessibilityExtraLarge"
        default: "other"
        }
        return " dynamicType=\(size) uiCategory=\(category) reduceMotion=\(reduceMotion ? "on" : "off")"
            + " systemMotion=\(UIAccessibility.isReduceMotionEnabled ? "on" : "off")"
    }
    #endif

    private var tabs: some View {
        TabView(selection: $section) {
            ForEach(Section.allCases, id: \.self) { item in
                Tab(item.rawValue, systemImage: item.icon, value: item) {
                    Group {
                        switch item {
                        case .discover:
                            DiscoverView(magpie: magpie,
                                         openLibrary: { section = .library },
                                         openActivityTab: { section = .mine },
                                         openSettingsTab: { section = .settings },
                                         isSelected: section == .discover)
                        case .search:
                            NavigationStack {
                                SearchView().toolbar(nativeTabVisibility, for: .tabBar)
                            }
                        case .library: LibraryView(magpie: magpie)
                        case .mine: MineView()
                        case .settings: SettingsView(magpie: magpie)
                        }
                    }
                }
            }
        }
        // Native tab chrome and page backgrounds draw beyond the safe-area frame.
        // Visibility belongs to each NavigationStack root, not this container:
        // changing it around a pushed screen drops that screen's bar items on Duo.
        .tabViewStyle(.tabBarOnly)
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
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
    var resumeArtwork = false
    @Environment(\.imageLoader) private var loader
    @Environment(SourceLibrary.self) private var library: SourceLibrary?
    @Environment(MediaServerStore.self) private var servers: MediaServerStore?
    @State private var image: CGImage?
    @State private var failed = false

    private struct Request: Equatable {
        let key: ImageLoader.Key
        let maxPixel: Int
        let network: Bool
        let loader: ObjectIdentifier?
    }

    var body: some View {
        let enabled = key.serverID.map { id in servers?.servers.contains { $0.id == id } == true }
            ?? key.permitsNetwork(in: library?.sources ?? [])
        let request = Request(key: key, maxPixel: maxPixel,
                              network: allowNetwork && enabled,
                              loader: loader.map(ObjectIdentifier.init))
        ZStack {
            if let image {
                if let imageLabel {
                    Image(image, scale: 1, label: Text(imageLabel)).resizable().aspectRatio(contentMode: contentMode)
                } else if resumeArtwork {
                    ResumeArtwork(image: Image(decorative: image, scale: 1))
                } else {
                    Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: contentMode)
                }
            } else if failed {
                Image(systemName: failureSymbol).foregroundStyle(.secondary).imageScale(.large)
            } else {
                ProgressView()
            }
        }
        .task(id: request) {
            image = nil
            failed = false
            do {
                let loaded = try await loader?.image(request.key, maxPixel: request.maxPixel, allowNetwork: request.network).image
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
