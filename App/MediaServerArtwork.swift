import NekularityKit
import SwiftUI
import UIKit

/// Only a live media store may resolve a server poster. A replacement store,
/// changed session or different row gets fresh view state before its task starts.
struct MediaServerArtwork: View {
    let serverID: String
    let itemID: String
    @Environment(MediaServerStore.self) private var servers

    private struct Request: Hashable {
        let owner: ObjectIdentifier
        let session: UUID?
        let serverID: String
        let itemID: String
    }

    var body: some View {
        let request = Request(owner: ObjectIdentifier(servers), session: servers.artworkSession(for: serverID),
                              serverID: serverID, itemID: itemID)
        Poster(request: request, store: servers)
            .id(request)
            .accessibilityHidden(true)
    }

    private struct Poster: View {
        let request: Request
        let store: MediaServerStore
        @State private var image: UIImage?

        var body: some View {
            Rectangle().fill(.secondary.opacity(0.15)).overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "film").foregroundStyle(.secondary)
                }
            }
            .clipped()
            .task {
                guard let session = request.session else { return }
                let device = ProcessInfo.processInfo.environment["NK_MEDIA_DEVICE"] ?? "nekularity-ios"
                guard let data = try? await store.artwork(serverID: request.serverID, itemID: request.itemID,
                                                          client: .live(deviceID: device)),
                      !Task.isCancelled, store.artworkSession(for: request.serverID) == session else { return }
                image = UIImage(data: data)
            }
        }
    }
}
