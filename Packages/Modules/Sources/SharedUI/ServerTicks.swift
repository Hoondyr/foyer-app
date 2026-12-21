import Foundation

/// The servers ticked in a Library section, saved as a comma-separated list of ids.
public enum ServerTicks {
    /// The saved ticks that still exist, in server order. With none, the single server chosen
    /// before ticks existed (`legacy`), else the first server. Never empty when servers exist.
    public static func resolve(saved: String, legacy: String, available: [UUID]) -> [UUID] {
        let savedIDs = Set(saved.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
        let kept = available.filter(savedIDs.contains)
        if !kept.isEmpty { return kept }
        if let old = UUID(uuidString: legacy), available.contains(old) { return [old] }
        return available.first.map { [$0] } ?? []
    }

    /// Ticks or unticks a server. The last ticked server stays ticked.
    public static func toggle(_ id: UUID, in ticked: [UUID], available: [UUID]) -> [UUID] {
        var set = Set(ticked)
        if set.contains(id) {
            guard set.count > 1 else { return ticked }
            set.remove(id)
        } else {
            set.insert(id)
        }
        return available.filter(set.contains)
    }

    public static func encode(_ ids: [UUID]) -> String {
        ids.map(\.uuidString).joined(separator: ",")
    }
}
