/// What the guard did to satisfy a request.
///
/// The caller usually only wants ``result``, but the distinction is what makes the
/// guarantee observable: a metering layer bills `.executed` and not `.replayed`.
public enum EffectOutcome: Sendable, Hashable {
    /// The executor ran, for the first and only time under this key.
    case executed(EffectResult)
    /// The executor did not run; this is the earlier result served again.
    case replayed(EffectResult)

    public var result: EffectResult {
        switch self {
        case .executed(let result), .replayed(let result):
            return result
        }
    }

    public var wasReplayed: Bool {
        switch self {
        case .executed:
            return false
        case .replayed:
            return true
        }
    }
}
