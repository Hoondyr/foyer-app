/// How far ahead the calendar loads, growing as the user scrolls to the end.
public enum CalendarPaging {
    public static let step = 30
    public static let limit = 365

    /// The next window size, or `nil` once the limit is reached.
    public static func next(after daysAhead: Int) -> Int? {
        guard daysAhead < limit else { return nil }
        return min(daysAhead + step, limit)
    }
}
