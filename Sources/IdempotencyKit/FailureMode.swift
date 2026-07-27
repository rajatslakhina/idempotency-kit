/// Whether a failed attempt is known not to have applied.
///
/// This distinction is the difference between a guard that is safe and one that
/// merely looks safe. A connection refused before the request left the process
/// definitely did nothing. A timeout *after* the request was sent may well have
/// charged the card — retrying it is how a system double-charges.
public enum FailureMode: String, Sendable, Hashable, CustomStringConvertible {
    /// The effect provably did not happen. The key is released for retry.
    case notApplied
    /// The effect may or may not have happened. The key is frozen until resolved.
    case indeterminate

    public var description: String { rawValue }
}
