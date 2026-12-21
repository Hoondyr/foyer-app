import Core
import SwiftUI

/// A poster (2:3 by default) that loads through `ImageLoader` at display resolution.
/// Either a fixed width, or as wide as the space it's given (for grid cards).
public struct PosterView: View {
    private let source: ImageSource?
    private let fixedWidth: CGFloat?
    private let aspectRatio: CGFloat

    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?
    @State private var measuredWidth: CGFloat = 0
    /// The pixel size the shown image was loaded at, so a card that grows loads it sharper.
    @State private var loadedPixels: Int?
    @State private var loadedSource: ImageSource?

    public init(source: ImageSource?, width: CGFloat, aspectRatio: CGFloat = 2.0 / 3.0) {
        self.source = source
        self.fixedWidth = width
        self.aspectRatio = aspectRatio
    }

    /// Fills the width it's offered.
    public init(source: ImageSource?, aspectRatio: CGFloat = 2.0 / 3.0) {
        self.source = source
        self.fixedWidth = nil
        self.aspectRatio = aspectRatio
    }

    private var width: CGFloat { fixedWidth ?? measuredWidth }

    /// Loads again when the source changes or the poster's pixel size changes. The task
    /// itself skips a load when the image it has is already sharp enough.
    private struct LoadKey: Hashable {
        let source: ImageSource?
        let pixels: Int
    }

    private var wantedPixels: Int { PosterSizing.pixels(width: width, aspectRatio: aspectRatio, scale: displayScale) }

    public var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            } else {
                Image(systemName: "photo")
                    .foregroundStyle(.tertiary)
            }
        }
        .modifier(PosterFrame(fixedWidth: fixedWidth, aspectRatio: aspectRatio, measuredWidth: $measuredWidth))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityHidden(true)
        .task(id: LoadKey(source: source, pixels: wantedPixels)) {
            if fixedWidth == nil, width == 0 { return }
            let pixels = wantedPixels
            if source != loadedSource {
                image = nil
                loadedPixels = nil
                loadedSource = source
            }
            guard let source, PosterSizing.needsSharper(loaded: loadedPixels, wanted: pixels) else { return }
            if let loaded = try? await ImageLoader.shared.image(for: source, maxPixelSize: pixels) {
                loadedPixels = pixels
                // A sharper copy of the same poster swaps in without a fade.
                if image == nil {
                    withAnimation(.easeIn(duration: 0.15)) { image = loaded }
                } else {
                    image = loaded
                }
            }
        }
    }
}

/// A fixed frame, or the offered width at the poster's aspect ratio, reporting that width.
private struct PosterFrame: ViewModifier {
    let fixedWidth: CGFloat?
    let aspectRatio: CGFloat
    @Binding var measuredWidth: CGFloat

    func body(content: Content) -> some View {
        if let fixedWidth {
            content.frame(width: fixedWidth, height: fixedWidth / aspectRatio)
        } else {
            Color.clear
                .aspectRatio(aspectRatio, contentMode: .fit)
                .overlay { content }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measuredWidth = $0 }
        }
    }
}

/// How many pixels a poster needs, and when a loaded one is too small.
enum PosterSizing {
    /// The longer side in pixels, with some headroom: 100 pt wide at 2:3 on a 3x screen is 675.
    static func pixels(width: CGFloat, aspectRatio: CGFloat, scale: CGFloat) -> Int {
        Int((max(width, width / aspectRatio) * scale * 1.5).rounded())
    }

    /// Only a bigger poster needs a new load; a smaller one keeps the sharper image it has.
    static func needsSharper(loaded: Int?, wanted: Int) -> Bool {
        guard let loaded else { return true }
        return wanted > loaded
    }
}
