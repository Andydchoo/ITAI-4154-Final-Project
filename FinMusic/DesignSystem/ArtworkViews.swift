import JellyfinMusicCore
import os
import SwiftUI
import UIKit

/// An item's artwork, sized for the space it's shown in (it measures its own width and
/// asks for the smallest cached size that covers it), with the deterministic placeholder
/// while it loads and when the item has none (or it can't be loaded offline). Loaded lazily:
/// only when the view appears, and the load is cancelled when it scrolls away.
struct ArtworkImage: View {
    @Environment(\.artworkStore) private var store
    @Environment(\.displayScale) private var displayScale
    let item: ArtworkItem
    var systemImage = "music.note"
    var cornerRadius = CornerRadius.artworkSmall
    /// What VoiceOver says once the artwork is shown; nil keeps it hidden (decorative).
    var label: String?
    var circle = false
    @State private var image: UIImage?
    @State private var shownKey: String?
    @State private var width: CGFloat = 0

    private var size: ArtworkRequest.Size? {
        width > 0 ? .fitting(points: Double(width), scale: Double(displayScale)) : nil
    }

    private var shape: AnyShape {
        circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(1, contentMode: .fill)
            } else {
                ArtworkPlaceholder(id: item.itemID, systemImage: systemImage, cornerRadius: 0)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(shape)
        .overlay {
            // A hairline keeps white or black covers from melting into the background.
            if image != nil {
                shape.stroke(.primary.opacity(0.08), lineWidth: 0.5)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement()
        .accessibilityLabel(label ?? "")
        .accessibilityAddTraits(.isImage)
        .accessibilityHidden(label == nil || image == nil)
        // Asks again after playback got a new connection, in case the last attempt failed.
        .task(id: "\(item.itemID)/\(item.tag ?? "")/\(size?.rawValue ?? 0)#\(store?.connectionRevision ?? 0)") {
            guard let size else { return }
            let key = "\(item.itemID)/\(item.tag ?? "")"
            if shownKey != key {
                image = store?.cached(item, size: size)?.image
                shownKey = key
            } else if let sharper = store?.cached(item, size: size)?.image {
                image = sharper
            }
            guard store?.cached(item, size: size) == nil, item.tag != nil,
                  let loaded = await store?.image(for: item, size: size), !Task.isCancelled else { return }
            image = loaded.image
        }
    }
}

/// The song's (album's) artwork; used by the player.
struct TrackArtwork: View {
    let track: Track
    var cornerRadius = CornerRadius.artworkSmall
    var label: String?

    var body: some View {
        ArtworkImage(item: track.artwork, cornerRadius: cornerRadius, label: label)
    }
}

extension Album {
    func artworkView(cornerRadius: CGFloat = CornerRadius.artworkSmall, label: String? = nil) -> ArtworkImage {
        ArtworkImage(item: artwork, cornerRadius: cornerRadius, label: label)
    }
}

extension Artist {
    var artworkView: ArtworkImage {
        ArtworkImage(item: artwork, systemImage: "music.microphone", circle: true)
    }
}

extension Playlist {
    var artworkView: ArtworkImage {
        ArtworkImage(item: artwork, systemImage: "music.note.list")
    }
}
