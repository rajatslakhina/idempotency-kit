/// How an operator or reconciler settles a key frozen by an indeterminate failure.
///
/// This is the escape hatch that makes ``FailureMode/indeterminate`` usable rather
/// than merely correct: something out of band eventually learns whether the charge
/// went through, and tells the guard.
public enum EffectResolution: Sendable, Hashable {
    /// It did happen. Record the result so duplicates replay it.
    case applied(EffectResult)
    /// It did not happen. Release the key for a genuine retry.
    case notApplied

    public var isApplied: Bool {
        switch self {
        case .applied:
            return true
        case .notApplied:
            return false
        }
    }
}
