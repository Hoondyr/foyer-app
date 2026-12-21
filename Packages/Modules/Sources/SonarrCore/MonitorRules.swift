/// Monitoring rules shared with the Sonarr web UI.
public enum MonitorRules {
    /// Under an unmonitored series a season or episode can't be monitored or unmonitored.
    /// Sonarr's web UI still lets you unmonitor there; Foyer doesn't.
    public static func canToggle(monitored: Bool, seriesMonitored: Bool) -> Bool {
        seriesMonitored
    }

    /// Whether something is really monitored, which needs every parent monitored too.
    /// Pass `nil` for a level that doesn't apply.
    public static func isEffectivelyMonitored(series: Bool, season: Bool?, episode: Bool?) -> Bool {
        series && season != false && episode != false
    }
}
