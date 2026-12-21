import Core
import SwiftUI

/// Ticked servers that didn't answer while the others did: "Couldn't reach X: …", with an X
/// like every other failure.
public struct ServerFailuresBanner: View {
    let failures: [ServerFailure]

    public init(failures: [ServerFailure]) {
        self.failures = failures
    }

    public var body: some View {
        if !failures.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(failures, id: \.server.id) { failure in
                    Label("Couldn't reach \(failure.server.name): \(failure.error.userMessage)", systemImage: "xmark.octagon.fill")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

