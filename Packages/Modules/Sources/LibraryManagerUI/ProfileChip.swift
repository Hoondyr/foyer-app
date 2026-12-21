import SwiftUI

/// The quality profile in a detail header, under the title. Tapping it opens Edit.
public struct ProfileChip: View {
    let name: String
    let action: () -> Void

    public init(name: String, action: @escaping () -> Void) {
        self.name = name
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            // A tight icon gap and a little shrink room, so common names like
            // "[SQP] SQP-1 WEB (1080p)" fit the header's text column in full.
            HStack(spacing: 5) {
                Image(systemName: "sparkles.tv").imageScale(.small)
                Text(name)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.ultraThinMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .accessibilityLabel("Quality profile: \(name)")
        .accessibilityHint("Opens Edit")
    }
}
