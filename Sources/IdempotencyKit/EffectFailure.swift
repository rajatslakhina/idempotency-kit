/// The error an executor throws to say both *what* went wrong and *whether it landed*.
///
/// An executor that throws anything else is treated as ``FailureMode/indeterminate``,
/// because an unclassified error is not evidence that nothing happened.
public struct EffectFailure: Error, Sendable, Hashable {
    public let reason: String
    public let mode: FailureMode

    public init(reason: String, mode: FailureMode) {
        self.reason = reason
        self.mode = mode
    }

    /// The effect provably did not happen — safe to retry under the same key.
    public static func notApplied(_ reason: String) -> EffectFailure {
        EffectFailure(reason: reason, mode: .notApplied)
    }

    /// The outcome is unknown — the key stays frozen until someone reconciles it.
    public static func indeterminate(_ reason: String) -> EffectFailure {
        EffectFailure(reason: reason, mode: .indeterminate)
    }
}
