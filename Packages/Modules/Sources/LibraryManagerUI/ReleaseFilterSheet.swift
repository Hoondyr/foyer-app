import LibraryManagerCore
import SwiftUI

/// Filters built from the current results, each with how many releases it matches.
struct ReleaseFilterSheet: View {
    let list: ReleaseList
    @Binding var filter: ReleaseFilter
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Hide Rejected", isOn: $filter.hideRejected)
                    Picker("Source", selection: Binding(
                        get: { filter.protocols.first },
                        set: { filter.protocols = $0.map { [$0] } ?? [] }
                    )) {
                        Text("Any").tag(ReleaseProtocol?.none)
                        Text("Torrent").tag(ReleaseProtocol?.some(.torrent))
                        Text("Usenet").tag(ReleaseProtocol?.some(.usenet))
                    }
                    Stepper(value: $filter.minimumSeeders, in: 0...500, step: filter.minimumSeeders < 10 ? 1 : 5) {
                        LabeledContent("Minimum Seeders", value: filter.minimumSeeders == 0 ? "Any" : "\(filter.minimumSeeders)")
                    }
                } footer: {
                    Text("Minimum seeders only applies to torrents.")
                }

                choices("Indexers", list.indexerOptions, \.indexers)
                choices("Qualities", list.qualityOptions, \.qualities)
                choices("Languages", list.languageOptions, \.languages)
            }
            .navigationTitle("Filter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear Filters") { filter = .none }.disabled(filter == .none)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func choices(_ title: String, _ options: [FilterOption], _ key: WritableKeyPath<ReleaseFilter, Set<String>>) -> some View {
        if options.count > 1 {
            Section {
                ForEach(options) { option in
                    Button {
                        if filter[keyPath: key].contains(option.value) {
                            filter[keyPath: key].remove(option.value)
                        } else {
                            filter[keyPath: key].insert(option.value)
                        }
                    } label: {
                        HStack {
                            Image(systemName: filter[keyPath: key].contains(option.value) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(filter[keyPath: key].contains(option.value) ? Color.accentColor : Color.secondary)
                            Text(option.value).foregroundStyle(.primary)
                            Spacer()
                            Text("\(option.count)").foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
            } header: {
                Text(title)
            } footer: {
                if filter[keyPath: key].isEmpty { Text("None selected shows all.") }
            }
        }
    }
}
