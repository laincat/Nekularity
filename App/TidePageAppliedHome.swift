import NekularityKit
import SwiftUI

/// Hosts an applied declarative page inside the same NavigationStack the home
/// tab already uses. The original board remains one tap away in the studio.
struct TidePageAppliedHome: View {
    let document: TidePageDocument
    let magpie: MagpieAccounts
    let openLibrary: () -> Void

    @Environment(\.tideTabVisibility) private var tabVisibility
    @State private var searching = false
    @State private var searchQuery = ""
    @State private var historyPresented = false
    @State private var studio = false

    private var actions: TidePageActions {
        TidePageActions(openSearch: { searching = true },
                        openSearchWith: { query in
                            searchQuery = query
                            searching = true
                        },
                        openLibrary: openLibrary,
                        openHistory: { historyPresented = true },
                        openStudio: { studio = true })
    }

    var body: some View {
        NavigationStack {
            TidePageRenderer(document: document, interactive: true, actions: actions)
                .themedPage()
                .toolbar(tabVisibility, for: .tabBar)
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
                .navigationDestination(isPresented: $historyPresented) {
                    TideResume(reading: true, watching: true, openHistory: {}, timeline: true)
                        .navigationTitle("全部记录")
                }
                .sheet(isPresented: $studio) {
                    NavigationStack {
                        TidePageStudioView()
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
