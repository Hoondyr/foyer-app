import Core
import SwiftUI

/// Where music art comes from when Lidarr has none, in the Lidarr server editor. It covers every
/// Lidarr server. Any change forgets the answers found so far, so items are looked up again.
struct ArtSourcesSection: View {
    @AppStorage(ArtSource.apple.enabledKey) private var apple = true
    @AppStorage(ArtSource.deezer.enabledKey) private var deezer = true
    @AppStorage(ArtSource.firstKey) private var first = ArtSource.apple.rawValue
    @State private var cleared = false

    var body: some View {
        Section {
            Toggle("Apple Music", isOn: $apple)
            Toggle("Deezer", isOn: $deezer)
            if apple && deezer {
                Picker("Ask First", selection: $first) {
                    ForEach(ArtSource.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
            }
            Button {
                clear()
                cleared = true
            } label: {
                LabeledContent("Clear Artwork Cache") {
                    if cleared { Image(systemName: "checkmark").foregroundStyle(.green) }
                }
            }
        } header: {
            Text("Missing Art")
        } footer: {
            Text("When Lidarr has no picture, look it up by the item's MusicBrainz ID: Apple Music for artists, Deezer for artists and albums. Only those IDs are sent. If none has one, an artist shows their newest album's cover. Applies to every Lidarr server.")
        }
        .onChange(of: apple) { clear() }
        .onChange(of: deezer) { clear() }
        .onChange(of: first) { clear() }
    }

    private func clear() {
        Task { await ExternalArtResolver.shared.clearCache() }
    }
}
