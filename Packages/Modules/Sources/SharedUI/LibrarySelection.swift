/// Which Library section to show.
public enum LibrarySelection {
    /// The saved section when it's still available, otherwise the first one; nil with none.
    public static func resolve(saved: String, available: [String]) -> String? {
        available.contains(saved) ? saved : available.first
    }
}
