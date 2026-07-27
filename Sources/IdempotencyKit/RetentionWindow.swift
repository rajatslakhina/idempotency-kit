/// How long a settled key is remembered, in logical ticks.
///
/// Clamped to at least one tick rather than validated: a window of zero would forget
/// every record the instant it was written, turning the guard into a no-op — a
/// misconfiguration that silently removes protection is worse than a loud one.
public struct RetentionWindow: Sendable, Hashable {
    public let ticks: Int

    public init(_ ticks: Int) {
        self.ticks = max(1, ticks)
    }

    /// Keys are never forgotten. The default, because dropping a key early is the
    /// failure mode that duplicates an effect.
    public static let unlimited = RetentionWindow(Int.max)

    var isUnlimited: Bool { ticks == Int.max }
}
