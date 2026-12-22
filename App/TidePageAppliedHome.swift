import NekularityKit
import SwiftUI

/// Hosts an applied declarative page inside the same NavigationStack the home
/// tab already uses. The original board remains one tap away in the studio.
struct TidePageAppliedHome: View {
    let text: TideInterfaceText
    let magpie: MagpieAccounts
    let openLibrary: () -> Void

    @Environment(\.tideTabVisibility) private var tabVisibility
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
                        openSources: { sources = true })
    }

    var body: some View {
        NavigationStack {
            TideInterfaceRenderer(text: text, interactive: true, actions: actions)
                .themedPage()
                .toolbar(text.presentation?.navigation.hidesTabBar == true ? .hidden : tabVisibility,
                         for: .tabBar)
                .overlay(alignment: .topTrailing) {
                    Button {
                        studio = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.callout.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .padding(.trailing, 12)
                    .padding(.top, 6)
                    .accessibilityLabel("编辑界面")
                    .accessibilityIdentifier("interface.openStudio")
                }
                .navigationDestination(isPresented: $searching) {
                    SearchView(initialQuery: searchQuery,
                               onSearch: { searchQuery = $0 })
                }
                .navigationDestination(isPresented: $downloads) { DownloadsView() }
                .navigationDestination(isPresented: $localComics) { LocalComicsView() }
                .navigationDestination(isPresented: $localVideos) { VideoView() }
                .navigationDestination(isPresented: $sources) { SourcesView(magpie: magpie) }
                .navigationDestination(isPresented: $historyPresented) {
                    TideResume(reading: true, watching: true, openHistory: {}, timeline: true)
                        .navigationTitle("全部记录")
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
