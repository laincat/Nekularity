import NekularityKit
import SwiftUI

/// Hosts an applied declarative page inside the same NavigationStack the home
/// tab already uses. The original board remains one tap away in the studio.
struct TidePageAppliedHome: View {
    let text: TideInterfaceText
    let magpie: MagpieAccounts
    let openLibrary: () -> Void
    let openActivityTab: () -> Void
    let openSettingsTab: () -> Void
    let isSelected: Bool

    @Environment(\.tideTabVisibility) private var tabVisibility
    @Environment(TideInterfaceStore.self) private var interfaces: TideInterfaceStore?

    private var isOfficialHome: Bool {
        text.id == TidePageDocument.officialID && text == interfaces?.official
    }
    @State private var searching = false
    @State private var searchQuery = ""
    @State private var historyPresented = false
    @State private var studio = false
    @State private var downloads = false
    @State private var localComics = false
    @State private var localVideos = false
    @State private var sources = false

    private var actions: TidePageActions {
        TidePageActions(openSearch: { searching = true },
                        openSearchWith: { query in
                            searchQuery = query
                            searching = true
                        },
                        openLibrary: openLibrary,
                        openHistory: { historyPresented = true },
                        openStudio: { studio = true },
                        openDownloads: { downloads = true },
                        openLocalComics: { localComics = true },
                        openLocalVideos: { localVideos = true },
                        openSources: { sources = true },
                        openActivityTab: openActivityTab,
                        openSettingsTab: openSettingsTab)
    }

    var body: some View {
        NavigationStack {
            TideInterfaceRenderer(text: text, interactive: true, actions: actions,
                                  openEditor: { studio = true }, nativeOfficialHome: isOfficialHome)
                .themedPage()
                .toolbar(isOfficialHome ? .hidden : .automatic, for: .navigationBar)
                .toolbar((isOfficialHome && isSelected) || text.presentation?.navigation.hidesTabBar == true ? .hidden : tabVisibility,
                         for: .tabBar)
                .navigationDestination(isPresented: $searching) {
                    let search = SearchView(initialQuery: searchQuery, onSearch: { searchQuery = $0 })
                    if isOfficialHome {
                        search.toolbar(.visible, for: .navigationBar).toolbar(tabVisibility, for: .tabBar)
                    } else {
                        search
                    }
                }
                .navigationDestination(isPresented: $downloads) { DownloadsView() }
                .navigationDestination(isPresented: $localComics) { LocalComicsView() }
                .navigationDestination(isPresented: $localVideos) { VideoView() }
                .navigationDestination(isPresented: $sources) { SourcesView(magpie: magpie) }
                .navigationDestination(isPresented: $historyPresented) {
                    TideResume(reading: true, watching: true, openHistory: {}, timeline: true)
                        .navigationTitle("全部记录")
                        .toolbar(isOfficialHome ? .visible : .automatic, for: .navigationBar)
                }
                .sheet(isPresented: $studio) {
                    NavigationStack {
                        TideInterfaceStudioView()
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("关闭") { studio = false }
                                }
                            }
                    }
                }
        }
    }
}
