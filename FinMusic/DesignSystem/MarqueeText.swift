import SwiftUI

/// One line of text. When it doesn't fit, it waits, then scrolls slowly to the left until a
/// second copy is back at the start, waits again, and repeats. Text that fits doesn't move. It
/// scrolls with Reduce Motion on as well, so long names stay readable (a deliberate choice).
/// VoiceOver reads the text once.
struct MarqueeText: View {
    let text: String
    @State private var textWidth: CGFloat = 0
    @State private var boxWidth: CGFloat = 0

    private static let gap: CGFloat = 40

    private struct Run: Hashable {
        var text: String
        var distance: CGFloat
    }

    var body: some View {
        let scrolls = textWidth > boxWidth + 1
        Text(text)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(scrolls ? 0 : 1)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { boxWidth = $0 }
            .background(alignment: .leading) {
                Text(text)
                    .fixedSize()
                    .hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }
            }
            .overlay(alignment: .leading) {
                if scrolls {
                    // A new text gets a new scroller that starts at rest. Reusing one let the
                    // old text's scroll animation run on over the reset, so a new artist
                    // started off to the right, blank, and slid in (seen on the iPhone).
                    let run = Run(text: text, distance: textWidth + Self.gap)
                    MarqueeScroller(text: text, gap: Self.gap, distance: run.distance)
                        .id(run)
                }
            }
            .accessibilityRepresentation { Text(text) }
    }
}

/// The scrolling copy of a `MarqueeText` line that doesn't fit: two copies side by side,
/// moving left by `distance` (one text and the gap), then jumping back unseen.
private struct MarqueeScroller: View {
    let text: String
    let gap: CGFloat
    let distance: CGFloat
    @State private var offset: CGFloat = 0

    /// Points per second: a casual reading speed (28 pt/s with a 2.5 s pause felt slow), with
    /// time to read the start before it moves (5 s).
    private static let speed: CGFloat = 34
    private static let pause: Duration = .seconds(5)
    private static let fade: CGFloat = 10

    var body: some View {
        // Sized to the line's box (the reader takes the proposed size) and clipped to it: a
        // mask alone let the wider text draw over the buttons beside it.
        GeometryReader { _ in
            HStack(spacing: gap) {
                Text(text)
                Text(text)
            }
            .fixedSize()
            .offset(x: offset)
        }
        .clipped()
        .mask(edgeFade)
        .task { await scroll() }
    }

    /// The right edge always fades; the left one only once the text has moved.
    private var edgeFade: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: offset < 0 ? Self.fade : 0)
            Rectangle()
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: Self.fade)
        }
    }

    private func scroll() async {
        let duration = Double(distance / Self.speed)
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.pause)
            guard !Task.isCancelled else { return }
            withAnimation(.linear(duration: duration)) { offset = -distance }
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            // The second copy is now where the first started: jump back unseen.
            var reset = Transaction()
            reset.disablesAnimations = true
            withTransaction(reset) { offset = 0 }
        }
    }
}
