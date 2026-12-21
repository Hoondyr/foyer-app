import Core
import LibraryManagerCore
import SwiftUI

/// Every field the server reports for a file.
public struct FileDetailsScreen: View {
    let file: MediaFile
    let episodes: String?
    /// What `episodes` names: "Episodes", or "Tracks" for music.
    let matchLabel: String

    public init(file: MediaFile, episodes: String?, matchLabel: String = "Episodes") {
        self.file = file
        self.episodes = episodes
        self.matchLabel = matchLabel
    }

    public var body: some View {
        List {
            if FileText.showsScore(file) {
                Section("Custom Formats") {
                    FileFormatChips(file: file)
                }
            }
            Section {
                if let episodes {
                    LabeledContent(matchLabel, value: episodes)
                }
                ForEach(FileText.detailRows(file), id: \.self) { row in
                    LabeledContent(row.label) {
                        Text(row.value)
                            .multilineTextAlignment(.trailing)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("File Details")
        .navigationBarTitleDisplayMode(.inline)
    }
}
