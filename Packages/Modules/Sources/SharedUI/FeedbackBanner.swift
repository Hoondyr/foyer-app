import SwiftUI

/// The floating capsule that shows `FeedbackCenter.banner`.
struct FeedbackBanner: View {
    @Environment(FeedbackCenter.self) private var feedback

    var body: some View {
        if let banner = feedback.banner {
            HStack(spacing: 10) {
                switch banner.style {
                case .working: ProgressView().controlSize(.small)
                case .success: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .failure: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
                Text(banner.text)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(3)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
            .padding(.horizontal, 20)
            .onTapGesture { feedback.dismiss() }
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(banner.id)
            .accessibilityAddTraits(.updatesFrequently)
        }
    }
}

extension View {
    /// Shows the feedback banner at the bottom of this view. Add `haptics: true` once, at the root.
    public func feedbackBanner(bottomPadding: CGFloat = 8, haptics: Bool = false) -> some View {
        modifier(FeedbackBannerModifier(bottomPadding: bottomPadding, haptics: haptics))
    }
}

private struct FeedbackBannerModifier: ViewModifier {
    @Environment(FeedbackCenter.self) private var feedback
    let bottomPadding: CGFloat
    let haptics: Bool

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                FeedbackBanner()
                    .padding(.bottom, bottomPadding)
                    .animation(.spring(duration: 0.35), value: feedback.banner)
            }
            .sensoryFeedback(trigger: feedback.hapticCount) { _, _ in
                guard haptics, let haptic = feedback.haptic else { return nil }
                switch haptic {
                case .tap: return .impact(weight: .light)
                case .success: return .success
                case .failure: return .error
                case .selection: return .selection
                }
            }
    }
}
