/// The notification about a phrase that has no pace.
public enum PaceNotice {
    private static let prefix = "missing-pace:"

    /// The notification's identifier, which no `PlannedRun.key` starts like.
    public static func identifier(for phrase: String) -> String { prefix + phrase }

    /// Whether a notification's identifier is one of these.
    public static func isNotice(_ identifier: String) -> Bool { identifier.hasPrefix(prefix) }
}
