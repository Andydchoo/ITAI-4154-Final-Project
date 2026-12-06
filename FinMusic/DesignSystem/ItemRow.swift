import SwiftUI

/// A list row for a library item: its artwork, a title with an optional subtitle and detail
/// line, and anything trailing (a download state, nothing). Rows with their own layout
/// (songs with a track number or duration, transfers with a progress bar) stay separate.
struct ItemRow<Artwork: View, Trailing: View>: View {
    let title: String
    let subtitle: String?
    let detail: String?
    let artworkWidth: CGFloat
    /// A headline title, for the search's top hit.
    let prominent: Bool
    let artwork: Artwork
    let trailing: Trailing

    init(_ title: String, subtitle: String? = nil, detail: String? = nil, artworkWidth: CGFloat = ArtworkSize.row,
         prominent: Bool = false, @ViewBuilder artwork: () -> Artwork, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.detail = detail
        self.artworkWidth = artworkWidth
        self.prominent = prominent
        self.artwork = artwork()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: Spacing.medium) {
            artwork
                .frame(width: artworkWidth)
            VStack(alignment: .leading) {
                Text(title)
                    .font(prominent ? .headline : .body)
                    .adaptiveLineLimit()
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Palette.secondaryText)
                        .adaptiveLineLimit()
                }
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(Palette.secondaryText)
                        .adaptiveLineLimit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .accessibilityElement(children: .combine)
    }
}

extension ItemRow where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil, detail: String? = nil, artworkWidth: CGFloat = ArtworkSize.row,
         prominent: Bool = false, @ViewBuilder artwork: () -> Artwork) {
        self.init(title, subtitle: subtitle, detail: detail, artworkWidth: artworkWidth, prominent: prominent,
                  artwork: artwork, trailing: { EmptyView() })
    }
}

/// A binding that is true while `value` is set, for alerts and dialogs driven by an optional.
func isShowing<T>(_ value: Binding<T?>) -> Binding<Bool> {
    Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
}
