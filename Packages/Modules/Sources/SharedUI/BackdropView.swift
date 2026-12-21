import Core
import SwiftUI

/// A full-width backdrop image (fanart) that fills its frame, loaded at display size.
public struct BackdropView: View {
    private let source: ImageSource?
    private let height: CGFloat

    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    public init(source: ImageSource?, height: CGFloat) {
        self.source = source
        self.height = height
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack {
                Rectangle().fill(.quaternary)
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: height)
                        .clipped()
                        .transition(.opacity)
                }
            }
            .task(id: source) {
                image = nil
                guard let source else { return }
                let pixels = Int((max(proxy.size.width, height) * displayScale).rounded())
                if let loaded = try? await ImageLoader.shared.image(for: source, maxPixelSize: max(pixels, 1)) {
                    withAnimation(.easeIn(duration: 0.2)) { image = loaded }
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
